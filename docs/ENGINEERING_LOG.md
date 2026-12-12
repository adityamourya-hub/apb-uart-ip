# Engineering log — APB UART / UVM / SKY130

## Decisions

| # | Decision | Reason |
|---|---|---|
| D1 | 16× oversampling, 3-sample majority vote, re-arm after the first stop bit | robust reception — glitch rejection and ±3 % skew verified, and frames resync quickly |
| D2 | PSLVERR for unmapped, misaligned, RO writes and TXDATA-when-full | every rejected access is visible to software instead of silently ignored |
| D3 | UVM env elaborated with slang against real uvm-core, plus a separate executable suite | no UVM-capable simulator was available; this is the fallback the spec asks for, and it's stated plainly everywhere |
| D4 | SVA written in the subset Verilator 5.020 actually executes (explicit `disable iff`, no `default disable iff`) | lets the assertions run in this environment, not just compile |
| D5 | Synthesis with the platform don't-use list applied | matches what OpenLane/ORFS do; avoids `lpflow` isolation cells in a design with no power management |

## Bugs, gaps and corrections

| # | Found by | What happened | Root cause | Fix / confirmation |
|---|---|---|---|---|
| R1 | design review, before first sim | the RX majority vote would only have had 2 fresh samples | the vote fired on the same tick as the third sample's non-blocking capture | vote moved to tick 10; U4 mutant (early sampling) killed |
| R2 | review | STATUS level fields used zero-width replication | only legal for 16-deep FIFOs | explicit 5-bit casts; FIFO_AW ≤ 4 documented |
| T1 | smoke T3 | first TX byte decoded as 0x04 with a framing error, but bit timing was right | **testbench bug** — the TX monitor kept decoding a frame aborted by T1's mid-frame reset and missed T3's start bit | monitor aborts on reset (flag checked each bit); `clear_all` waits for the monitor to go idle |
| T2 | smoke T9 | STATUS mismatch on bit 5 | **expectation bug** — TX_READY = !TX_FULL is 0 when full | expectation corrected |
| T3 | **SVA under Verilator** | `a_setup_then_access` failed at 5.73 µs | **my testbench broke APB3** — T2 held SETUP for 3 cycles to test "no side effect" | rewritten protocol-legal: one SETUP cycle, register sampled before ACCESS completes |
| T4 | **SVA under Verilator** | `a_stable_access` failed with 2 wait states | the new T2 code sampled PREADY 1 time unit after the edge (counter already reset), so it held PENABLE through a second ACCESS | sample PREADY at the edge, like the BFM tasks do |
| T5 | Verilator 5.020 | `default disable iff` unsupported; `disable <block>` from another process unsupported | tool subset | explicit `disable iff` per property; flag-based monitor abort |
| T6 | Icarus 12 | `continue`, declarations in unnamed loop blocks, `$urandom(expr)` all rejected | tool subset | restructured code; deterministic data pattern |
| V1 | **mutation testing** | U7 (W1C clears all error bits) and U8 (second stop bit ignored) **survived** | verification gaps — no test cleared one sticky bit while another was set, and stop2 was only checked via loopback while RX only checks the first stop bit | added a W1C-selectivity check and an exact frame-period measurement on the external line; 8/8 killed |
| R3 | the new frame-period check (V1) | back-to-back frames were 60 ns (one 16× tick) longer than 10 bit times | **RTL inefficiency** — after the stop bit, TX went back to IDLE and waited for the next tick | TX now chains the next frame straight off the stop bit (+0.6 % throughput); all suites and GLS re-run, PASS |
| T7 | frame-period check | measured 7,680 ns instead of 10,560 ns | the check used data 0x7E, which has a falling edge inside the frame | switched to 0x00 (one low run per frame) |
| A1 | Yosys `check -assert` | 33 "used but no driver" problems after mapping | Liberty cells unknown to Yosys, so output pins weren't recognized | `read_liberty -lib` before synthesis; `check` now reports 0 problems |
| A2 | Yosys | output ports lost their drivers | `splitnets` + `opt_clean -purge` after mapping | steps removed (not needed for netlist export) |
| A3 | netlist review | `lpflow_isobufsrc` cells in the netlist | don't-use list not applied | `trim_liberty.py` applies the ORFS `DONT_USE_CELLS` and drops `lpflow_*` |
| T8 | clean re-run before packaging | gate-level sim failed to elaborate | the waveform hook added for figures (`+VCD_TEST`) referenced `dut.u_tx`/`dut.u_rx`, which don't exist in the flattened netlist | wrapped in `` `ifndef GLS``; full regression re-run, 10/10 PASS |
| U1 | UVM elaboration check | — | wanted proof the slang check isn't vacuous | injected a call to a non-existent method: elaboration FAILED as expected; reverted: PASS |

## Where it stands

- Regression 10/10 PASS. SVA actually executing under Verilator (15
  properties, 0 failures). GLS of the SKY130 netlist PASS. 8/8 mutants killed.
- **Still open:** UVM simulation on a commercial simulator; LibreLane P&R,
  STA, DRC, LVS and GDSII.
