// tb_wave_q.v : short waveform testbench for the queued bridge (v2)
// Six back-to-back requests: Get, Get, Get, PutFull, PutFull, Get.
// The pipelined slave model answers every request after a fixed latency, so the
// waveform shows several reads in flight, then the read->write drain, then the
// write->read drain. Compile with tlul2axil_q.v and axil_slave_model.v.
// Compile with -DBASELINE (and tlul2axil.v) to run the same stimulus on v1.
`timescale 1ns/1ps
module tb_wave_q;
  reg clk = 0, rst_n = 0;
  always #5 clk = ~clk;

  reg         a_valid = 0;  wire a_ready;
  reg  [2:0]  a_opcode = 0; reg [1:0] a_size = 2; reg [7:0] a_source = 0;
  reg  [31:0] a_address = 0; reg [3:0] a_mask = 0; reg [31:0] a_data = 0;
  wire        d_valid;      reg  d_ready = 1;
  wire [2:0]  d_opcode;     wire [1:0] d_param, d_size; wire [7:0] d_source;
  wire        d_sink;       wire [31:0] d_data; wire d_error;

  wire [31:0] awaddr, wdata, araddr, rdata; wire [3:0] wstrb;
  wire [2:0]  awprot, arprot; wire [1:0] bresp, rresp;
  wire awvalid, awready, wvalid, wready, bvalid, bready, arvalid, arready, rvalid, rready;

`ifdef BASELINE
  tlul2axil   dut (.clk(clk), .rst_n(rst_n),
`else
  tlul2axil_q dut (.clk(clk), .rst_n(rst_n),
`endif
    .a_valid(a_valid), .a_ready(a_ready), .a_opcode(a_opcode), .a_param(3'd0),
    .a_size(a_size), .a_source(a_source), .a_address(a_address), .a_mask(a_mask), .a_data(a_data),
    .d_valid(d_valid), .d_ready(d_ready), .d_opcode(d_opcode), .d_param(d_param), .d_size(d_size),
    .d_source(d_source), .d_sink(d_sink), .d_data(d_data), .d_error(d_error),
    .m_awaddr(awaddr), .m_awprot(awprot), .m_awvalid(awvalid), .m_awready(awready),
    .m_wdata(wdata), .m_wstrb(wstrb), .m_wvalid(wvalid), .m_wready(wready),
    .m_bresp(bresp), .m_bvalid(bvalid), .m_bready(bready),
    .m_araddr(araddr), .m_arprot(arprot), .m_arvalid(arvalid), .m_arready(arready),
    .m_rdata(rdata), .m_rresp(rresp), .m_rvalid(rvalid), .m_rready(rready));

  axil_slave_model slv (.clk(clk), .rst_n(rst_n),
    .awaddr(awaddr), .awprot(awprot), .awvalid(awvalid), .awready(awready),
    .wdata(wdata), .wstrb(wstrb), .wvalid(wvalid), .wready(wready),
    .bresp(bresp), .bvalid(bvalid), .bready(bready),
    .araddr(araddr), .arprot(arprot), .arvalid(arvalid), .arready(arready),
    .rdata(rdata), .rresp(rresp), .rvalid(rvalid), .rready(rready));

  // request list
  reg [2:0]  op   [0:5];
  reg [31:0] addr [0:5];
  reg [31:0] dat  [0:5];
  integer n, cyc = 0;

  always @(posedge clk) begin
    cyc <= cyc + 1;
    if (rst_n) $display("Q %0d a:%b%b op%0d src%0d | ar:%b%b r:%b%b aw:%b%b w:%b%b b:%b%b | d:%b%b src%0d op%0d %h",
      cyc, a_valid, a_ready, a_opcode, a_source, arvalid, arready, rvalid, rready,
      awvalid, awready, wvalid, wready, bvalid, bready, d_valid, d_ready, d_source, d_opcode, d_data);
  end

  initial begin
    op[0] = 3'd4; addr[0] = 32'h40; dat[0] = 0;
    op[1] = 3'd4; addr[1] = 32'h44; dat[1] = 0;
    op[2] = 3'd4; addr[2] = 32'h48; dat[2] = 0;
    op[3] = 3'd0; addr[3] = 32'h40; dat[3] = 32'hAAAA_0001;
    op[4] = 3'd0; addr[4] = 32'h44; dat[4] = 32'hBBBB_0002;
    op[5] = 3'd4; addr[5] = 32'h40; dat[5] = 0;
    slv.pipe = 1; slv.dly_min = 2; slv.dly_max = 2;

    repeat (3) @(posedge clk); #1 rst_n = 1;
    @(posedge clk); #1;
    for (n = 0; n < 6; n = n + 1) begin
      a_valid = 1; a_opcode = op[n]; a_source = n + 1;
      a_address = addr[n]; a_mask = 4'hF; a_data = dat[n];
      @(posedge clk);
      while (!a_ready) @(posedge clk);
      #1;
    end
    a_valid = 0; a_opcode = 0; a_source = 0; a_address = 0; a_data = 0; a_mask = 0;
    repeat (30) @(posedge clk);
    $finish;
  end
endmodule
