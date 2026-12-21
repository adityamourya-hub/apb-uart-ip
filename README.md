# UART transmission in C and SystemVerilog

How does a character get from a C string to the TX pin? Start with the
[MSP430G2553 demo](firmware/msp430.c), then follow the same bytes through
the [APB3 peripheral](apb/apb_uart.sv) in simulation.

The firmware follows Artful Bytes’ [episode 18](https://www.youtube.com/watch?v=wC9a0IkPA1A)
and [Nsumo UART revision](https://github.com/artfulbytes/nsumo_video/tree/b84763ea484d488d6e8f5b4ebe151912b9837e3f/src).
This is a standalone implementation of the TX lesson. The SystemVerilog
peripheral is a separate target. The MSP430 uses its built-in USCI_A0.

## Follow the episode

[Walk through the driver and interview questions](docs/uart-walkthrough.md) · [Run the queue trace](firmware/trace.c)

![UART frame for ASCII A at 115200 baud, ideal timing](docs/figures/uart-a.svg)

| Video | Try it here | What to look for |
|---|---|---|
| [08:47 · Configure UART](https://www.youtube.com/watch?v=wC9a0IkPA1A&t=527s) | [MSP430 setup](firmware/msp430.c) | 16 MHz SMCLK, low-frequency mode, divider 138 and UCBRS 7 for 115200 baud. |
| [26:09 · Polling](https://www.youtube.com/watch?v=wC9a0IkPA1A&t=1569s) | Build with `BUFFERED=0` | Each byte waits for UCA0TXIFG before writing UCA0TXBUF. |
| [28:03 · Terminal](https://www.youtube.com/watch?v=wC9a0IkPA1A&t=1683s) | Open the serial port before reset | Look for `Hello from MSP430` followed by CRLF. |
| [35:31 · Interrupts](https://www.youtube.com/watch?v=wC9a0IkPA1A&t=2131s) | Build with `BUFFERED=1` | The caller can return before the last byte goes out. |
| [46:13 · Queue and restart](https://www.youtube.com/watch?v=wC9a0IkPA1A&t=2773s) | [Queue and service routine](firmware/uart_tx.h) | Mask TX interrupts while adding a byte, prime the transmitter and re-enable service if bytes remain. |

The 16-byte software ring holds 15 bytes. One slot distinguishes full from
empty. This version removes a byte as soon as hardware accepts it. The
episode’s driver keeps it until the next TX interrupt. A full queue makes
`uart_try_queue` return zero. The printing wrapper retries, so call it from
one foreground writer with interrupts available. Choose one mode per run.

### Run the host test

![Captured C host output showing the TX queue drain](docs/demo/tx-queue.png)

Reproduce this one-slot host trace with `cc firmware/trace.c -o /tmp/trace && /tmp/trace`.

```sh
cc -std=c11 -Wall -Wextra -Werror firmware/test.c firmware/apb.c -o /tmp/uart-test
/tmp/uart-test
```

The test uses simulated transmit capacity to check CRLF, full-queue retries,
wraparound, byte order, interrupt masking and restart. It does not exercise
the physical pins or execute the C driver against the RTL.

### Run on an MSP430G2553

With MSP430 GCC and the device support files installed, build either image
and flash the ELF with your board debugger. The example assumes intact
factory calibration constants and a board configured for 16 MHz operation.

```sh
msp430-elf-gcc -mmcu=msp430g2553 -Os -DBUFFERED=0 firmware/msp430.c -o polling.elf
msp430-elf-gcc -mmcu=msp430g2553 -Os -DBUFFERED=1 firmware/msp430.c -o buffered.elf
picocom -b 115200 /dev/ttyUSB0
```

Use the actual serial device and 8N1. Route P1.2 (TX) to a compatible
3.3 V USB-UART adapter’s RX with a shared ground. Only TX is used.
The two modes were compiled to MSP430 objects with Clang 19. Linking with
the GCC commands above and the physical terminal demo remain unverified.

### Use the APB target

[apb.c](firmware/apb.c) assumes a reset peripheral at 50 MHz. For buffered
operation, connect the level interrupt to `apb_uart_isr` before calling
`apb_uart_demo(base, 1)`. Use `0` for polling. The platform supplies the
mapped base address and interrupt routing.

The APB hardware FIFO holds 16 bytes in addition to the software ring.
Polling checks STATUS bit 5 for space. INT_STATUS bit 1 requires both an
empty FIFO and an idle shifter, so the ISR can refill in bursts with a gap
between bursts. T10 checks this distinction while a byte is on the wire.

## APB3 UART hardware

This peripheral connects a 32-bit APB3 bus to a serial port. It has
separate 16-entry transmit and receive FIFOs, programmable baud rate,
5–8 data bits, optional parity, one or two stop bits and interrupts for
data, transmit completion and errors.

[Register map](#register-map-32-bit-word-aligned) · [RTL](apb/apb_uart.sv) · [Regression](results/regression_summary.txt) · [Fault report](results/mutation_report.txt) · [Run locally](#running-it)

The current Icarus 12 smoke suite passed [176 checks at zero APB wait states](results/logs/current_ws0.log)
and [179 at two wait states](results/logs/current_ws2.log). All eight injected faults produced explicit
test failures. The [full regression summary](results/regression_summary.txt)
and screenshots below predate the four extra TX interrupt checks.

## Catching a silent receive overrun

![Test T9 fills all 16 receive slots. Byte 116 is dropped. Mutation U5 suppresses the overrun flag while leaving the level and full flag correct.](docs/rx-overrun.svg)

[Test T9](simulation/tb_apb_uart_smoke.sv) sends bytes 100 through 116
without reading the FIFO. It checks `STATUS` at offset `0x04`, drains
bytes 100–115 in order, then checks that the next read has `VALID = 0`.

A correct byte sequence alone would miss [fault U5](results/mutation_report.txt).
The altered RTL drops byte 116 but leaves `RX_OVERRUN` clear. Applying
the test's mask `0x1F00_0404` to the observed `0x1000_0866` gives
`0x1000_0004`. The expected value is `0x1000_0404`. The difference is
exactly bit 10, the sticky overrun flag.

## Earlier simulation captures

These images show the earlier testbench. Run `bash scripts/demo/make_demo.sh`
to regenerate them with the current checks.

**Icarus with two APB wait states** completed 11 tests and 175 explicit checks with zero errors.

![Smoke suite](docs/demo/smoke_suite.png)

**Full regression: lint, Icarus + Verilator (15 bound SVA properties), UVM elaboration, SKY130 synthesis, gate-level sim**

![Regression run](docs/demo/regression_run.png)

The regression prints what it did *not* run (UVM simulation, OpenLane P&R, STA signoff),
matching the table below.

## Archived full regression results

| Item | Status | Evidence |
|---|---|---|
| Verilator `-Wall` lint | PASS | [`results/logs/lint.log`](results/logs/lint.log) |
| Smoke suite, 11 test intents (Icarus), APB wait states 0 and 2 | PASS with 172 and 175 explicit checks respectively, plus PSLVERR on every access | [0 waits](results/logs/smoke_iverilog_ws0.log) · [2 waits](results/logs/smoke_iverilog_ws2.log) |
| Same suite with 15 SVA properties bound and executing (Verilator `--assert`), ws 0 and 2 | PASS, 0 assertion failures | [0 waits](results/logs/smoke_verilator_sva_ws0.log) · [2 waits](results/logs/smoke_verilator_sva_ws2.log) |
| UVM compile + elaboration against Accellera `uvm-core` (IEEE 1800.2), slang | 0 errors, ws 0 and 2 | [0 waits](results/logs/uvm_elab_ws0.log) · [2 waits](results/logs/uvm_elab_ws2.log) |
| UVM simulation (11 tests) | **not run** — no UVM-capable simulator on this machine (no Questa/Xcelium/VCS/xsim) | [UVM top](uvm/tb/tb_top.sv) |
| SKY130 HD logic synthesis (Yosys + ABC, don't-use cells stripped, `check` clean) | ran | `results/asic/` |
| Gate-level sim of the SKY130 netlist (smoke suite, zero delay) | PASS | [`results/logs/smoke_gls_sky130.log`](results/logs/smoke_gls_sky130.log) |
| Fault injection — 8 deliberate RTL bugs | 8/8 caught | [`results/mutation_report.txt`](results/mutation_report.txt) |
| Floorplan → place → CTS → route → STA → DRC/LVS → GDSII | **not run** — OpenLane/LibreLane, OpenROAD and OpenSTA weren't available (Docker registry blocked) | [`openlane/config.json`](openlane/config.json), [`scripts/run_openlane.sh`](scripts/run_openlane.sh) |

All reported area and timing estimates are pre-layout. See the
[ASIC flow](docs/ASIC_FLOW.md) for the remaining physical design work.

## Architecture

![The APB register bank connects transmit and receive FIFOs to the serial datapaths and interrupt logic.](docs/figures/p3_architecture.png)

- **Baud generator:** 16× oversampling tick, `baud = PCLK / (16·BAUD_DIV)`.
  `BAUD_DIV` resets to `round(CLK_HZ / (16·BAUD))` = 27 at 50 MHz / 115200,
  which gives 115,741 baud (+0.47 %).
- **TX:** each bit is 16 ticks, LSB first, optional parity and 1 or 2 stop
  bits. Frames chain back-to-back with no idle gap while the FIFO has data.
- **RX:** 2-flop synchronizer (resets idle-high), start detection on a tick
  with false-start rejection at mid-bit, 3-sample majority vote at ticks
  7/8/9 of every bit, parity and first-stop checks, and after a bad stop bit
  the receiver waits for the line to go idle before re-arming.
- **APB3:** side effects (FIFO push/pop, W1C) happen exactly once, in the
  completing cycle (`PSEL & PENABLE & PREADY`). `WAIT_STATES` stretches the
  access phase.



### Register map (32-bit, word aligned)

| Offset | Name | Access | Fields |
|---|---|---|---|
| 0x00 | CTRL | RW | [0] TX_EN [1] RX_EN [3:2] DATA_BITS (0:5…3:8) [4] PARITY_EN [5] PARITY_ODD [6] STOP2 [7] LOOPBACK [8] TX_FIFO_CLR (W1) [9] RX_FIFO_CLR (W1); reset 0x0000_000C (8-N-1, disabled) |
| 0x04 | STATUS | RO + W1C | [0] TX_FULL [1] TX_EMPTY [2] RX_FULL [3] RX_EMPTY [4] TX_BUSY [5] TX_READY [6] RX_VALID; W1C: [8] FRAME_ERR [9] PARITY_ERR [10] RX_OVERRUN [11] TX_OVERFLOW; [20:16] TX_LEVEL [28:24] RX_LEVEL |
| 0x08 | BAUD_DIV | RW | [15:0] divisor (reset 27) |
| 0x0C | TXDATA | WO | [7:0] push; full → dropped, TX_OVERFLOW, **PSLVERR** |
| 0x10 | RXDATA | RO | pop: [7:0] data [8] frame_err [9] parity_err [31] valid; empty → 0; write → **PSLVERR** |
| 0x14 | INT_EN | RW | [0] RX_VALID [1] TX_IDLE [2] ERROR |
| 0x18 | INT_STATUS | RO | pending sources; `irq` is high when any enabled source is pending |
| 0x1C | ID | RO | 0x55A7_0100 |
| other / misaligned | — | — | **PSLVERR**, PRDATA = 0 |

## Design notes

A few choices worth explaining:

| Decision | Why |
|---|---|
| 16× oversampling, 3-sample majority vote | rides through noise and ±3 % baud skew (verified) |
| Vote taken one tick after the third sample | the samples are non-blocking captures; voting on the same tick only has two fresh samples — caught in review, would have been a real bug |
| Re-arm right after a good stop bit; wait for idle after a bad one | back-to-back frames resync fast, and a break/bad frame doesn't retrigger |
| TX chains the next frame straight off the stop bit | no 1/16-bit idle gap; exactly 10 bit times per 8-N-1 frame (found by a frame-period check) |
| PSLVERR on unmapped/misaligned/RO writes and TXDATA-when-full | software sees every rejected access |
| Sticky errors, W1C, plus per-byte error flags in RXDATA | both an event history and per-byte attribution |
| Flip-flop FIFOs instead of SRAM macros | portable across FPGA and ASIC; half the ASIC area. SRAM/latch FIFOs are on the future-work list |

## Hierarchy

```
apb_uart                 APB3 slave, registers, interrupt        apb/apb_uart.sv
├── uart_baud_gen        16x tick                                rtl/uart_core.sv
├── uart_fifo (TX, 8 b)  synchronous FWFT FIFO                   rtl/uart_core.sv
├── uart_tx              transmitter                             rtl/uart_core.sv
├── uart_rx              receiver (synchronizer inside)          rtl/uart_core.sv
└── uart_fifo (RX, 10 b) {parity_err, frame_err, data}           rtl/uart_core.sv
```

Ports: `PCLK`, `PRESETn`, APB request/response, `rxd` (async, synced
internally), `txd` (idle high; held high in loopback), `irq` (level).

Parameters: `CLK_HZ` (50 MHz), `BAUD` (115200), `FIFO_AW` (4 → 16 entries,
max 4), `WAIT_STATES` (0), `AW` (12).

## Data flow

TX: an APB write to TXDATA pushes into the TX FIFO. On the next tick — or
straight off the previous frame's stop bit — `uart_tx` pops a byte and shifts
start, data (LSB first), parity and stop bits out.

RX: `rxd` goes through the synchronizer to start detection, then mid-bit
votes, parity and the stop check. The byte lands in the RX FIFO with its
error flags; if the FIFO is full the byte is dropped and RX_OVERRUN is set.
An APB read of RXDATA pops it.

![APB write](docs/figures/p3_apb_write.png)
![UART frame](docs/figures/p3_uart_frame.png)

## Clocking and reset

Single clock domain (PCLK). `rxd` is the only async input, crossed by a
2-flop `ASYNC_REG` synchronizer that resets to 1, so a reset can't fake a
start bit. `PRESETn` is asynchronous: resetting mid-frame forces `txd` idle
and clears FIFOs and sticky flags (checked in T1).

## Timing

Target is 50 MHz (20 ns). The reasoning is in `constraints/apb_uart.sdc` and
`docs/ASIC_FLOW.md`:

- 16 × 115200 only needs 1.84 MHz;
- 50 MHz is a normal APB peripheral clock;
- ABC's pre-layout worst combinational path is **3.26 ns** (TT, no wire
  load), leaving room for clock-to-Q, setup, wiring, CTS and the slow corner.

SDC: 20 % I/O budget on the APB pins; `rxd` and `PRESETn` false-pathed;
OpenLane driving cell and load. **Not done:** OpenSTA and multi-corner
signoff.

## Verification

### UVM environment (`uvm/`)

- **`apb_agent`:** sequencer, driver (SETUP → ACCESS → wait for PREADY) and
  monitor (completed transfers, wait-state count).
- **`uart_agent`:** the driver bit-bangs `rxd` with per-frame parity/stop
  error injection, ±% baud skew and a pre-frame glitch. The monitor decodes
  both lines: `txd` → `ap_tx`, `rxd` → `ap_rx`.
- **RAL:** `uart_reg_block` with field access policies (RW, RO, W1C, WO),
  `reg2apb` adapter, explicit predictor, plus the stock
  `uvm_reg_hw_reset_seq` and `uvm_reg_bit_bash_seq`.
- **Scoreboard:** TXDATA writes must show up as `txd` frames in order; frames
  driven on `rxd` must come back from RXDATA reads with the right flags; a
  16-entry RX-FIFO model predicts overruns exactly and the sticky STATUS
  flags are compared against it.
- **Coverage:** register access × direction × PSLVERR, line format
  (bits × parity × stop), baud-divisor bins, FIFO levels, error flags, frame
  data and error crosses.
- **Assertions:** APB protocol (`apb_if`, `apb_protocol_checker`), serial line
  (`uart_if`), and white-box `apb_uart_sva` (FIFO flag consistency, `txd`
  idle, the irq equation, frame start requires data, PSLVERR only on
  completion).
- **Virtual sequences:** one per test, all on `uart_vsequencer`.

![UVM](docs/figures/p3_uvm_tb.png)

### Executable suite (`simulation/tb_apb_uart_smoke.sv`)

The same 11 intents as directed self-checking tests with APB and serial BFMs
and a reset-aware TX monitor. They run on Icarus, on Verilator with the bound
SVA, and against the **synthesized SKY130 netlist** (`-DGLS`).

## Tests

| # | Test (UVM name) | What it checks |
|---|---|---|
| 1 | `uart_reset_test` | reset values of every register; `txd`/`irq` during reset; reset mid-frame |
| 2 | `uart_reg_rw_test` | R/W of every field; W1 strobes read 0; PSLVERR cases; no side effects in SETUP or during wait states; PREADY wait-state count |
| 3 | `uart_tx_test` | frame data; 9-bit low time of 0x00 within ±5 clocks |
| 4 | `uart_rx_test` | 8 frames back with valid and no error flags; empty read returns valid=0 |
| 5 | `uart_loopback_test` | 12 bytes TX→RX internally; external `txd` held idle |
| 6 | `uart_b2b_tx_test` | 16 queued bytes sent back-to-back, no gaps |
| 7 | `uart_stop_err_test` | stop=0 → frame_err flag + sticky FRAME_ERR; recovery on next frame; W1C |
| 8 | `uart_rx_sync_test` | glitch shorter than ½ bit rejected; async start phase; ±3 % baud skew |
| 9 | `uart_fifo_boundary_test` | TX full (16) + 17th write → PSLVERR + TX_OVERFLOW; RX full + 17th byte → RX_OVERRUN, order kept; FIFO clears |
| 10 | `uart_error_test` | even/odd parity errors; W1C clears only the written bits; irq for error, RX data and TX empty |
| 11 | `uart_baud_test` | divisors 1, 3, 7, 27, 54 × formats 8N1, 7E1, 6N2, 5O1; 115200-baud frame; exact frame period for 8N2 and 7E1 |

## Toolchain

| Tool | Version used | Purpose |
|---|---|---|
| Icarus Verilog | 12.0 | smoke suite, gate-level sim |
| Verilator | 5.020 | lint; smoke suite with SVA (`--binary --timing --assert`) |
| pyslang | 12.2.0 | UVM compile + elaboration |
| Accellera uvm-core | `78c0654` (pinned) | UVM library for elaboration |
| Yosys + ABC | 0.33 | SKY130 synthesis, cell models for GLS |
| SKY130 HD Liberty/LEF | OpenROAD-flow-scripts `flow/platforms/sky130hd` | synthesis library |
| Questa / Xcelium / VCS / Vivado xsim | — | **UVM sim — not available here** |
| LibreLane + OpenROAD + Magic + Netgen + KLayout | — | **P&R → GDSII — not available here** |

## Running it

```bash
# Linux
sudo apt install iverilog verilator yosys python3 && pip install pyslang matplotlib
# macOS
brew install icarus-verilog verilator yosys python && pip3 install pyslang matplotlib

scripts/fetch_deps.sh                     # uvm-core + SKY130 HD platform files -> third_party/
scripts/run_regression.sh --mutation      # everything runnable -> results/regression_summary.txt

# Standalone smoke tests with Icarus and vvp
for ws in 0 2; do
  iverilog -g2012 -DWAIT_STATES="$ws" -o "smoke_ws$ws.vvp" \
    simulation/tb_apb_uart_smoke.sv rtl/uart_core.sv apb/apb_uart.sv &&
    vvp -n "smoke_ws$ws.vvp" || exit 1
done

# UVM compile and elaboration only
python3 scripts/elaborate_uvm.py
python3 scripts/elaborate_uvm.py --define APB_WAIT_STATES=2
```

The [elaboration script](scripts/elaborate_uvm.py) lists the required
sources, include directories and top module. A UVM-capable simulator is
needed to execute the [class-based tests](uvm/tests/uart_tests.svh).

## Synthesis

```bash
scripts/yosys_sky130.sh 20     # SKY130 HD, 20 ns target -> results/asic/{apb_uart.sky130hd.v, synth_stat_sky130.txt}
```

## The ASIC flow (OpenLane / LibreLane)

```bash
# one-time setup (see docs/ASIC_FLOW.md): Nix shell or Docker; PDK via ciel
DOCKER=1 scripts/run_openlane.sh   # synthesis -> floorplan -> PDN -> placement -> CTS -> routing
                                   # -> RCX -> multi-corner STA -> DRC (Magic/KLayout) -> LVS (Netgen) -> GDSII
```

`scripts/collect_openlane_metrics.py` turns `runs/<tag>/final/metrics.json`
into a Markdown table: area, cell count, setup/hold WNS/TNS and violation
counts, wire length, DRC, LVS, antenna, power.

## Pre-layout results

| Metric | Value |
|---|---|
| Standard cells | **1,465** (sky130_fd_sc_hd) |
| Cell area | **18,452.7 µm²** |
| Sequential cells | **428** (288 FIFO storage flops, 124 `dfrtp`, 16 `dfstp`) |
| Combinational cells | **1,037** |
| ABC worst combinational path | **3.26 ns** (pre-layout estimate, TT 25 °C 1.80 V, no wire load) |
| Gate-level simulation | smoke suite PASS on the synthesized netlist |
| Setup / hold slack, signal-metal area, DRC, LVS | **not available** — the P&R flow didn't run |

![Area](docs/figures/p3_sky130_area.png)


[ASIC flow](docs/ASIC_FLOW.md) · [Engineering log](docs/ENGINEERING_LOG.md) · [MIT license](LICENSE)
