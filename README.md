# APB3 UART IP

A SystemVerilog UART peripheral with a 32-bit APB3 interface, separate
16-entry transmit and receive FIFOs, and programmable baud rate. It supports
5–8 data bits, optional parity, one or two stop bits, internal loopback and
interrupts for receive data, transmit completion and errors.

![APB3 UART architecture](docs/figures/p3_architecture.png)

The [APB interface](apb/apb_uart.sv) updates registers and FIFOs only when
a transfer completes. The [UART core](rtl/uart_core.sv) uses 16× oversampling
and a three-sample majority vote on receive. At 50 MHz, the default divisor
of 27 gives approximately 115,741 baud, 0.47% above 115,200.

## Quick start

Run the [self-checking testbench](simulation/tb_apb_uart_smoke.sv) with
Icarus Verilog from the repository root.

```sh
set -e
for ws in 0 2; do
  iverilog -g2012 -DWAIT_STATES="$ws" -o "/tmp/uart_ws$ws.vvp" \
    simulation/tb_apb_uart_smoke.sv rtl/uart_core.sv apb/apb_uart.sv
  vvp -n "/tmp/uart_ws$ws.vvp"
done
```

## Verification

| Test | Result |
|---|---|
| APB with zero wait states | [176 checks passed](results/logs/current_ws0.log) |
| APB with two wait states | [179 checks passed](results/logs/current_ws2.log) |
| RTL fault injection | [8 of 8 faults detected](results/mutation_report.txt) |

The [archived regression](results/regression_summary.txt) covers Verilator
assertions, UVM elaboration, SKY130 synthesis and zero-delay gate-level
simulation. It predates four additional transmit interrupt checks.
UVM simulation, physical implementation and timing signoff remain open.

[Regression script](scripts/run_regression.sh) · [ASIC flow](docs/ASIC_FLOW.md) · [Engineering log](docs/ENGINEERING_LOG.md)

## Register map

All registers are 32 bits and word-aligned. W1C means write one to clear.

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

`STATUS.TX_EMPTY` indicates that the FIFO is empty. The last byte may still
be shifting out. `INT_STATUS[1]` asserts when the FIFO is empty and the
transmitter is idle.

## C examples

[apb.c](firmware/apb.c) uses memory-mapped registers for polling or
interrupt-driven transmission. The platform supplies the base address and
interrupt routing. [msp430.c](firmware/msp430.c) targets the MSP430G2553’s
built-in USCI_A0 peripheral. Both use the same [software queue](firmware/uart_tx.h).

Run the queue tests with a C11 compiler.

```sh
cc -std=c11 -Wall -Wextra -Werror firmware/test.c firmware/apb.c -o /tmp/uart-test
/tmp/uart-test
```

The host tests model transmitter availability. Hardware operation on the
MSP430 and integrated C/RTL execution remain unverified.

## References

- Artful Bytes, [Write a UART driver (Polling and Interrupt)](https://www.youtube.com/watch?v=wC9a0IkPA1A)
- [Nsumo UART driver and ring buffer](https://github.com/artfulbytes/nsumo_video/tree/b84763ea484d488d6e8f5b4ebe151912b9837e3f/src)

[MIT license](LICENSE)
