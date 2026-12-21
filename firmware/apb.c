/* Bind an aligned, strongly ordered device address before enabling the IRQ.
 * This TX-only example owns CTRL and INT_EN. Start from reset. */
#include <stdint.h>
static volatile uint32_t *regs;
enum { CTRL = 0, STATUS = 1, BAUD_DIV = 2, TXDATA = 3, INT_EN = 5, INT_STATUS = 6 };
static int tx_ready(void) { return (regs[STATUS] & 32u) != 0; }
static void tx_send(unsigned char c) { regs[TXDATA] = c; }
static void tx_irq(int on) { regs[INT_EN] = on ? 2u : 0u; }
#include "uart_tx.h"

void apb_uart_isr(void)
{
    if (regs[INT_EN] & regs[INT_STATUS] & 2u) uart_tx_service();
}

void apb_uart_demo(volatile uint32_t *base, int buffered)
{
    regs = base;
    tx_irq(0);
    regs[BAUD_DIV] = 27; /* 50 MHz */
    regs[CTRL] = 0x0d;   /* TX, 8N1 */
    uart_print("Hello from APB UART\n", buffered);
}
