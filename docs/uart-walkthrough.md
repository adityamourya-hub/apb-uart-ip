# From a C string to the UART pin

[Episode 18](https://www.youtube.com/watch?v=wC9a0IkPA1A) follows the transmit path on an MSP430. The goal is to print diagnostic text on a computer while leaving the CPU free between bytes. Formatted printing comes later.

## 1. What appears on the wire?

![The 8N1 frame for ASCII A, with individual bit values](figures/uart-a.svg)

The line idles high. The falling edge of the start bit gives the receiver a timing reference. It samples the data bits using its own clock. For ASCII A, write 0x41 as 01000001 and read from right to left. A high stop bit ends the frame. A USB-to-UART bridge delivers the byte to a terminal.

At 115200 baud, each bit takes about 8.68 microseconds. With eight data bits, no parity and one stop bit, ten bit periods carry one byte. The ideal limit is 11,520 bytes/s. A 100-byte log occupies the wire for about 8.68 ms in either mode.

## 2. How does polling work?

[Configure the peripheral](https://www.youtube.com/watch?v=wC9a0IkPA1A&t=527s) and [check readiness](https://www.youtube.com/watch?v=wC9a0IkPA1A&t=1569s).

In [msp430.c](../firmware/msp430.c), P1.2 selects the UART transmit function. The code holds USCI_A0 in reset during configuration. With a 16 MHz SMCLK, 16,000,000 / 115,200 is about 138.89. The integer divider is 138 and the second modulation stage uses 7 to approximate the residual fraction in low-frequency mode.

The polling loop reads UCA0TXIFG until the hardware can accept another byte. Writing UCA0TXBUF hands that byte to the peripheral. A separate shift register clocks the bits out. A ready buffer can coexist with an active shift register.

## 3. What changes with interrupts?

[Watch the queue example](https://www.youtube.com/watch?v=wC9a0IkPA1A&t=1982s) and [the critical section](https://www.youtube.com/watch?v=wC9a0IkPA1A&t=2827s).

Run this from the repository root.

```sh
cc -std=c11 -Wall -Wextra -Werror firmware/trace.c -o /tmp/trace
/tmp/trace
```

![Host trace showing U sent immediately and A, R and T drained by ready events](demo/tx-queue.png)

This terminal image comes from [a host model](../firmware/trace.c) with one simulated TX slot. It calls the actual [queue service routine](../firmware/uart_tx.h). Each row shows a buffer write, not completion on the wire.

1. The first call writes U immediately. The software queue is empty.
2. ART arrives while hardware is busy. The driver queues it and enables the TX interrupt.
3. Each ready event accepts one more byte. After T enters hardware, the driver masks the interrupt to prevent repeated servicing of an empty queue.

The [episode source](https://github.com/artfulbytes/nsumo_video/blob/b84763ea484d488d6e8f5b4ebe151912b9837e3f/src/drivers/uart.c) keeps the active byte in the ring until the next interrupt. This implementation retires it on the hardware write. That changes how you interpret an empty ring.

## 4. What could go wrong?

| Interview question | Answer |
|---|---|
| Why only 15 bytes in a 16-byte array? | Equal head and tail means empty. If advancing head would reach tail, the ring is full. The mask 15 wraps indices because 16 is a power of two. |
| Why mask the TX interrupt? | Both foreground and ISR can service the queue. An interrupt between loading a byte and moving the tail could send it twice. Masking protects that sequence for one foreground producer. Volatile alone cannot do that. |
| Is buffered printing nonblocking? | The try function reports a full queue immediately. The print wrapper retries. It can stall if interrupts cannot run. Avoid calling it from an ISR. |
| Can I power down as soon as the queue empties? | Wait for the transmitter to finish the stop bit. The final byte may still be in hardware. |
| What if the terminal prints garbage? | Check the actual clock and baud settings, frame format and serial port. For a blank screen, verify the pin mux and TX routing, then inspect the waveform with a logic analyzer. |
| How would you measure the benefit? | Toggle a spare GPIO around the print call and capture it alongside TX. Compare caller duration and wire duration for the same message. Include a burst longer than the queue. |

## 5. How does the APB version differ?

The MSP430 can request another byte when its TX buffer becomes available. The [APB logic](../apb/apb_uart.sv) asserts its TX interrupt only when the FIFO is empty **and** the shifter is idle. The APB driver can refill several slots at once, but interrupt latency can introduce a gap between bursts.

![Icarus simulation of the APB peripheral with two wait states and 179 checks](demo/tx-smoke.png)

The terminal image shows [Icarus output](../results/logs/current_ws2.log). [Test T10](../simulation/tb_apb_uart_smoke.sv) checks the interval when the FIFO is empty and TX is still busy. The interrupt must stay low until transmission completes. This simulation and the C host test run separately. Neither demonstrates physical MSP430 operation.
