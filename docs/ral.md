# UVM register verification

Run `scripts/run-verification.sh ral` from the repository root with Bash, Git and Docker. The runner pins Verilator 5.054 and Accellera UVM 2020.3.1. The separate RAL job publishes the compile log and simulator transcript as the `axi-ral` artifact. The original smoke and regression commands still use the four-register DUT.

## Model and transaction path

[axi_ral_pkg.sv](../tb/axi_ral_pkg.sv) builds an eight-word, byte-addressed, little-endian block for the [extended map](extended-registers.md). Each word has four 8-bit fields. UVM checks a field's starting byte enable when predicting a write, so splitting on lane boundaries matters for partial writes. W1C applies at field level with RW map rights. STATUS has no hardware reset value. STATUS, both sticky registers and PERFORMANCE_COUNTER are volatile.

1. A register access reaches the existing AXI sequencer through the map and adapter. The driver returns observed read data and AXI responses on the request before item_done.
2. The existing monitor pairs accepted address and data beats. The predictor consumes completed observations, discards error responses and delegates successful accesses to uvm_reg_predictor. Auto prediction is disabled.
3. The test compares the mirror with independent expected data immediately after writes, before a read can repair the prediction. It then checks bus readback, the mirror and direct samples. The test also calls mirror with UVM_CHECK.
4. The test reads volatile words after injecting hardware events and keeps the inputs quiescent while comparing snapshots. A bus predictor alone cannot observe hardware-only changes between transactions.

## Test boundaries

* Perform two reset sweeps, including a reset after live traffic. The fixture holds external STATUS at zero during both. Hardware reset is separate from model.reset().
* Walk a one and restore zero for every bit of CONTROL, INTERRUPT_ENABLE and CONFIGURATION. Exclude read-only and sticky words from this ordinary RW bit bash. Test W1C by setting hardware bits, enabling a pending interrupt and clearing selected bits. Check the counter with a completion pulse.
* In this UVM release, field.write on a shared word can expand into a full-word operation. The mask sequence uses the adapter explicitly and checks the monitor's WSTRB for all 16 CONFIGURATION masks. A deliberate DEVICE_ID write must return an error with the mirror preserved.
* UVM_NO_DPI disables generic HDL string lookup. [tb_ral.sv](../tb/tb_ral.sv) connects a custom uvm_reg_backdoor to static DUT paths for seven readable values. DEVICE_ID is a literal with no state and is checked over AXI only. CONTROL and PERFORMANCE_COUNTER support test-only poke while quiescent. The latter is still read-only on the AXI bus. An idle, between-edge force/release deposits a value, followed by bus readback and a normal overwriting write. No RTL changes are needed.
* Expect library notices for disabled DPI, warnings about inspecting volatile mirrors and a Verilator multiple-driver diagnostic for the test-only CONTROL release. The standalone RTL lint runs separately. Test failure, a missing completion marker, or nonzero UVM error or fatal counts fail the RAL job.
* These transactions are serialized. Future concurrent hardware event handling needs independent event and commit tracking. A delayed B response alone cannot establish the ordering of a simultaneous read and write.

## Counter coverage regression

The same RAL build runs `axi_counter_rollover_test` separately from the original test.
It initializes the read-only performance counter near each carry boundary using a custom
backdoor deposit with hardware events idle. A frontdoor read, monitor prediction and
backdoor peek check the initial value and the result of one real completion pulse.
It also checks idle holds, an AXI write rejection, wrap from all ones to zero and
reset after a nonzero value. The test requires every counter bit to rise and fall
during actual completion pulses (64 bit/direction targets). Deposit transitions
are deliberately excluded from this metric. This is not a new merged RTL toggle
coverage percentage; the standalone stress runner remains separate.
