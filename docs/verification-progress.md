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
