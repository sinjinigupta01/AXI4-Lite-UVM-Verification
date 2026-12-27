# AXI4-Lite UVM Verification

A SystemVerilog AXI4-Lite register peripheral and a self-checking UVM testbench.
The regression runs with Docker, Verilator 5.054, Accellera UVM 2020.3.1 and Z3 for constrained randomization.

[![AXI4-Lite UVM verification](https://github.com/sinjinigupta01/AXI4-Lite-UVM-Verification/actions/workflows/verification.yml/badge.svg?branch=main)](https://github.com/sinjinigupta01/AXI4-Lite-UVM-Verification/actions/workflows/verification.yml)

## Extended verification and SPI integration

[Measured results](docs/verification-progress.md) · [Commands, register map and fault injection](docs/subsystem.md) · [UVM RAL](docs/ral.md) · [Verification plan and traceability](docs/verification-plan.md) · [Error log](docs/error-log.md)

The extended SystemVerilog peripheral supports overlapping reads and writes. The stress bench checked 102,400 transactions over 50 seeds. The SPI wrapper adds two four-entry FIFOs and masked interrupts. Each RX variant passed 1,024 direct loopback words and 32 clocked echo frames across all four SPI modes. The echo test checks that a full RX FIFO blocks launches and that queued words resume in order. See the results for formal scope, coverage denominators and physical timing.

## Are the tests strong enough?

Coverage shows what was exercised, not whether a mistake would be noticed. So every simple RTL bug was planted, one at a time: a wrong operator, a missing reset, a forgotten condition.

| Design | Bugs planted | Caught | No visible effect | Missed |
|---|---:|---:|---:|---:|
| `axi_lite_regs` | 134 | 125 | 9 | 0 |
| `axi_lite_peripheral` | 199 | 188 | 11 | 0 |
| `axi_spi` wrapper and its register hooks | 142 | 141 | 1 | 0 |

The first run found real holes, such as a FIFO that was never reset while it held data. The [error log](docs/error-log.md) describes each one, why it was there and how it was closed. The audit itself runs in CI in [dv-regression-framework](https://github.com/sinjinigupta01/dv-regression-framework).

## Original four-register regression results

The implementation pull request documents successful local smoke and regression runs using Verilator 5.054 and Accellera UVM 2020.3.1. The pull request GitHub Actions workflow also passed.

| Regression seed | Reads checked | Writes checked | UVM errors / fatals |
| --- | ---: | ---: | ---: |
| 1 | 96 | 90 | 0 |
| 17 | 96 | 90 | 0 |
| 101 | 96 | 90 | 0 |
| Total | 288 | 270 | 0 |

All defined read and write functional coverage bins were hit in each regression. This represents coverage of the specified test plan, not full AXI4-Lite protocol compliance or 100% RTL code coverage.

See [PR #1 validation](https://github.com/sinjinigupta01/AXI4-Lite-UVM-Verification/pull/1) and the [CI workflow history](https://github.com/sinjinigupta01/AXI4-Lite-UVM-Verification/actions/workflows/verification.yml).

## Additional UVM tests

- `axi_random_regression_test` uses a factory sequence override and constrained-random AXI items, with directed coverage anchors plus 128 randomized write/read pairs per seed.
- `axi_counter_rollover_test` uses RAL backdoor initialization, frontdoor reads and hardware completion pulses to exercise all 32 counter bits in both directions. See [scope and checks](docs/ral.md#counter-coverage-regression). 

The driver publishes a request snapshot before driving the pins. The passive monitor publishes completed bus transactions. The scoreboard independently checks intent, actual response and register contents, and rejects unmatched requests. A negative test flips a real WDATA bit and requires exactly one `AXI_INTENT` error, with no other UVM errors or fatals.

The UVM runner requires all 40 explicit functional targets (4 read crosses, 12 write crosses, 16 strobe masks, 4 registers and 4 invalid-address targets). It saves numbered request traces, compares the first seed byte-for-byte against a replay, and verifies that other seeds generate different random request streams. The negative control is isolated from passing tests. These tests do not change the standalone stress coverage denominator.

## Concurrent UVM and RTL coverage

The duplex UVM test uses separate read and write agents and sequencers, a passive
cycle monitor, independent intent queues and a cycle-aware register scoreboard.
It checks simultaneous outstanding read/write traffic, old-data read/commit
collisions, backpressure on a second same-direction request, six reset-abort
windows and post-reset recovery. Each seed must meet 15 additional observed targets,
complete 121 reads and 97 writes, and account for seven aborted requests.
The runner also checks exact seed replay.

The merged positive UVM coverage report includes only the four-register DUT's
line, branch, expression and toggle instrumentation. CI checks 100% line and
branch and expression coverage, at least 99.4% toggle coverage and no unexpected
uncovered toggle points. The report records every missed point, including the
constant-zero response low bits. See the [verification plan](docs/verification-plan.md)
for requirement-to-test mapping, coverage scope and reproducible commands.

[Measured PR run](https://github.com/sinjinigupta01/AXI4-Lite-UVM-Verification/actions/runs/52048499931):
654 completed concurrent operations and 21 reset-aborted requests across three
seeds, 15/15 targets on every seed, exact replay, and no unexpected UVM errors.
DUT-only coverage was 3/3 line, 24/24 branch, 40/40 expression and 688/692 toggle
(99.42%). The remaining four toggle directions are the constant-zero
`BRESP[0]` and `RRESP[0]` bits.

## Register map

| Byte address | Register | Access | Reset |
| --- | --- | --- | --- |
| `0x00` | REG0 | Read/write | `0x00000000` |
| `0x04` | REG1 | Read/write | `0x00000000` |
| `0x08` | REG2 | Read/write | `0x00000000` |
| `0x0C` | REG3 | Read/write | `0x00000000` |

The slave accepts write addresses and write data independently, in either order
or in the same cycle. It allows one outstanding write and one outstanding read.
Each asserted `WSTRB` bit updates one byte. A zero strobe leaves the register
unchanged and returns `OKAY`. Misaligned or unmapped addresses return
`SLVERR`, with zero read data and no register updates. A read accepted on the
same edge as a write commits samples the old register value.

## Clock and reset

Everything runs on one clock, `clk`, so there is no clock domain crossing in this design. The SPI wrapper shares that clock with the SPI master. The master generates SCLK from it, and MISO timing against SCLK is covered in the [SPI project](https://github.com/sinjinigupta01/SPI-Master-RTL-to-STA/blob/main/docs/CDC.md).

`rst_n` is a synchronous reset, active low. AXI requires reset to be released on a clock edge, and this design relies on that: whoever drives `rst_n` from an asynchronous source must put a reset synchronizer in front of it.

## Run the tests

With Git, Bash, and Docker on Linux, macOS, or WSL, run:

```sh
scripts/run-verification.sh smoke       # reset read, full-word write, readback
scripts/run-verification.sh regression  # extended test at seeds 1, 17, and 101
scripts/run-verification.sh random      # constrained-random transaction pairs
scripts/run-verification.sh random 17   # replay a specific seed
scripts/run-verification.sh negative    # detect a corrupted bus write
scripts/run-verification.sh duplex      # concurrent requests and reset recovery
scripts/run-verification.sh duplex 17   # replay a concurrent seed
scripts/run-verification.sh ral         # RAL and counter rollover
scripts/run-verification.sh             # all positive suites + negative
```

Compilation and test logs and per-run Verilator coverage databases are saved in
`build/logs/`. GitHub Actions uploads that directory as the `uvm-verification`
artifact. The random mode builds a solver-enabled image from the pinned Verilator base and records the Z3 version. Positive runs pass when the simulator exits successfully, the scoreboard
completes its checks, UVM reports zero errors and fatals, and the coverage
database exists. Extended tests also require every functional coverage
combination listed below.

## Verification plan

| Scenario | Check |
| --- | --- |
| Reset and register readback | Observe zero after reset. Compare reads against a byte-masked reference model. |
| Write channel independence | Exercise simultaneous, address-first, and data-first handshakes and observe which order actually occurred. |
| Byte writes | Exercise all 16 strobe masks, including no-op and full-word writes, and check the resulting data. |
| Invalid accesses | Check both read and write responses on misaligned and unmapped addresses. Check that the invalid writes leave the register model intact. |
| Backpressure | Hold off read and write response acceptance. Assertions check that valid and payloads stay stable until accepted. |
| Intent and negative control | Compare immutable request snapshots with passive monitor transactions. Require detection of a deliberately corrupted physical write. |
| Coverage | Require all mapped registers, both invalid-address categories on reads and writes, and all strobe masks. Cross observed response by stall for reads and observed channel order by response by stall for writes. |

The serialized driver covers read-after-write ordering and independent write handshakes.
The separate duplex UVM environment covers concurrent traffic and reset during
transactions. See the [requirement matrix](docs/verification-plan.md).

## Source layout

- `rtl/axi_lite_regs.sv` — register bank and AXI4-Lite channels
- `tb/axi_lite_if.sv` — interface and channel assertions
- `tb/axi_lite_pkg.sv` — UVM package and shared declarations
- `tb/uvm/` — separate transaction, sequence, driver, monitor, agent, scoreboard, coverage, environment, and test headers
- `tb/uvm/axi_duplex_pkg.sv` and `tb/uvm/duplex/` — concurrent UVM environment
- `tb/tb_top.sv` — DUT hookup, clock, reset, and watchdog
- `scripts/rtl_coverage.py` — DUT-only coverage union and threshold report
- `scripts/run-verification.sh` — reproducible compilation and seeded runs
