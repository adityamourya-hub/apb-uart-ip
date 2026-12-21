#ifndef UART_TX_H
#define UART_TX_H

/* Single foreground writer. Backend supplies ready, send and TX IRQ mask.
 * Mask only this source while publishing bytes. Both backends retain pending
 * readiness while masked. One unused slot distinguishes full from empty. */
static volatile unsigned char data[16], head, tail;

static inline void uart_tx_service(void)
{
    while (tail != head && tx_ready()) {
        tx_send(data[tail]);
        tail = (tail + 1u) & 15u;
    }
    tx_irq(tail != head);
}

static inline int uart_try_queue(unsigned char byte)
{
    tx_irq(0);
    unsigned char next = (head + 1u) & 15u;
    if (next == tail) {
        tx_irq(1);
        return 0;
    }
    data[head] = byte;
    head = next;
    uart_tx_service(); /* prime an idle transmitter before returning */
    return 1;
}

static inline void uart_put_byte(unsigned char byte, int buffered)
{
    if (buffered) {
        while (!uart_try_queue(byte)) { /* allow interrupts between attempts */ }
    } else {
        while (!tx_ready()) {}
        tx_send(byte);
    }
}

static inline void uart_print(const char *s, int buffered)
{
    while (*s) {
        if (*s == '\n') uart_put_byte('\r', buffered);
        uart_put_byte((unsigned char)*s++, buffered);
    }
}
#endif
