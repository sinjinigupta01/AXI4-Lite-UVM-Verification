# AXI and SPI verification lab

The original four-register UVM example still runs independently. The extended top has eight registers. Building the SPI wrapper with `-DAXI_SPI` adds two FIFO ports to that map. Use the matching RTL and testbench together. All scenarios below are intentional test cases, including the negative controls.

## Reproduce

Use Linux with Python 3.11+, GNU Make, a C++20 compiler and Verilator 5.054. The [CI workflow](../.github/workflows/stress.yml) shows the tool setup. For the UVM run install Docker. For formal use SymbiYosys, Yosys and Z3.

```sh
mkdir -p build
git clone https://github.com/sinjinigupta01/SPI-Master-RTL-to-STA.git build/spi
git -C build/spi checkout --detach bc6d09c7fe748c27dc6fdfca2f2acd2b0d0d981b
export CXXFLAGS=-std=c++20
bash scripts/subsystem.sh
python3 scripts/stress.py 1 17 101
bash scripts/stress-uvm.sh
sby -f formal/axi.sby
```

The standalone and UVM runners both call `stress_if.run_bus`. UVM manages the virtual interface and objection. The high-volume runner uses the same pin monitor without UVM startup. Their random streams differ, so compare totals and invariants, not individual packets. Replay the failing seed in its original runner. The existing RAL and four-register agents are unchanged.

## How a transfer is checked

The test schedules AW and W independently with zero to three cycles of delay, and AR with a separate delay or at commit. Each pair drains before the next. One read and one write can be active together. The scoreboard captures address and data on separate handshakes. It snapshots expected RDATA before applying the write, then applies hardware events. A stalled response must keep its original payload. Reset cancels pending operations. Every seed first aborts AW-only, W-only, stalled B and stalled R at four delays.

| Observed combination | Covered / planned |
| --- | --- |
| Write order × response × stall | 12 / 12 |
| Read response × stall | 4 / 4 |
| RW, W1C or rejected write × strobe mask | 48 / 48 |
| Pending state × reset delay | 16 / 16 |
| Same-address policy × write order × read stall | 18 / 18 |
| W1C register × effective clear × hardware set | 8 / 8 |

The collision cross counts mapped reads accepted on the write commit cycle and sampled through R retirement. The policies are RW, W1C and RO. The W1C cross samples bit 0 of each sticky register when already set, with byte enable applied to the clear request. The assertions check all 32 bits for set priority and effective clear.

Of 32 concurrent assertions, 24 use bus and peripheral pins, including partial write waits and response timing. Eight inspect internal state for counter behavior, masked interrupts and sticky flags. The scoreboard uses only pins.

Seed 101 drives 65,535 completion cycles after reset. Its first two reads sample the counter on the next increment and after it, checking 0xffff and 0x10000. The warmup adds no AXI transactions. Replay with `python3 scripts/stress.py 101` after compilation.

The report counts Verilator points hit at least once in the standalone peripheral RTL. Testbench instrumentation and the optional SPI build are outside this scope. No DUT points are waived. Counter bits 17–31 remain untouched by the short runs. BRESP[0] and RRESP[0] stay zero for both supported codes. These account for all 34 missing directions in `build/stress/toggle.miss`.

Runs of 50 or more distinct seeds require 100,000 checked transfers, all 106 bins, and at least 95% line, 90% branch and 90% toggle coverage. Short replays skip aggregate gates. Every seed must complete 1,024 reads and 1,024 writes with consistent instrumentation. Run `python3 scripts/test_stress.py` for negative report tests.

## Deliberate fault and repair exercises

Run `python3 scripts/fault_lab.py` and `python3 scripts/fault_lab.py --spi`. Each runner compiles a clean control, changes one expression in a temporary source, checks for an assertion failure, then rebuilds the clean source. A timeout, build failure or unexpected success fails the exercise. The last control must pass. These eleven injected bugs are separate from the ten original mutations.

| Injected mistake | Observed symptom | Restored behavior |
| --- | --- | --- |
| Swap byte selects 0 and 1 | State differs from the masked model | Preserve each WSTRB lane |
| Keep BVALID after acceptance | Extra write response | Clear on B handshake |
| Replace stalled RDATA with live STATUS | Read comparison fails | Latch once at AR acceptance |
| Preserve AW across reset | Next address unexpectedly blocked | Flush both partial channels |
| Let W1C override an interrupt set | Interrupt set assertion fails | Apply hardware set last |
| Increment counter by two | Counter step assertion fails | Count each completion once |
| Let W1C override an error set | Error set assertion fails | Apply hardware set last |
| Pop again on stalled RVALID | Expected 0x49, received 0x00 | Pop only on accepted RX address with data available |
| Enqueue a fifth byte | FIFO count exceeds four | Reject the write and latch overflow |
| Ignore RX capacity | Queued TX starts while RX is full | Reserve an RX slot before launch |
| Invert CPOL | Independent MOSI decoder sees incorrect order | Sample the requested polarity at launch |

## Register and FIFO contract

The [eight-register map](extended-registers.md) remains the base. The two FIFOs store four bytes each. The wrapper and master share a system clock. Hold reset for four clocks and allow four clocks for synchronized release in this test.

| Offset | Function |
| --- | --- |
| 0x00 | CONTROL bit 0 permits new SPI launches. A running word finishes. |
| 0x04 | STATUS bit 0 RX empty, bits 3:1 TX occupancy, bits 6:4 RX occupancy, bit 7 busy |
| 0x08, 0x0C | Pending W1C and enable. Bits 0, 1, 2 mean completion, TX overflow and RX underflow respectively. |
| 0x10 | CONFIGURATION bits 1:0 are CPOL and CPHA. Set before enabling. |
| 0x14 | ERROR_STATUS bits 0 and 1 record overflow and underflow. Clear separately from pending interrupts. |
| 0x18 | Number of completed words since reset |
| 0x20 | TX write only. WSTRB[0] pushes the low byte at commit. Full returns SLVERR. A masked low byte is a no-op. |
| 0x24 | RX read only. Pop once on AR, return zero and SLVERR if empty. |

The [AXI wrapper](../rtl/axi_spi.sv) connects the register bank to the [SPI master at bc6d09c](https://github.com/sinjinigupta01/SPI-Master-RTL-to-STA/tree/bc6d09c7fe748c27dc6fdfca2f2acd2b0d0d981b). A TX commit enqueues one byte. Launch consumes the head and reserves space for the result. Completion writes the received byte, increments WORD_COUNT and raises a sticky event. An RX address handshake removes one byte even when RREADY stays low.

### Direct loopback

The first test connects MOSI to MISO. A full RX queue blocks new launches. A separate serial monitor decodes eight bits using the requested CPOL/CPHA, then the bus checker compares every received byte with the known sequence. The loopback is a wire model, not an external slave timing model.

Each mode aborts one word on reset, verifies an empty RX read, then sends 64 batches of four distinct bytes with stalled B and R responses. Attempting a fifth write before enabling tests overflow. The four aborted words and rejected writes do not enter the 1,024-word total. The two implementations use the same payload formula and sample window. The VCD parser independently counts changes in `master.rx_shift` while `measuring` is high. These are local RTL transitions, not chip power estimates.

### Clocked echo slave

The second test in [spi_loop.sv](../tb/spi_loop.sv) runs after the activity measurement. The slave observes chip select and serial edges on the system clock. It returns 0xA5 first and then the preceding MOSI byte, so a direct wire would fail. It checks idle polarity, 16 edges, eight samples and the expected payload on every frame. The AXI checker separately predicts the eight replies per mode. The eighth transmitted byte is checked on MOSI and has no ninth echo frame.

For each mode, RX fills before four more TX writes alternate AW first and W first. With both FIFOs full, the test checks STATUS, a masked write, a rejected overflow and selective interrupt clearing. It holds off reads for 90 more clocks, verifies no new transfer, then frees one slot. Four reads coincide with completions. Each must return the oldest byte while the incoming byte takes its place. The test checks remaining occupancy, drains in order, then verifies empty read errors and interrupt masking.

Run `bash scripts/subsystem.sh` with the pinned checkout above. Each receiver must produce four `ECHO_PASS` rows with eight frames and four simultaneous completions per row. Replay the isolated reservation fault with `python3 scripts/fault_lab.py --spi`. This synchronous model exercises protocol behavior with the pinned divider. It does not model board delays or metastability.

## Formal and physical scope

Run `sby -f formal/axi.sby` from the repository root. The harness targets the standalone eight-register map. It assumes reset on the first edge. AW, W and AR sources keep VALID and payload stable while blocked, except across reset. Reset may recur and cancels all outstanding obligations. Hardware events and byte strobes are unconstrained.

| Task | Z3 mode | Scope |
| --- | --- | --- |
| `prove` | k-induction, depth 5 | Safety with unlimited response stalls and no deadline for the second write half |
| `cover` | Reachability, depth 12 | Split writes in both orders, reset aborts, overlapping stalls, decode, byte lanes and sticky events |
| `progress` | k-induction, depth 10 | Retirement deadlines with bounded master delays |
| `deadlines` | Reachability, depth 12 | Handshakes at the last allowed cycle for both responses |

The checker tracks one outstanding read and each accepted write half until response acceptance. It compares that state against READY, buffered halves and response VALID. Stalled payloads must hold. Read snapshots cover all eight mapped words before any simultaneous write. Expected sticky bytes use buffered address, data and strobes independently of the DUT clear signals. Hardware sets take priority.

Only the last two tasks constrain master timing. After accepting a single write half, the master must offer its partner within three subsequent clocks. Each response may be stalled for two clocks before READY is required. Counting the first acceptance as cycle zero, a read must retire by cycle 3. A write can take until cycle 3 for the partner, cycle 4 for commit and cycle 5 for the first B opportunity. Two stalls move retirement to cycle 7. These bounds apply without an intervening reset. The safety tasks retain unlimited stalls.


The [December 19 proof run](https://github.com/sinjinigupta01/AXI4-Lite-UVM-Verification/actions/runs/50525062734/job/155898733375) passed both induction tasks with no counterexample. All 12 safety witnesses were reached in steps 3–4. The read and write deadlines were reached at solver steps 5 and 9, including initialization. The workflow archives VCD witnesses under `formal-traces`.

[Route workflow](../.github/workflows/route.yml) uses a pinned ORFS image and Nangate45 typical cells. The 5 ns core clock has 0.1 ns uncertainty and 0.5 ns input/output delays. Integrated results use the same synchronous I/O budget for comparison. External SPI device timing, board delays, multi-corner signoff and measured power remain outside this test. Download each timing artifact and inspect `6_finish.rpt`, the final DEF/GDS and the router log.

To reproduce the standalone build, run the route workflow on the branch and select the `route (standalone)` job. The pinned container runs ORFS `finish` using [config.mk](../physical/config.mk), then reloads the routed database, propagated clock and extracted parasitics in [slack_lab.tcl](../physical/slack_lab.tcl). The `timing-standalone` artifact contains `timing.json` with the worst endpoint and slack for each check. The negative controls increase setup and hold uncertainty separately. Only the clean and restored rows represent the intended constraint budget. Reported path counts reflect one worst path per endpoint.

## Additional transaction-level UVM regression

Run `scripts/run-verification.sh random` for three deterministic Verilator seeds.
The factory overrides the original sequence with a derived constrained-random
sequence. It retains directed coverage anchors and adds 128 randomized write/read
pairs per seed through the existing UVM driver, monitor, scoreboard and coverage
subscriber. The constraints mix mapped, misaligned and unmapped addresses and
byte masks, with randomized write order and response stalls. The checker still
observes actual transactions, rather than sampling requested stimulus.
The scoreboard also matches immutable driver-intent snapshots against the passive
monitor, including address, write payload, byte strobes, channel order and response
stall. A fault test flips one WDATA bit after publishing intent, and the runner requires
the precise checker error rather than treating a random failure as success. Each
positive extended UVM run must hit 40 explicit functional targets. The runner saves
seeded request logs, verifies an exact replay and checks that different seeds produce
distinct randomized traffic. The original agent remains serialized; the separate
stress runner covers concurrent pins and reset-aborted transactions.
