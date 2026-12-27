# Error log

Every real error found in this project: what the code is for, what went wrong, what it broke, why it happened and how it was fixed. The faults in the [debug lab](axi-debug-lab.md) and in `scripts/fault_lab.py` are planted on purpose and are not listed here.

These entries come from the bug audit of December 2026. It plants every simple RTL bug, one at a time, and lists the ones that no test notices (see [dv-regression-framework](https://github.com/sinjinigupta01/dv-regression-framework)). It found no bug in the RTL. All errors were in the tests or in how they were run.

| Design | Bugs planted | Caught before | Caught now | The rest |
|---|---:|---:|---:|---|
| `axi_lite_regs` | 134 | 123 | 125 | 9 without visible effect |
| `axi_lite_peripheral` | 199 | 180 | 188 | 11 without visible effect |
| `axi_spi` wrapper logic | 102 | 98 | 102 | none |

"Without visible effect" means that a solver found no input that changes an output within 12 clocks, and that the reason is written down in the audit's list.

## 1. The stress bench never made a request wait

- **Purpose of the code:** `tb/stress_top.sv` drives overlapping reads and writes and checks every clock against a model.
- **Error:** it raised a request only when the channel was free. A new request during a pending response even stopped the run as "unexpected backpressure".
- **What broke:** nothing in the design. Planted bugs that accept a request without checking READY passed.
- **What did not break:** the formal proof covers held requests, so the property itself was already proven. The UVM test of the four-register design offered two such requests.
- **Why it happened:** the stimulus was built from pairs of one write and one read, each finished before the next began. That keeps the bookkeeping simple and leaves the busiest case out.
- **Fix:** a second phase of 6,000 clocks raises requests at any time and holds them until accepted, with resets in between. In seed 1, 3,950 write addresses, 3,947 write data and 3,317 read requests had to wait. READY is now predicted on every clock. The run fails if too few requests were blocked.

## 2. Reset was never tested during an error response

- **Purpose of the code:** reset must clear BRESP and RRESP. Both benches abort transfers with a reset.
- **Error:** all aborted transfers used valid addresses, so the response code was already 0 when reset came.
- **What broke:** nothing in the design. A planted bug that leaves BRESP or RRESP out of the reset passed.
- **What did not break:** the six reset windows in the UVM test. They checked that VALID drops, and it did.
- **Why it happened:** the windows were planned by handshake state. The data that travels with a state was not part of the plan.
- **Fix:** two of the six UVM windows now abort an SLVERR response, and the stress bench requires at least three such resets per run. It also checks that the response registers read 0 after reset.

## 3. The FIFOs were never reset while they held data

- **Purpose of the code:** `rtl/axi_spi.sv` puts a four-byte FIFO in front of and behind the SPI master.
- **Error:** `tb/spi_loop.sv` reset the design only when both FIFOs were empty.
- **What broke:** nothing in the design. A planted bug that leaves the FIFO counters or the RX pointers out of the reset passed all 1,024 words.
- **What did not break:** the data checks. After an ordinary run, the pointers were back at 0 by themselves.
- **Why it happened:** each block of the test drains the FIFO completely, which hides leftovers.
- **Fix:** `check_occupied_reset` resets with two bytes in each FIFO and all four pointers away from 0, then checks that new bytes come back and not old ones.

## 4. A waiting read could have taken two bytes

- **Purpose of the code:** each accepted read of `RX_DATA` takes one byte out of the FIFO.
- **Error:** the bench never held a read request while the previous response was stalled.
- **What broke:** nothing in the design. A planted bug that ignores ARREADY, and so takes a byte on every waiting clock, passed.
- **Why it happened:** the read task always waited for the response before the next request.
- **Fix:** `check_held_read` holds a second read for five clocks and checks that exactly one byte leaves per accepted read.

## 5. Three CI jobs did not run on main

- **Purpose of the code:** `stress.yml` runs the concurrent stress test, the formal proof and the SPI integration.
- **Error:** it started only for pull requests.
- **What broke:** nothing, but a direct push to main skipped the strongest checks, while the badge stayed green.
- **Why it happened:** the jobs were set up to review a pull request. Later commits went to main directly.
- **Fix:** the workflow also runs on every push to main.

## 6. The regression repository tested with an old copy

- **Purpose of the code:** dv-regression-framework runs a copy of this bench.
- **Error:** the copy was older than the concurrent UVM test. The older tests alone catch 98 of the 134 planted bugs.
- **What broke:** nothing, but the regression was weaker than it looked.
- **Why it happened:** the copy was made once by hand, and nothing reminded anyone to update it.
- **Fix:** the copy was updated, and the audit now runs there in CI. If the bench gets weaker, a missed bug turns the run red.
