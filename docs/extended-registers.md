# AXI4-Lite peripheral

The extended top is `axi_lite_peripheral`. Keep `axi_lite_regs` for the four-register UVM and mutation benchmarks. These are separate address maps.

## Software contract

All offsets are byte addresses. Each register uses 32 bits. The active-low synchronous reset takes priority over bus and hardware activity. It cancels buffered requests and pending responses.

| Offset | Name | Access | Reset | Behavior |
|---|---|---|---|---|
| 0x00 | CONTROL | RW | 0 | Drives control_o |
| 0x04 | STATUS | RO | External | Snapshot of status_i. Drive zero during reset |
| 0x08 | INTERRUPT_STATUS | W1C | 0 | Sticky interrupt_set_i bits |
| 0x0C | INTERRUPT_ENABLE | RW | 0 | Enables delivery of individual pending bits |
| 0x10 | CONFIGURATION | RW | 0 | Drives configuration_o |
| 0x14 | ERROR_STATUS | W1C | 0 | Sticky error_set_i bits |
| 0x18 | PERFORMANCE_COUNTER | RO | 0 | Counts clocks with transfer_done_i high, modulo 2^32 |
| 0x1C | DEVICE_ID | RO | 0x41584901 | Fixed identifier |

* WSTRB bit 0 selects bits 7 through 0, up to bit 3 for bits 31 through 24. Zero strobes on writable addresses return OKAY without a software update.
* A write of one clears just the strobed bits of a W1C register. For each bit, the next state is (pending AND NOT clear) OR hardware_set. A simultaneous set wins. Hardware events are synchronous. irq_o is high if any pending bit is enabled. Masking preserves pending events. Errors have a separate input and do not implicitly assert an interrupt.
* Writes to RO addresses always return SLVERR, even with zero strobes. Misaligned or unmapped accesses return SLVERR and invalid reads return zero. Rejected writes have no software side effects. Hardware updates continue independently.
* AW and W may arrive in either order. Commit occurs one rising edge after both halves have been captured. B and R responses remain stable until acceptance. There is one outstanding operation per direction. An AR handshake coincident with commit or a hardware update observes the previous stored state. STATUS samples the live input on the AR edge.

## SPI integration

The standalone top rejects 0x20 and 0x24. In the [SPI wrapper](subsystem.md), compile with AXI_SPI to use TX at 0x20 and RX at 0x24. A low-byte write pushes once on commit and an accepted read pops once at AR. See the wrapper contract for interrupt and error fields.

## Reproduce

Run from the repository root with Verilator 5.054, a C++20 compiler, Make, Python 3 and Yosys.

```sh
verilator --lint-only -Wall rtl/axi_lite_peripheral.sv
verilator --binary --timing -j 3 --top-module axi_peripheral_tb rtl/axi_lite_peripheral.sv tb/axi_peripheral_tb.sv
obj_dir/Vaxi_peripheral_tb
yosys -p 'read_verilog -sv rtl/axi_lite_peripheral.sv; synth -top axi_lite_peripheral; check -assert; stat'
python3 scripts/check_mutations.py
```

The [mutation guide](axi-debug-lab.md) describes the original peripheral. The [extended bench](../tb/axi_peripheral_tb.sv) checks all 16 strobe masks at every writable offset, write-channel ordering, hardware events, RO and invalid accesses, response stalls, collisions and reset.
