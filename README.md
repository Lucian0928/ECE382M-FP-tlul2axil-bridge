# ECE382M-7 Final Project Group 13: TL-UL to AXI4-Lite Bridge

Members: Yen-Yu Chen, Chia-Huang Chen, Amaury Jayr, Hao-Yu Chang

| Path | Contents |
|---|---|
| `FP.pdf` | Project proposal |
| `tlul2axil-bridge/bridge/rtl/` | Bridge RTL: `tlul2axil.v` (v1, one transaction at a time) and `tlul2axil_q.v` (v2, queued) |
| `tlul2axil-bridge/bridge/tb/` | Testbench and AXI4-Lite slave model |
| `tlul2axil-bridge/bridge/Makefile` | `make sim`, `make regress`, `make nc` (NC-Verilog); `make sim_q`, `make regress_q`, `make nc_q` for v2 |
| `tlul2axil-bridge/report/` | Interim report, final presentation and figures. Files ending in `_v2` are the revised versions that add the queued bridge; the originals are kept unchanged |
| `tlul2axil-bridge/FP_implementation_plan.md` | Implementation plan |

## Run the simulation
```bash
cd tlul2axil-bridge/bridge
make sim          # Icarus Verilog
make nc           # NC-Verilog on the course server
```

## v2: queued bridge (`tlul2axil_q.v`)
Same ports as v1 (top module `tlul2axil_q`). It answers the final-presentation
feedback about transaction queuing:
- a request FIFO (`QD`, default 4) lets the host send the next request without
  waiting for the previous response (TileLink allows this with different `a_source`);
- up to `OD` (default 4) transactions are in flight on AXI; reads and writes are
  issued back-to-back, and a read/write switch waits for the other type to drain
  so a later read can never overtake an earlier write (or the reverse);
- a 2-entry response FIFO drives the D channel from registers.

Verification: the same testbench (`-DQUEUED`) passes seeds 1-40, plus new directed
tests T12 (all queues full while D is blocked) and T13 (write right after a read).
Removing the drain rule (two design variants) or any of 8 injected bugs makes it fail.

Throughput, 64 back-to-back requests, cycles per transaction (from `make sim_q` PERF lines):

| AXI slave | latency | v1 | v2 |
|---|---|---|---|
| simple (1 outstanding) | 0 | 6.00 | 4.04 |
| simple (1 outstanding) | 4 | 10.00 | 8.04 |
| pipelined | 0 | 4.00 | 1.06 |
| pipelined | 4 | 8.00 | 1.82 |
| pipelined, alternating Put/Get | 4 | 8.00 | 7.03 |

**Synthesis / APR of v2:** use the same scripts as v1, read `rtl/tlul2axil_q.v`
and set the top module to `tlul2axil_q`.

## Working together
Please work on a branch and open a pull request instead of pushing to `main` directly:
```bash
git checkout -b your-name/feature
git push -u origin your-name/feature
```
