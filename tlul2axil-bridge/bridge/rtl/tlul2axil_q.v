// ============================================================================
// tlul2axil_q.v : TL-UL slave -> AXI4-Lite master, QUEUED version (v2)
// ECE382M-7 Final Project, Group 13
//
// Same ports as the baseline tlul2axil.v; the difference is that it can handle
// several transactions at once:
//
//   A channel ──> [ request FIFO (QD) ] ──issue──> AR  or  AW + W
//                                   │                      │
//                                   └──> [ in-flight FIFO (OD) ] <── R / B
//                                                    │ (complete in issue order)
//                                                    v
//   D channel <────────────── [ response FIFO (RSD) ]
//
//   * The host can send the next request without waiting for the previous
//     response (TileLink allows this as long as a_source differs).
//   * Transactions of the same type (read-read / write-write) are issued to AXI
//     back-to-back without waiting for the previous one to return.
//   * When switching between read and write, the bridge first waits for all
//     transactions of the other type to finish (drain), so a later read can
//     never reach memory before an earlier write (read-after-write hazard).
//     AXI4-Lite has no IDs and each channel returns responses in order, so the
//     in-flight FIFO order is the response order.
//   * Illegal requests are still answered locally with d_error and never touch
//     AXI; they are also queued in the in-flight FIFO, so responses come back in
//     the same order the requests were accepted.
//
// Compliance notes are the same as the baseline:
//   * §4.1 every valid / ready output is decoded from registers only; there is
//     no ready -> valid combinational path.
//   * §5.5 a write is acknowledged only after B returns.
// ============================================================================
`timescale 1ns/1ps
module tlul2axil_q #(
  parameter AW    = 32,
  parameter DW    = 32,
  parameter SZW   = 2,
  parameter SRCW  = 8,
  parameter SINKW = 1,
  parameter QD    = 4,    // request FIFO depth          (power of 2)
  parameter OD    = 4,    // max in-flight transactions  (power of 2)
  parameter RSD   = 2     // response FIFO depth         (power of 2)
)(
  input                   clk,
  input                   rst_n,

  input                   a_valid,
  output                  a_ready,
  input      [2:0]        a_opcode,
  input      [2:0]        a_param,
  input      [SZW-1:0]    a_size,
  input      [SRCW-1:0]   a_source,
  input      [AW-1:0]     a_address,
  input      [DW/8-1:0]   a_mask,
  input      [DW-1:0]     a_data,

  output                  d_valid,
  input                   d_ready,
  output     [2:0]        d_opcode,
  output     [1:0]        d_param,
  output     [SZW-1:0]    d_size,
  output     [SRCW-1:0]   d_source,
  output     [SINKW-1:0]  d_sink,
  output     [DW-1:0]     d_data,
  output                  d_error,

  output     [AW-1:0]     m_awaddr,
  output     [2:0]        m_awprot,
  output                  m_awvalid,
  input                   m_awready,

  output     [DW-1:0]     m_wdata,
  output     [DW/8-1:0]   m_wstrb,
  output                  m_wvalid,
  input                   m_wready,

  input      [1:0]        m_bresp,
  input                   m_bvalid,
  output                  m_bready,

  output     [AW-1:0]     m_araddr,
  output     [2:0]        m_arprot,
  output                  m_arvalid,
  input                   m_arready,

  input      [DW-1:0]     m_rdata,
  input      [1:0]        m_rresp,
  input                   m_rvalid,
  output                  m_rready
);

  localparam DBW  = DW/8;
  localparam OFFW = $clog2(DBW);
  localparam QPW  = $clog2(QD);
  localparam OPW  = $clog2(OD);
  localparam RPW  = $clog2(RSD);

  localparam [2:0] OP_PUTFULL = 3'd0;
  localparam [2:0] OP_PUTPART = 3'd1;
  localparam [2:0] OP_GET     = 3'd4;
  localparam [2:0] OP_ACK     = 3'd0;
  localparam [2:0] OP_ACKDATA = 3'd1;

  integer k;

  // --------------------------------------------------------------------------
  // Request decode and legality check (same rules as the baseline)
  // --------------------------------------------------------------------------
  function [DBW-1:0] active_lanes;
    input [SZW-1:0]  size;
    input [OFFW-1:0] off;
    integer i;
    begin
      for (i = 0; i < DBW; i = i + 1)
        active_lanes[i] = ((i >> size) == (off >> size));
    end
  endfunction

  wire [OFFW-1:0] a_off   = a_address[OFFW-1:0];
  wire [DBW-1:0]  a_act   = active_lanes(a_size, a_off);
  wire is_get     = (a_opcode == OP_GET);
  wire is_putfull = (a_opcode == OP_PUTFULL);
  wire is_putpart = (a_opcode == OP_PUTPART);
  wire op_ok      = is_get | is_putfull | is_putpart;
  wire param_ok   = (a_param == 3'd0);
  wire size_ok    = (a_size <= OFFW);
  wire align_ok   = (((a_off >> a_size) << a_size) == a_off);
  wire mask_in    = ~|(a_mask & ~a_act);
  wire mask_full  = (a_mask == a_act);
  wire mask_ok    = mask_in & (is_putpart | mask_full);
  wire local_err  = ~(op_ok & param_ok & size_ok & align_ok & mask_ok);

  // ==========================================================================
  // 1. Request FIFO
  // ==========================================================================
  reg              rq_get  [0:QD-1];   // Get (read) vs Put (write)
  reg              rq_lerr [0:QD-1];   // illegal -> answer locally
  reg  [SZW-1:0]   rq_sz   [0:QD-1];
  reg  [SRCW-1:0]  rq_src  [0:QD-1];
  reg  [AW-1:0]    rq_addr [0:QD-1];
  reg  [DW-1:0]    rq_data [0:QD-1];
  reg  [DBW-1:0]   rq_mask [0:QD-1];
  reg  [QPW-1:0]   rq_wp, rq_rp;
  reg  [QPW:0]     rq_cnt;

  assign a_ready = (rq_cnt != QD);
  wire   rq_push = a_valid & a_ready;

  wire             h_vld  = (rq_cnt != 0);
  wire             h_get  = rq_get [rq_rp];
  wire             h_lerr = rq_lerr[rq_rp];

  // ==========================================================================
  // 2. In-flight FIFO (issued, waiting for R / B, in issue order)
  // ==========================================================================
  reg              if_get  [0:OD-1];
  reg              if_lerr [0:OD-1];
  reg  [SZW-1:0]   if_sz   [0:OD-1];
  reg  [SRCW-1:0]  if_src  [0:OD-1];
  reg  [OPW-1:0]   if_wp, if_rp;
  reg  [OPW:0]     if_cnt;
  reg  [OPW:0]     n_rd_out, n_wr_out;   // AXI reads / writes in flight

  // ==========================================================================
  // 3. Response FIFO (drives the D channel from registers)
  // ==========================================================================
  reg  [2:0]       rs_op   [0:RSD-1];
  reg  [SZW-1:0]   rs_sz   [0:RSD-1];
  reg  [SRCW-1:0]  rs_src  [0:RSD-1];
  reg  [DW-1:0]    rs_data [0:RSD-1];
  reg              rs_err  [0:RSD-1];
  reg  [RPW-1:0]   rs_wp, rs_rp;
  reg  [RPW:0]     rs_cnt;

  assign d_valid  = (rs_cnt != 0);
  assign d_opcode = rs_op  [rs_rp];
  assign d_size   = rs_sz  [rs_rp];
  assign d_source = rs_src [rs_rp];
  assign d_data   = rs_data[rs_rp];
  assign d_error  = rs_err [rs_rp];
  assign d_param  = 2'b00;
  assign d_sink   = {SINKW{1'b0}};
  wire   rs_pop   = d_valid & d_ready;
  wire   rs_space = (rs_cnt != RSD);       // registered count only (no d_ready path)

  // ==========================================================================
  // 4. AXI output registers
  // ==========================================================================
  reg              arvalid_q, awvalid_q, wvalid_q;
  reg  [AW-1:0]    araddr_q, awaddr_q;
  reg  [DW-1:0]    wdata_q;
  reg  [DBW-1:0]   wstrb_q;

  assign m_arvalid = arvalid_q;   assign m_araddr = araddr_q;   assign m_arprot = 3'b000;
  assign m_awvalid = awvalid_q;   assign m_awaddr = awaddr_q;   assign m_awprot = 3'b000;
  assign m_wvalid  = wvalid_q;    assign m_wdata  = wdata_q;    assign m_wstrb  = wstrb_q;

  // ==========================================================================
  // 5. Issue: move the request-FIFO head into the in-flight FIFO
  // ==========================================================================
  wire if_space = (if_cnt != OD);
  wire ar_free  = ~arvalid_q | m_arready;
  wire aw_free  = ~awvalid_q | m_awready;
  wire w_free   = ~wvalid_q  | m_wready;

  // read/write switch waits until the other type has drained (ordering)
  wire issue_err = h_vld & if_space &  h_lerr;
  wire issue_rd  = h_vld & if_space & ~h_lerr &  h_get & (n_wr_out == 0) & ar_free;
  wire issue_wr  = h_vld & if_space & ~h_lerr & ~h_get & (n_rd_out == 0) & aw_free & w_free;
  wire issue     = issue_err | issue_rd | issue_wr;

  // ==========================================================================
  // 6. Completion: in-flight head finishes, result goes to the response FIFO
  // ==========================================================================
  wire c_vld  = (if_cnt != 0);
  wire c_get  = if_get [if_rp];
  wire c_lerr = if_lerr[if_rp];

  assign m_rready = c_vld & ~c_lerr &  c_get & rs_space;
  assign m_bready = c_vld & ~c_lerr & ~c_get & rs_space;

  wire done_err = c_vld & c_lerr & rs_space;
  wire done_rd  = m_rvalid & m_rready;
  wire done_wr  = m_bvalid & m_bready;
  wire done     = done_err | done_rd | done_wr;

  // ==========================================================================
  // Sequential logic
  // ==========================================================================
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      rq_wp <= 0; rq_rp <= 0; rq_cnt <= 0;
      if_wp <= 0; if_rp <= 0; if_cnt <= 0;
      rs_wp <= 0; rs_rp <= 0; rs_cnt <= 0;
      n_rd_out <= 0; n_wr_out <= 0;
      arvalid_q <= 1'b0; awvalid_q <= 1'b0; wvalid_q <= 1'b0;
      araddr_q  <= {AW{1'b0}}; awaddr_q <= {AW{1'b0}};
      wdata_q   <= {DW{1'b0}}; wstrb_q  <= {DBW{1'b0}};
      for (k = 0; k < QD; k = k + 1) begin
        rq_get[k] <= 1'b0; rq_lerr[k] <= 1'b0; rq_sz[k] <= 0; rq_src[k] <= 0;
        rq_addr[k] <= 0; rq_data[k] <= 0; rq_mask[k] <= 0;
      end
      for (k = 0; k < OD; k = k + 1) begin
        if_get[k] <= 1'b0; if_lerr[k] <= 1'b0; if_sz[k] <= 0; if_src[k] <= 0;
      end
      for (k = 0; k < RSD; k = k + 1) begin
        rs_op[k] <= OP_ACK; rs_sz[k] <= 0; rs_src[k] <= 0; rs_data[k] <= 0; rs_err[k] <= 1'b0;
      end
    end else begin
      // ---------------- request FIFO ----------------
      if (rq_push) begin
        rq_get [rq_wp] <= is_get;
        rq_lerr[rq_wp] <= local_err;
        rq_sz  [rq_wp] <= a_size;
        rq_src [rq_wp] <= a_source;
        rq_addr[rq_wp] <= a_address;
        rq_data[rq_wp] <= a_data;
        rq_mask[rq_wp] <= a_mask;
        rq_wp          <= rq_wp + 1'b1;
      end
      if (issue) rq_rp <= rq_rp + 1'b1;
      rq_cnt <= rq_cnt + rq_push - issue;

      // ---------------- AXI channels ----------------
      if (issue_rd) begin
        arvalid_q <= 1'b1;  araddr_q <= rq_addr[rq_rp];
      end else if (m_arready) arvalid_q <= 1'b0;

      if (issue_wr) begin
        awvalid_q <= 1'b1;  awaddr_q <= rq_addr[rq_rp];
        wvalid_q  <= 1'b1;  wdata_q  <= rq_data[rq_rp];  wstrb_q <= rq_mask[rq_rp];
      end else begin
        if (m_awready) awvalid_q <= 1'b0;
        if (m_wready)  wvalid_q  <= 1'b0;
      end

      // ---------------- in-flight FIFO ----------------
      if (issue) begin
        if_get [if_wp] <= h_get;
        if_lerr[if_wp] <= h_lerr;
        if_sz  [if_wp] <= rq_sz [rq_rp];
        if_src [if_wp] <= rq_src[rq_rp];
        if_wp          <= if_wp + 1'b1;
      end
      if (done) if_rp <= if_rp + 1'b1;
      if_cnt   <= if_cnt   + issue    - done;
      n_rd_out <= n_rd_out + issue_rd - done_rd;
      n_wr_out <= n_wr_out + issue_wr - done_wr;

      // ---------------- response FIFO ----------------
      if (done) begin
        rs_op  [rs_wp] <= c_get ? OP_ACKDATA : OP_ACK;
        rs_sz  [rs_wp] <= if_sz [if_rp];
        rs_src [rs_wp] <= if_src[if_rp];
        rs_data[rs_wp] <= done_rd ? m_rdata : {DW{1'b0}};
        rs_err [rs_wp] <= c_lerr | (done_rd & m_rresp[1]) | (done_wr & m_bresp[1]);
        rs_wp          <= rs_wp + 1'b1;
      end
      if (rs_pop) rs_rp <= rs_rp + 1'b1;
      rs_cnt <= rs_cnt + done - rs_pop;
    end
  end

endmodule
