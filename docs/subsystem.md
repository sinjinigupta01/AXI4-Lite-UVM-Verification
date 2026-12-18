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

Run `python3 scripts/fault_lab.py` and `python3 scripts/fault_lab.py --spi`. Each runner compiles a clean control, changes one expression in a temporary source, checks for an assertion failure, then rebuilds the clean source. A timeout, build failure or unexpected success fails the exercise. The last control must pass. These ten injected bugs are separate from the ten original mutations.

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

TX head → SPI master → MOSI wired to MISO → RX tail. A full RX queue blocks new launches. A separate serial monitor decodes eight bits using the requested CPOL/CPHA, then the bus checker compares every received byte with the known sequence. The loopback is a wire model, not an external slave timing model.

Each mode aborts one word on reset, verifies an empty RX read, then sends 64 batches of four distinct bytes with stalled B and R responses. Attempting a fifth write before enabling tests overflow. The four aborted words and rejected writes do not enter the 1,024-word total. The two implementations use the same payload formula and sample window. The VCD parser independently counts changes in `master.rx_shift` while `measuring` is high. These are local RTL transitions, not chip power estimates.

## Formal and physical scope

The formal harness assumes initial reset and stable master payloads while stalled. It checks bounded response production and preservation until acceptance or reset. It does not assume eventual READY or claim completion against a master that stalls forever. The four cover traces exercise simultaneous stalls, a same-address collision, a concurrent clear/set and reset with only W buffered.

[Route workflow](../.github/workflows/route.yml) uses a pinned ORFS image and Nangate45 typical cells. The 5 ns core clock has 0.1 ns uncertainty and 0.5 ns input/output delays. Integrated results use the same synchronous I/O budget for comparison. External SPI device timing, board delays, multi-corner signoff and measured power remain outside this test. Download each timing artifact and inspect `6_finish.rpt`, the final DEF/GDS and the router log.
