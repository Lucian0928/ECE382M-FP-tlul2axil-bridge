# ECE382M-7 Final Project Implementation Plan: TL-UL → AXI4-Lite Bridge (Group 13)

Sources: `FP.pdf` (proposal), TileLink Spec 1.7.1 (SiFive), the OpenTitan TL-UL documentation (including the Protocol Checker page), the Chipyard TileLink/Diplomacy Reference (Node Types, Widgets), and course lab2 (NC-Verilog → Innovus → PrimeTime with the gscl45nm 45nm standard-cell library).

---

## 1. Rules from the spec that directly affect the RTL

### 1.1 TL-UL signals (spec 1.7.1 Table 3.5 / 3.8)
| Channel | Signal | Width | What the bridge does |
|---|---|---|---|
| A (host→bridge) | a_valid / a_ready | 1 | handshake |
| | a_opcode | 3 | Get=4, PutFullData=0, PutPartialData=1 (all others are illegal) |
| | a_param | 3 | must be 0 (can be checked as an error) |
| | a_size | z (2 bits when DW=32) | log2(bytes); TL-UL may not exceed the bus width → only 0/1/2 allowed |
| | a_source | o | stored and returned unchanged on d_source |
| | a_address | 32 | must be aligned to a_size |
| | a_mask | 4 | → AXI WSTRB |
| | a_data | 32 | → AXI WDATA (ignored for Get) |
| D (bridge→host) | d_valid / d_ready | 1 | handshake |
| | d_opcode | 3 | Get → AccessAckData=1; Put → AccessAck=0 |
| | d_param | 2 | fixed at 0 |
| | d_size | z | = a_size of the matching request |
| | d_source | o | = a_source of the matching request |
| | d_sink | i | don't care, fixed at 0 |
| | d_data | 32 | read: RDATA; write: ignored (send 0) |
| | d_error | 1 | =1 when AXI RRESP/BRESP is SLVERR(2'b10)/DECERR(2'b11) |

> Note: in version 1.7.1 the D channel really is called `d_error` (it was only split into d_denied/d_corrupt from 1.8 on), so the proposal is right to use d_error.
> OpenTitan default widths: TL_AW=32, TL_DW=32, TL_DBW=4, TL_SZW=2, TL_AIW=8, TL_DIW=1. It also has a_user/d_user (integrity), which our bridge does not need.

### 1.2 Mask / size / address (spec §4.6, §6.2)
- Always true: `(a_address & ((1<<a_size)-1)) == 0`.
- Mask bits of inactive byte lanes must be 0.
- Get, PutFullData: the mask is all 1s on the active lanes, so it is contiguous and naturally aligned.
- PutPartialData: the mask only has to fall inside the a_size-aligned range; it may be non-contiguous.
- Every TL-UL message is a single beat; there are no bursts.
- **The opcode does not change** on an error: a failed Get still returns AccessAckData (d_error=1) and a failed Put still returns AccessAck (d_error=1) (OpenTitan checker rule).

### 1.3 Handshake and forward progress (spec §4.1, §4.2.2, §4.3)
- valid must never depend on ready; **there must be no combinational path from ready to valid / control / data signals**. → All d_* outputs come from registers.
- ready may depend on valid (allowed, but independence is recommended).
- A TL sender may drop valid or change the payload while it is not yet accepted (TL is looser than AXI). **AXI is not**: once an AXI VALID is high it must stay high until the handshake and the payload must not change. So the bridge must first capture the A-channel request in registers before sending it to AXI.
- A receiver may hold ready low for only 4 legal reasons. The ones the bridge can use are:
  - Rule 2: while the host blocks a D response (d_ready=0), a_ready may stay low.
  - Rule 4: while a forwarded (AXI) request has not been answered, a_ready may stay low.
  → "One transaction at a time, a_ready=0 while busy" is a legal design.
- A response may appear as early as the cycle the request is accepted; our D output is registered, so the earliest is the next cycle, which is fine.
- The host may not hold d_ready low to delay a response (§4.3), so the testbench host may only use *bounded* random d_ready stalls.

### 1.4 Ordering / source ID (spec §5.4, §5.5; OpenTitan)
- Each source ID may have only one request in flight at a time; responses may come back out of order (matched by d_source).
- A slave must acknowledge only after the operation has really taken effect → a write must wait for AXI B before AccessAck (the proposal already says this, correctly).
- AXI4-Lite has no IDs, so the bridge must store a_source / a_size / opcode itself.

### 1.5 Reset (spec §3.2.2)
- valid must be low during reset; **the spec requires reset to last at least 100 cycles**. The testbench holds reset for ≥ 100 cycles.
- On reset the bridge clears d_valid, awvalid, wvalid and arvalid.

### 1.6 Notes from the Chipyard pages
- Rocket-chip does this with `TLToAXI4` followed by `AXI4UserYanker`, `AXI4Deinterleaver` and `AXI4Fragmenter` (for AXI-Lite). Our TL-UL is single-beat and AXI-Lite has no bursts or IDs, so none of these widgets' functions are needed. They are only a conceptual reference; we write Verilog by hand, not Chisel.
- `AXI4RAM` only supports AXI4-Lite full-width accesses → our own AXI slave model must support partial writes with WSTRB.

---

## 2. Proposed architecture

### 2.1 Versions
- **Baseline (must finish)**: one transaction at a time (single outstanding). Small area, easy to verify, fully compliant. Separate read and write controllers (as in the proposal), driven by the same request register.
- **Stretch (if time allows)**: allow one read and one write in flight at the same time (each with its own source/size), with a fixed-priority or round-robin arbiter on the D channel. This relies on the host using different sources for the two requests (TL requires this anyway). This version needs extra tests for two responses arriving at once.
  - *What was actually built:* v2 (`tlul2axil_q.v`) is a queued bridge instead: a request FIFO, up to 4 same-type transactions in flight, and a drain on each read/write switch. See the README.

### 2.2 Block diagram (baseline)
```
 TL-UL host                               AXI4-Lite slave
 ──A──► [Request capture + decode/check] ─┬─► Write ctrl ─► AW, W ; ◄─ B
                                          └─► Read ctrl  ─► AR    ; ◄─ R
 ◄─D─── [Response register (d_*)] ◄──────── B/R result or local error
```

### 2.3 Top-level interface (suggested parameters: AW=32, DW=32, SZW=2, SRCW=8)
```verilog
module tlul2axil #(parameter AW=32, DW=32, SZW=2, SRCW=8, SINKW=1) (
  input  clk, rst_n,
  // TL-UL A
  input  a_valid, output a_ready,
  input  [2:0] a_opcode, input [2:0] a_param, input [SZW-1:0] a_size,
  input  [SRCW-1:0] a_source, input [AW-1:0] a_address,
  input  [DW/8-1:0] a_mask, input [DW-1:0] a_data,
  // TL-UL D
  output reg d_valid, input d_ready,
  output reg [2:0] d_opcode, output [1:0] d_param, output reg [SZW-1:0] d_size,
  output reg [SRCW-1:0] d_source, output [SINKW-1:0] d_sink,
  output reg [DW-1:0] d_data, output reg d_error,
  // AXI4-Lite master
  output [AW-1:0] m_awaddr, output [2:0] m_awprot, output m_awvalid, input m_awready,
  output [DW-1:0] m_wdata, output [DW/8-1:0] m_wstrb, output m_wvalid, input m_wready,
  input  [1:0] m_bresp, input m_bvalid, output m_bready,
  output [AW-1:0] m_araddr, output [2:0] m_arprot, output m_arvalid, input m_arready,
  input  [DW-1:0] m_rdata, input [1:0] m_rresp, input m_rvalid, output m_rready
);
```

### 2.4 State machine (baseline)
| State | Action | Exit condition |
|---|---|---|
| IDLE | a_ready=1; on a_valid&&a_ready, store opcode/size/source/address/mask/data in registers | illegal request → RESP (d_error=1, nothing sent to AXI); Get → RD; Put → WR |
| RD | arvalid=1 until arready; then rready=1 | rvalid&&rready: store rdata, err=rresp[1] → RESP |
| WR | awvalid=!aw_done, wvalid=!w_done (the two complete **independently**, in any order or in the same cycle); bready=1 after aw_done&&w_done | bvalid&&bready: err=bresp[1] → RESP |
| RESP | d_valid=1, d_* held constant | d_ready → IDLE |

Tips:
- a_ready is 1 only in IDLE (a registered output that does not depend on a_valid), so there are no combinational path issues at all.
- Throughput optimization (optional): accept a new request in the same cycle that RESP sees d_ready=1 (a_ready = idle | (d_valid & d_ready)). This creates a d_ready→a_ready combinational path, which the spec allows (ready may depend on other signals), but make sure it cannot form a combinational loop with the host. Leave it out of the baseline.
- RD/WR could also keep xREADY high (rready=1, bready=1), since the RESP register is free to take the result.

### 2.5 Write path core (AW/W tracked separately)
```verilog
reg aw_done, w_done;
assign m_awvalid = (state==WR) && !aw_done;
assign m_wvalid  = (state==WR) && !w_done;
assign m_bready  = (state==WR) && aw_done && w_done;
always @(posedge clk or negedge rst_n)
  if (!rst_n) begin aw_done<=0; w_done<=0; end
  else if (state==IDLE) begin aw_done<=0; w_done<=0; end
  else begin
    if (m_awvalid && m_awready) aw_done <= 1'b1;
    if (m_wvalid  && m_wready)  w_done  <= 1'b1;
  end
```
(AXI says the slave may not send B before both AW and W are done; raising bready only after both is the safe choice.)

### 2.6 Field mapping
| AXI | Source |
|---|---|
| awaddr / araddr | stored a_address (sent as is; if the slave needs word alignment, send `{addr[AW-1:2],2'b00}`) |
| wdata | a_data (TL and AXI are both little-endian with naturally aligned byte lanes, so connect directly) |
| wstrb | a_mask |
| awprot / arprot | 3'b000 |
| d_data (read) | the whole rdata word (the host only looks at active lanes) |
| d_error | `resp[1]` (OKAY=00 and EXOKAY=01 are success; SLVERR=10, DECERR=11 → error) |

### 2.7 Local error checks (recommended: cheap, and good for the report)
If a request matches any of the following, **do not send it to AXI**; answer directly with d_error=1 (the opcode still follows Get/Put; an illegal opcode gets AccessAck):
- opcode not 0/1/4; a_param≠0; a_size>2; address not aligned to a_size;
- mask has 1s outside the active lanes; Get/PutFull mask not all 1s on the active lanes; PutPartial with an all-zero mask (we must define the behavior: either an error or a no-op write, and state it in the report — we chose a legal write with WSTRB=0).

---

## 3. Verification plan (proposal sections 2 and 3)

### 3.1 Testbench components
1. **TL-UL host driver**: issues Get/PutFull/PutPartial; random a_valid delays; random but bounded d_ready stalls; only one request per source at a time.
2. **AXI4-Lite slave model**: memory array (byte writes by WSTRB); random awready/wready/arready delays; must produce all three cases **AW first, W first, same cycle**; random bvalid/rvalid delays; some address ranges return SLVERR / DECERR.
3. **Scoreboard / reference model**: a second memory in the TB; check the data of every Get; check that every request gets **exactly one** response with the correct d_opcode/d_size/d_source/d_error.
4. **Protocol monitors** (Verilog always blocks or SVA, depending on what the course simulator supports):
   - AXI: VALID must not drop before the handshake and the payload must not change (checked on all 5 channels).
   - TL D: d_valid must not drop before d_ready and d_* must not change (design goal b in the proposal).
   - No X; d_param=0; no extra responses; no missing transactions at the end of the simulation.

### 3.2 Directed tests
| # | Test |
|---|---|
| T1 | Reset (≥100 cycles, valid=0 during reset; outputs correct after reset is released) |
| T2 | Single Get / PutFullData (size=2) |
| T3 | PutPartialData: byte, halfword, non-contiguous mask (e.g. 4'b1010) |
| T4 | Sub-word Get (size=0/1), check the active lanes |
| T5 | AW before W, W before AW, same-cycle handshake |
| T6 | Delayed B / R responses |
| T7 | D-channel backpressure (d_ready=0 for several cycles), check d_* stays constant |
| T8 | AXI SLVERR / DECERR → d_error=1 with the correct opcode |
| T9 | Illegal requests (bad opcode, misaligned, size>2, bad mask) → local error, no AXI transaction at all |
| T10 | Back-to-back transactions (write→read to the same address, check the new value is read) |

### 3.3 Random tests
- Thousands to tens of thousands of random transactions over several seeds; every ready/valid stalls randomly.
- Simple coverage counters: every opcode × every size × error/normal × AW/W order appears at least once; list the numbers in the report.

---

## 4. Physical implementation flow (design goal c)

The course lab2 flow is NC-Verilog (function) → Innovus (APR, gscl45nm.lef + apr45nm.v) → PrimeTime (STA, gscl45nm.db). This project adds an **RTL synthesis** step:

1. **Synthesis**: Synopsys Design Compiler (`dc_shell`) or Cadence Genus on the course server, with gscl45nm as the target library (lab2 already has `gscl45nm.db`). Script it (read RTL → SDC constraints → compile → report_area/report_timing → write netlist). ⚠️ The lab material does not describe a synthesis tool; confirm the available tool and the .lib/.db paths with the TA.
2. **SDC**: create_clock (start with a loose period such as 2 ns, then tighten it to find where timing closes), input/output delay (e.g. 20–30% of the period), set_load, set_driving_cell.
3. **Gate-level sim**: rerun the same testbench (including the random test) on the synthesized netlist and confirm the behavior matches.
4. **APR (Innovus)**: follow the lab2 flow: import → floorplan (aspect ratio 1, adjust utilization) → power ring/stripes → placement → CTS (this design has a clock and lab2 did not, so add it) → routing → verify geometry/connectivity → export netlist/SPEF/DEF.
5. **Post-APR STA (PrimeTime)**: report setup/hold and the critical path using the post-APR netlist + SPEF.
6. **Reproducibility**: script every step and add Makefile targets (`make sim`, `make syn`, `make apr`, `make sta`); the report includes the area, timing and power reports and a layout screenshot.

---

## 5. Task split (4 people)
| Member | Main responsibility |
|---|---|
| A | RTL: request capture/decode/error checks, FSM, D response register |
| B | RTL: AXI read/write controllers; later the stretch version |
| C | Verification: TB, AXI slave model, TL host driver, scoreboard, monitors, random test |
| D | Synthesis / APR / STA scripts, report integration |
(The whole group freezes the RTL interface first, so C and D can start at the same time.)

## 6. Suggested schedule
| Week | Milestone |
|---|---|
| 1 | Freeze interface and parameters, FSM diagram, TB skeleton, AXI slave model |
| 2 | Baseline RTL + all T1–T10 directed tests pass |
| 3 | Random test, protocol monitors, synthesis + gate-level sim |
| 4 | APR + post-APR STA, (optional) stretch version, report and slides |

## 7. Common pitfalls
1. Generating d_* or AXI xVALID combinationally from ready → violates spec §4.1. Use registers for all of them.
2. Dropping AXI VALID or changing the payload before the handshake → AXI violation; always capture the request in registers first.
3. Assuming AW and W are accepted in the same cycle → track them separately (aw_done/w_done).
4. Sending AccessAck before B returns → violates spec §5.5.
5. Answering a failed Get with AccessAck → wrong; it must still be AccessAckData + d_error=1.
6. Not storing d_size / d_source (AXI has no IDs, so a_* is gone by the time the response arrives).
7. A TB host that holds d_ready=0 forever → the host itself is non-compliant (spec §4.3); random stalls must be bounded.
8. Reset shorter than 100 cycles (spec §3.2.2).
