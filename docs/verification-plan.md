# AXI4-Lite verification plan

The four-register core (`rtl/axi_lite_regs.sv`) has independent AW, W, B, AR
and R channels. It accepts at most one outstanding write and one outstanding read.
The extended peripheral, RAL tests, SPI integration, formal harness and original
pin-level stress bench have separate evidence and coverage denominators.

## Requirement traceability

| ID | Requirement | Stimulus / test | Independent check | Required evidence |
| --- | --- | --- | --- | --- |
| AXI-01 | All four mapped registers reset to zero | Smoke; duplex reset recovery | Reference model; post-reset reads | Four registers read after each reset |
| AXI-02 | Address and data can arrive in any order | Directed, constrained-random and duplex | Monitor handshakes; order checker | Three observed write orders |
| AXI-03 | Byte lanes update selectively | Directed and random | Byte-masked reference model | All 16 WSTRB values |
| AXI-04 | Misaligned and unmapped accesses return SLVERR | Directed, random, duplex; high address values | Response checker; read data and write side effects | Read/write invalid classes |
| AXI-05 | Stalled responses and requests stay stable | Directed, random, duplex blocked requests | Five interface SVA checks; cycle scoreboard | Response/stall crosses; AW/W/AR blocked |
| AXI-06 | Read and write can be outstanding together | Duplex overlapping response holds | Cycle monitor; one read plus one write pending | Dual pending and triple handshake targets |
| AXI-07 | Second same-direction requests wait | Duplex two-request batches | Per-edge capacity and handshake checks | AW, W and AR offered while blocked |
| AXI-08 | Same-edge read/commit returns old data | Duplex directed collision for each write order | Read snapshot before model commit | Three changed-data same-address collision targets |
| AXI-09 | Independent-address collision reads correct register | Duplex different-address collision | Reference model indexed by observed read address | Different-address collision target |
| AXI-10 | Reset aborts partial writes | Duplex reset windows 0–2 | Abort accounting; scoreboard reset; recovery | AW-only, W-only and paired-before-commit windows |
| AXI-11 | Reset cancels pending responses | Duplex reset windows 3–5 | Reset-ready/response checks; recovery reads | R only, B only and B+R windows |
| AXI-12 | No lost, duplicated or unsolicited responses | All positive UVM tests | Intent queues; transaction counts and cycle checks | Empty queues, exact completed/aborted counts |
| AXI-13 | Checker detects request corruption | Deliberate physical WDATA bit flip | Intent comparison | Exactly one AXI_INTENT error, no other errors/fatals |
| AXI-14 | Tests are reproducible | Seeded random and duplex suites | Request trace comparison | Exact seed replay; distinct streams across seeds |
| AXI-15 | RTL coverage is measured and gated | Merged positive UVM database set | DUT-only point union; threshold report | Line 100%, branch 100%, expression 100%, toggle ≥99.4%; only documented constant response bits may miss |
| RAL-01 | Extended register access/prediction | RAL test | Register mirror and actual bus values | RAL_PASS; zero unexpected errors |
| RAL-02 | Counter increment and rollover | RAL counter test | Counter comparisons and bit directions | 64/64 bit-direction targets |
| EXT-01 | Extended peripheral progress and safety | Formal and concurrent stress | Separate model, assertions and proofs | See [formal/stress scope](subsystem.md) |

## Duplex architecture

Two active UVM agents own disjoint pins. Their sequencers run concurrently and
their drivers issue independent single-beat requests. The second request can
be presented while the first response is stalled, but no second write or read
is allowed to be **accepted** until the corresponding capacity is released.
The passive monitor publishes a snapshot of all five channels at each rising
edge. The scoreboard uses separate intent queues and actual pin handshakes,
checks ready/valid capacity and response timing, and models the read snapshot
before updating the register file on write commit.

Each of seeds 1, 17 and 101 is required to complete 121 reads and 97 writes
and account for two read and five write aborts. Six reset windows and nine
other observed concurrency/handshake targets must be hit on every seed
(15/15). A further run repeats the first seed and compares the full request
trace and summary. These counts are independent of the serialized 40-target
UVM suite and the extended peripheral stress suite. The reset sequences verify
all four registers after each abort and then complete new write/read traffic.

## Measured regression

[CI run 52048499931](https://github.com/sinjinigupta01/AXI4-Lite-UVM-Verification/actions/runs/52048499931)
completed all three seeds and the replay with zero unexpected UVM errors or fatals.

| Metric | Result |
| --- | ---: |
| Completed duplex transactions (three seeds) | 654 |
| Reset-aborted requests (three seeds) | 21 |
| Simultaneous response-pending cycles | 261 |
| Changed-data same-address collisions | 11 |
| Functional duplex targets (each seed) | 15/15 |
| Line | 3/3 (100%) |
| Branch | 24/24 (100%) |
| Expression | 40/40 (100%) |
| Toggle | 688/692 (99.42%) |

The exact replay is excluded from the three-seed totals.

## Code coverage closure

Run `scripts/run-verification.sh` to generate and gate
`build/logs/rtl_coverage.json`. Run `scripts/run-verification.sh duplex 17`
to isolate a particular concurrent seed. The report uses only positive runs
from the current invocation and excludes replay, injected-fault, RAL and
testbench instrumentation. Verilator expression coverage is a tool-defined
Boolean term coverage metric, not MC/DC. A point is covered when its
counter is nonzero in at least one included run. The point identities must
match for every database. The JSON and log list each uncovered point rather
than silently removing it. No coverage exclusions are applied. The only permitted missed toggle points are
both directions of `BRESP[0]` and `RRESP[0]`. The RTL returns only OKAY (00)
and SLVERR (10), so these bits are constant zero; their four directions remain
in the raw denominator. Any other uncovered toggle point fails the gate. The report does not establish exhaustive protocol compliance.

See the `uvm-verification` Actions artifact for raw databases, seed traces,
summary logs and the JSON report. The Python parser's unit tests cover
union/filtering, missing instrumentation, duplicate inputs, incomplete coverage
inconsistent point sets, and unexpected toggle holes.
