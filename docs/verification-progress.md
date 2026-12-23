# Verification progress

## 1 · Extended register bank · 2026-12-15

Shared branch `feature/axi-verification-subsystem` started at main c9f20e2 and fast-forwarded to 2d55cc3 for the existing corner tests. No changes to the standalone four-register RTL or UVM bench.

| Check | Local evidence |
|---|---|
| Original directed bench, Verilator 5.054 | Both clean controls passed. All 10 seeded faults triggered their expected diagnostics |
| Extended peripheral, Verilator 5.054 | Strict lint passed. 114 reads and 140 writes passed plus a stalled same-address collision and reset during pending responses and a partial write |
| Extended synthesis, YoWASP Yosys 0.71 | Generic synth -noabc and check -assert passed with 1,553 generic cells. The local WebAssembly run stopped during ABC, so the workflow runs native Yosys with ABC |

Reproduce with the [register specification and commands](extended-registers.md). The workflow [peripheral.yml](../.github/workflows/peripheral.yml) runs in parallel with the existing UVM job. The mutation score applies to the original directed bench only.

The next milestone at that point was the extended UVM register model against axi_lite_peripheral. Treat STATUS as an external snapshot, the counter and sticky flags as hardware-updated, and DEVICE_ID as constant. The standalone map reserves the FIFO addresses.


## 2 · Extended UVM register model · 2026-12-16

Run `scripts/run-verification.sh ral`. See [RAL notes](ral.md) for the adapter, explicit monitor predictor, checks and exclusions. The shared driver returns RDATA and response codes on its request. The original DUT and tests remain in place.

Local Verilator 5.054 and Accellera UVM 2020.3.1 ran the eight-word model with 449 successful observations, one expected rejected write, 930 value comparisons, 96 RW bits exercised, all 16 CONFIGURATION masks and two reset sweeps. Zero UVM errors or fatals. Of 90 UVM warnings, 88 concern intentional volatile mirror reads at quiescent points and two concern disabled DPI.

Individual field.write expanded to a full register access in the initial run. The final mask sequence drives explicit strobes and checks the observed mask. Static backdoor reads cover seven values. Only CONTROL accepts a deposit. DEVICE_ID is constant. Milestone 3 adds a separate event-aware scoreboard for concurrency, including stalled responses and hardware events between reads.

## 3–6 · Accelerated implementation on December 17, 2026

[Reproduction and fault guide](subsystem.md) · [tested RTL c01074c](https://github.com/sinjinigupta01/AXI4-Lite-UVM-Verification/commit/c01074c0e397d1309e6f6b7563df8f2253ee471d) · [verification jobs](https://github.com/sinjinigupta01/AXI4-Lite-UVM-Verification/actions/runs/50139038715) · [route reports](https://github.com/sinjinigupta01/AXI4-Lite-UVM-Verification/actions/runs/50139038381)

| Experiment | Result |
| --- | --- |
| Concurrent pin-level stress, seeds 1–49 and 101 | 51,200 checked reads and 51,200 checked writes. 10,134 mapped same-address read/commit collisions within that traffic. No unexpected responses. |
| Functional targets | 80/80 planned combinations. All four reset windows at delays 0–3. |
| DUT-only instrumentation | Line 18/18, branch 18/18, toggle 1,230/1,274 (96.55%). No manual exclusions. |
| Fault injection | AXI 5/5 and SPI 3/3 detected, both controls clean before and after. |
| Formal | Z3 k-induction passed with depth 5. All four covers reached in steps 3–4 with a bound of 12. |
| End-to-end SPI | 256 checked words per mode per variant. 1,024 per variant, zero mismatches. Four deliberate aborts per variant excluded. |
| RX register activity | Shift 32,696 transitions, indexed 5,002. 84.70% fewer over matched measurement windows, independently counted from VCD. |

Results are from separate experiments. Do not add UVM replays to the standalone stress count, treat the original mutation suite as coverage of the new RTL, or interpret register activity as power savings.

### Route snapshot at c01074c

Nangate45 typical, 200 MHz, 0.5 ns I/O budget and 0.1 ns uncertainty. Values below use the precision in the original finish reports. Setup TNS was zero. Each route had zero reported setup, hold and final detailed-route violations.

| Design | Cell area (µm²) | Worst setup (ns) | Worst hold (ns) |
| --- | ---: | ---: | ---: |
| Standalone | 3,242 | +3.57 | +0.01 |
| Shift RX | 4,220 | +3.58 | 0.00 rounded |
| Indexed RX | 4,283 | +3.75 | 0.00 rounded |

The indexed build used 63 µm² more cell area. Compare the two integrated variants only. The standalone design has different ports. For the separate negative timing controls, see the [timing lab](../physical/slack_lab.tcl) and [checker](../physical/check_slack.py). Only the active in-memory uncertainty changes. The checker compares the worst setup and hold values, detects a deliberate violation of each type and compares all reported endpoints after restoring the original budget.

## 4 · Coverage follow-up · 2026-12-18

Replayed main 52b2b71 and the expanded bench with Verilator 5.054. Both checked 51,200 reads, 51,200 writes and 10,134 mapped collisions over seeds 1–49 and 101. The [coverage plan](subsystem.md) grew from 80 to 106 bins, all hit. The bench now has 32 assertions. Four Python report tests passed.

Line and branch remained 18/18 each. The seed 101 carry test raised toggle hits from 1,230 to 1,240 of 1,274 (97.33%). No waivers. Counter bits 17–31 and the constant low response bits remain uncovered. Counter wraparound remains untested.

The extended AXI fault lab detected both new faults (counter stride and error set priority) plus all five existing faults with passing clean controls. The original ten four-register mutations remain in the directed CI job. See the PR checks for the full UVM, integration and formal reruns.

## 5 · Formal progress and routed timing · 2026-12-19

At bb4efc5, [SymbiYosys and Z3](https://github.com/sinjinigupta01/AXI4-Lite-UVM-Verification/actions/runs/50525062734/job/155898733375) passed safety and progress by induction at configured depths 5 and 10. No counterexamples. All 14 covers reached within depth 12. The [assumptions](subsystem.md#formal-and-physical-scope) allow arbitrary stalls for safety. With the partner offered within three cycles and at most two response stalls, retirement takes at most three cycles for reads and seven for writes unless reset intervenes. Both limits were witnessed.

[Standalone OpenROAD](https://github.com/sinjinigupta01/AXI4-Lite-UVM-Verification/actions/runs/50525062786/job/155898733460) finished at 5 ns on Nangate45 typical, area 3,242 µm². Extracted setup and hold slack were +3.56816 ns and +0.00623 ns across 402 reported paths each, zero violations. Separate negative controls gave −0.43184 ns setup and −0.04377 ns hold. Restored slacks matched exactly. See `timing-standalone/timing.json` in the workflow artifacts. The 6.23 ps hold margin is single-corner evidence only. Multi-corner timing and external SPI timing remain open.

## 6 · SPI integration and final regression · 2026-12-20

[Integration run at d2b823f](https://github.com/sinjinigupta01/AXI4-Lite-UVM-Verification/actions/runs/50723321578/job/156520359023) used the pinned master bc6d09c. Both receiver variants passed all four modes. Each checked 1,024 direct words plus 32 [clocked echo frames](subsystem.md#clocked-echo-slave), including 16 simultaneous RX completions and pops. The new test filled both FIFOs, stalled launches, checked selective IRQ clearing and verified ordered recovery. The SPI fault lab caught 4/4 including bypassed RX capacity. AXI caught 7/7 extended faults and [10/10 original faults](https://github.com/sinjinigupta01/AXI4-Lite-UVM-Verification/actions/runs/50723321681).

The standalone stress run repeated 102,400 transfers, 106/106 bins, 100% line and branch, and 97.33% toggle coverage. Both induction proofs passed and all 14 covers were reached.

[OpenROAD rerun](https://github.com/sinjinigupta01/AXI4-Lite-UVM-Verification/actions/runs/50723321536) on Nangate45 typical at 5 ns, extracted parasitics and zero reported setup or hold violations.

| Design | Area (µm²) | Setup slack (ns) | Hold slack (ns) |
| --- | ---: | ---: | ---: |
| Standalone | 3,242 | +3.56816 | +0.00623 |
| Shift RX | 4,090 | +3.67132 | +0.00291 |
| Indexed RX | 4,123 | +3.71380 | +0.00342 |

Indexed RX added 33 µm² relative to shift RX in this run. The direct loopback window measured 5,002 versus 32,696 RX register transitions. The echo frames are outside that window. Hold margins are small. Multi-corner signoff, board timing and measured power remain outside this experiment.
