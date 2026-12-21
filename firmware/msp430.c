#include <msp430g2553.h>
#ifndef BUFFERED
#define BUFFERED 1
#endif

static int tx_ready(void) { return IFG2 & UCA0TXIFG; }
static void tx_send(unsigned char c) { UCA0TXBUF = c; }
static void tx_irq(int on)
{
    if (on) IE2 |= UCA0TXIE;
    else IE2 &= ~UCA0TXIE;
}
#include "uart_tx.h"

/* The demo leaves USCI_B0 disabled on this shared vector. */
#ifdef __clang__
__attribute__((interrupt(6)))
#else
__attribute__((interrupt(USCIAB0TX_VECTOR)))
#endif
void uart_isr(void)
{
    if (tx_ready()) uart_tx_service();
}

int main(void)
{
    WDTCTL = WDTPW | WDTHOLD;
    if (CALBC1_16MHZ == 0xff || CALDCO_16MHZ == 0xff) for (;;) {}
    DCOCTL = 0;
    BCSCTL1 = CALBC1_16MHZ;
    DCOCTL = CALDCO_16MHZ;
    P1SEL |= BIT2;
    P1SEL2 |= BIT2;
    UCA0CTL1 = UCSWRST | UCSSEL_2;
    UCA0CTL0 = 0;
    /* 16 MHz / 115200 = 138 + 0.889, low-frequency mode. */
    UCA0BR0 = 138;
    UCA0BR1 = 0;
    UCA0MCTL = UCBRS_7;
    UCA0CTL1 &= ~UCSWRST;
    tx_irq(0);
    __asm__ volatile ("eint\n\tnop" ::: "memory");
    uart_print("Hello from MSP430\n", BUFFERED);
    for (;;) {}
}
