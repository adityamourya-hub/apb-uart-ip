# apb-uart-ip

UART peripheral with an APB3 slave interface, in synthesizable SystemVerilog. It has separate 16-entry transmit and receive FIFOs, a programmable 16x oversampling divider, 5 to 8 data bits, optional parity, one or two stop bits, internal loopback and a level interrupt.

Status: verified in RTL simulation, and in zero-delay gate-level simulation of a SKY130 netlist. The UVM environment compiles and elaborates but has not been simulated. Place and route, static timing analysis and FPGA operation have not been done.

![Architecture](docs/figures/p3_architecture.png)

## Design

`apb/apb_uart.sv` holds the registers and bus logic. `rtl/uart_core.sv` holds the baud generator, transmitter, receiver and FIFO.

- Register writes, FIFO pushes, FIFO pops and write-one-to-clear take effect once, in the cycle where PSEL, PENABLE and PREADY are all high. Setup and wait cycles have no side effects.
- The transmitter chains the next frame directly from the last stop bit, so back-to-back frames have no idle gap. Format fields are latched at the start of each frame.
- The receiver synchronizes RXD through two flip-flops, votes over samples 7, 8 and 9 of each bit, and rejects a start bit that does not survive the vote. After a good stop bit it re-arms early. After a framing error it waits for the line to return to idle.
- Sticky error bits give a new error priority over a simultaneous clear.

One clock domain, PCLK, with an asynchronous active-low reset.

| Parameter | Default | Notes |
|---|---|---|
| `CLK_HZ`, `BAUD` | 50 MHz, 115200 | Set only the reset value of BAUD_DIV |
| `FIFO_AW` | 4 | Depth is 2^FIFO_AW. Values above 4 overflow the 5-bit level fields |
| `WAIT_STATES` | 0 | Extra access cycles, 0 to 15 |
| `AW` | 12 | APB address width |

## Registers

32-bit, word-aligned. The baud rate is `PCLK / (16 * BAUD_DIV)`. With the defaults the divisor is 27, which gives 115,741 baud, 0.47% high. A divisor of 0 is treated as 1.

| Offset | Name | Access | Fields |
|---|---|---|---|
| 0x00 | CTRL | RW | [0] TX_EN, [1] RX_EN, [3:2] data bits minus 5, [4] PARITY_EN, [5] PARITY_ODD, [6] STOP2, [7] LOOPBACK, [8] TX_FIFO_CLR, [9] RX_FIFO_CLR (write 1, read 0). Reset 0x0C |
| 0x04 | STATUS | RO | [0] TX_FULL, [1] TX_EMPTY, [2] RX_FULL, [3] RX_EMPTY, [4] TX_BUSY, [5] TX_READY, [6] RX_VALID, [20:16] TX_LEVEL, [28:24] RX_LEVEL |
| | | W1C | [8] FRAME_ERR, [9] PARITY_ERR, [10] RX_OVERRUN, [11] TX_OVERFLOW |
| 0x08 | BAUD_DIV | RW | [15:0] |
| 0x0C | TXDATA | WO | [7:0]. A write when full is dropped, sets TX_OVERFLOW and returns PSLVERR |
| 0x10 | RXDATA | RO | [7:0] data, [8] frame error, [9] parity error, [31] valid. Reading pops. Reads 0 when empty |
| 0x14 | INT_EN | RW | [0] RX_VALID, [1] TX_IDLE, [2] ERROR |
| 0x18 | INT_STATUS | RO | Same bits. `irq` is the OR of enabled sources |
| 0x1C | ID | RO | 0x55A70100 |

Unmapped or misaligned accesses, and writes to RXDATA, INT_STATUS or ID, return PSLVERR. TX_EMPTY describes the FIFO only. Use TX_IDLE to detect that the last frame has left the shifter.

## Build and test

The simulation needs only Icarus Verilog 12:

    for ws in 0 2; do
      iverilog -g2012 -DWAIT_STATES=$ws -o /tmp/uart_ws$ws.vvp \
        simulation/tb_apb_uart_smoke.sv rtl/uart_core.sv apb/apb_uart.sv
      vvp -n /tmp/uart_ws$ws.vvp
    done

The full regression also needs Verilator 5, Yosys and pyslang, and fetches the Accellera UVM library and SKY130 cell files:

    pip install -r requirements.txt
    scripts/fetch_deps.sh
    scripts/run_regression.sh --mutation

It rewrites the files under `results/`. Tested with Verilator 5.020 and Yosys 0.33.

| Check | Result |
|---|---|
| Directed suite, 11 tests, Icarus, 0 and 2 wait states | Pass |
| Same suite with 15 bound SVA properties, Verilator | Pass |
| UVM environment, compile and elaborate only | Pass |
| SKY130 HD synthesis, Yosys and ABC, 20 ns target | 1,465 cells, 18,453 um^2, 428 flip-flops |
| Directed suite on the mapped netlist, zero delay | Pass |
| Injected RTL defects | 8 of 8 detected |

ABC estimates a worst combinational path of 3.26 ns at the typical corner without wire load. That is not a timing result. See [ASIC flow](docs/ASIC_FLOW.md) for what was and was not run, and the [engineering log](docs/ENGINEERING_LOG.md) for defects found during verification.

## Driver examples

`firmware/apb.c` drives this peripheral by polling or interrupt. `firmware/msp430.c` drives the MSP430G2553's own USCI_A0, not this IP. Both use the software queue in `firmware/uart_tx.h`.

    cc -std=c11 -Wall -Wextra -Werror firmware/test.c firmware/apb.c -o /tmp/uart-test && /tmp/uart-test

The host test replaces the registers with a model. The C code has not been run against the RTL or on an MSP430. The driver structure follows Artful Bytes' [UART video](https://www.youtube.com/watch?v=wC9a0IkPA1A) and [nsumo_video](https://github.com/artfulbytes/nsumo_video/tree/b84763ea484d488d6e8f5b4ebe151912b9837e3f/src).

## Limitations

- No hardware flow control, DMA handshake, fractional divider or receive timeout interrupt.
- No FIFO threshold interrupt. RX_VALID asserts on the first entry.
- Only the first stop bit is checked on receive.
- BAUD_DIV is not latched per frame. Changing it during a frame corrupts that frame.

## License

MIT. See [LICENSE](LICENSE). Fetched dependencies keep their own licenses.
