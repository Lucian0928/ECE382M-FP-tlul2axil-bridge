# TL-UL → AXI4-Lite Bridge (ECE382M-7 Final Project, Group 13)

## Files
| File | Description |
|---|---|
| `rtl/tlul2axil.v` | Synthesizable bridge RTL, v1 (Verilog-2005, one transaction at a time) |
| `rtl/tlul2axil_q.v` | Synthesizable bridge RTL, v2 (queued: request FIFO, up to 4 transactions in flight, response FIFO) |
| `tb/axil_slave_model.v` | AXI4-Lite slave behavioral model (memory, random ready/latency, error regions, optional pipelined mode) |
| `tb/tb_tlul2axil.v` | Self-checking testbench: directed T1–T13 + random test + protocol monitors + coverage + throughput (PERF) |
| `Makefile` | `make sim` / `make regress` / `make wave` / `make nc`, and `make sim_q` / `make regress_q` / `make nc_q` for v2 |

## Running
```bash
make sim                      # v1, Icarus, seed=1, 5000 random transactions
make sim SEED=7 NTRANS=20000
make regress                  # v1, seeds 1..10
make wave                     # dump tb_tlul2axil.vcd
make nc                       # NC-Verilog / Xcelium on the course server
make sim_q                    # v2 (same testbench compiled with -DQUEUED)
make regress_q                # v2, seeds 1..10
```

## v1 design notes
- FSM: `IDLE → RD | WR → RESP → IDLE`; an illegal request goes `IDLE → RESP` (d_error=1, nothing is sent to AXI).
- `a_ready = (state==IDLE)`; `d_*` and every AXI `*valid` come from registers / the state, so there is no combinational path from ready to valid (spec §4.1).
- Writes: `aw_done` and `w_done` are tracked separately, and `bready` is raised only after both are done; AccessAck is sent only after B returns (§5.5).
- `d_error = resp[1]` (SLVERR / DECERR); the opcode does not change on an error (Get → AccessAckData).
- Local checks: opcode ∉ {0,1,4}, a_param≠0, a_size>log2(DW/8), misaligned address, mask bits outside the active lanes, incomplete Get/PutFull mask.
- A PutPartialData with an all-zero mask is legal and becomes an AXI write with WSTRB=0 (memory is unchanged).
- `awprot/arprot = 0`, `d_param = 0`, `d_sink = 0`; `a_address` is passed to AXI unchanged.

## v2 design notes (`tlul2axil_q.v`)
- Same ports as v1. Parameters `QD` (request FIFO depth, default 4), `OD` (max in flight, default 4), `RSD` (response FIFO depth, default 2).
- Requests of the same type are issued back-to-back; when switching between read and write, the bridge waits until the other type has no outstanding transactions (drain), so a later read can never overtake an earlier write.
- AXI4-Lite has no IDs, so responses come back in issue order; an in-flight FIFO stores source/size/opcode for each one. Local errors are queued in the same FIFO, so responses stay in acceptance order.

## Testbench checks
- Scoreboard: reference memory + the expected response per source (opcode/size/source/error/read data, compared on active lanes only).
- Exactly one response per request; nothing missing at the end; the AXI AW/W/B/AR/R counts equal the number of forwarded requests.
- AXI AW/W/AR: VALID must not drop before the handshake and the payload must not change; the same for TL D.
- AXI address / data / WSTRB must match the accepted TL request (checked in order).
- Reset ≥ 100 cycles (§3.2.2), outputs checked during reset; reset in the middle of a transaction (T11).
- The host randomly withdraws requests that were not accepted (TL allows this) and stalls d_ready for a bounded time (§4.3).
- The slave randomly picks AW first / W first / same cycle, random ready and B/R latency, SLVERR/DECERR regions (top address nibble = 8 / F).
- v2 only: T12 (all queues full while D is blocked), T13 (Get then Put to the same word with a slow read).

## Verification results
- v1 and v2: seeds 1–40 pass (Icarus Verilog); seeds 1–10 also pass on Xcelium.
- v1 mutation tests (bugs injected on purpose to confirm the TB catches them): 8/8 caught
  - BRESP error ignored, ack before B returns, AW sent twice, wrong d_source, mask check removed, Get answered with AccessAck on error, wrong read data, d_valid dropped before d_ready.
- v2: two design variants without the drain rule and 8 injected bugs all fail (caught).

## Still to do
- Synthesis (DC/Genus + gscl45nm), gate-level sim, Innovus APR and PrimeTime STA for v2 (v1 is done).
