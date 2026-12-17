# AXI4-Lite debugging lab

Can the checker distinguish an error response from a write that silently corrupts a register? Try the range test first. Write a known word to REG1 at 0x04, then write all ones to 0x14. Both addresses have the same register index bits. An incorrect write enable can leave BRESP reporting SLVERR while REG1 changes. Read 0x04 again to catch the damage.

## Reproduce

From the repository root on Linux or WSL with Python 3, Verilator 5.054, GNU Make and a C++20 compiler on PATH, run

```sh
python3 scripts/check_mutations.py
```

The [runner](../scripts/check_mutations.py) builds a temporary DUT with selectable faults, runs it with all faults disabled, then starts a fresh process per fault. Each run must fail on its designated check. The runner separately compiles and tests the untouched source. Temporary builds are removed on exit. If the RTL changes, review the exact replacement sites before reusing the results.

The [directed bench](../tb/axi_corner_tb.sv) drives inputs at falling edges and inspects settled outputs after rising edges. It relies on this peripheral's one-entry buffers and registered response timing. The UVM driver serializes operations, so the directed bench also exercises overlapping reads and writes and a mid-write reset.

## Faults, symptoms and fixes

These are deliberate mutations. The clean design already implements the fixes.

| First failing check | Injected mistake | What to look for and how to fix it |
|---|---|---|
| W_FIRST | Commit with W alone | BVALID rises before AW arrives. Require both captured halves. |
| BUFFERED_DATA | Use live WDATA at commit | REG1 gets DEADBEEF after the accepted bus changes. Use the buffered 11223344. |
| BYTE_MASK | Treat any strobe as a full write | AABBCCDD overwrites all lanes. Gate each byte with its own WSTRB bit. |
| ZERO_MASK | Expand zero strobes to all ones | All bytes change. Preserve the word and return OKAY for this mapped no-op. |
| RANGE_SIDE_EFFECT | Ignore upper address bits on write enable | 0x14 corrupts 0x04 despite SLVERR. Gate storage with the full decode. |
| B_STALL | Pulse BVALID for one cycle | Keep BVALID and BRESP stable through acceptance. |
| R_STALL | Drop RVALID before RREADY | Hold RVALID, RDATA and RRESP until the handshake. |
| OLD_DATA | Forward new data on collision | Capture the pre-write word according to this register bank's read policy. |
| FLUSH_AW | Preserve a pending address over reset | AWREADY stays low after reset. Clear the pending flag as well as storage. |
| ALIGN_ERROR | Decode 0x05 as REG1 | Check address alignment as well as range. Expect SLVERR and unchanged REG1. |

## Interview drills

**Draw the W-first waveform. When can the source change WDATA?** At edge 1 WVALID and WREADY are high. The DUT captures data and strobes. The source can change WDATA after that edge. Leave AW idle for three clocks, accept AW at edge 5, then commit at edge 6. The extra edge comes from checking the previous values of the two pending flags in the sequential block. The protocol permits other latencies.

**Do the byte arithmetic aloud.** Starting from 0x11223344, write 0xAABBCCDD with WSTRB 0101. Bit 0 selects DD and bit 2 selects BB. The result is 0x11BB33DD. A full-word test would miss the incorrect reduction-OR write enable.

**Why use both assertions and a scoreboard?** The interface assertion checks that a stalled response stays valid and stable on the next edge. A wrong but stable value passes that check. An independent register model catches wrong data. A watchdog bounds waits when no response arrives at all.

**What does simultaneous read and write mean here?** Accept AW and W at edge N. Accept AR for the same register at N+1 when the write commits. Nonblocking assignments sample the old value, so the first response is 0x11BB33DD. Hold RREADY low as B retires. The held data must remain unchanged. A later read returns 0x55667788. This ordering is a design choice.

**How would you extend UVM?** Drive reads and writes independently. Let the monitor pair observed AW and W handshakes across cycles. Track write commit separately from B retirement, snapshot the predicted read at AR acceptance and discard pending state on reset. Cross same-address collision with response stalls. Avoid predicting the outcome from sequence intent alone.

**What did the experiment prove?** The directed bench detected 10 of 10 selected faults on Verilator 5.054. Both controls passed. This is a mutation score for this fault set only. It does not measure UVM detection, RTL coverage or full protocol compliance. Further cases include reset after W alone, reset during a stalled response and randomized long gaps.
