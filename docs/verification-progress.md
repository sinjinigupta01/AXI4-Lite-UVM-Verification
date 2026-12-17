# Verification progress

## 1 · Extended register bank · 2026-12-15

Shared branch `feature/axi-verification-subsystem` started at main c9f20e2 and fast-forwarded to 2d55cc3 for the existing corner tests. No changes to the standalone four-register RTL or UVM bench.

| Check | Local evidence |
|---|---|
| Original directed bench, Verilator 5.054 | Both clean controls passed. All 10 seeded faults triggered their expected diagnostics |
| Extended peripheral, Verilator 5.054 | Strict lint passed. 114 reads and 140 writes passed plus a stalled same-address collision and reset during pending responses and a partial write |
| Extended synthesis, YoWASP Yosys 0.71 | Generic synth -noabc and check -assert passed with 1,553 generic cells. The local WebAssembly run stopped during ABC, so the workflow runs native Yosys with ABC |

Reproduce with the [register specification and commands](extended-registers.md). The workflow [peripheral.yml](../.github/workflows/peripheral.yml) runs in parallel with the existing UVM job. The mutation score applies to the original directed bench only.

Next, build the extended UVM register model against axi_lite_peripheral. Treat STATUS as an external snapshot, the counter and sticky flags as hardware-updated, and DEVICE_ID as constant. The FIFO addresses remain reserved until SPI integration.


## 2 · Extended UVM register model · 2026-12-16

Run `scripts/run-verification.sh ral`. See [RAL notes](ral.md) for the adapter, explicit monitor predictor, checks and exclusions. The shared driver returns RDATA and response codes on its request. The original DUT and tests remain in place.

Local Verilator 5.054 and Accellera UVM 2020.3.1 ran the eight-word model with 449 successful observations, one expected rejected write, 930 value comparisons, 96 RW bits exercised, all 16 CONFIGURATION masks and two reset sweeps. Zero UVM errors or fatals. Of 90 UVM warnings, 88 concern intentional volatile mirror reads at quiescent points and two concern disabled DPI.

Individual field.write expanded to a full register access in the initial run. The final mask sequence drives explicit strobes and checks the observed mask. Static backdoor reads cover seven values. Only CONTROL accepts a deposit. DEVICE_ID is constant. The next milestone needs a separate event-aware scoreboard for concurrency, including stalled responses and hardware events between reads.
