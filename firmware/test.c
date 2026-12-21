#include <assert.h>
#include <stdio.h>
static unsigned room, count;
static int enabled;
static unsigned char wire[260];
static int tx_ready(void) { return room != 0; }
static void tx_irq(int on) { enabled = on; }
static void tx_send(unsigned char c)
{
    assert(room && count < sizeof wire);
    --room;
    wire[count++] = c;
}
#include "uart_tx.h"
int main(void)
{
    room = 3;
    uart_print("A\n", 0);
    assert(count == 3 && wire[0] == 'A' && wire[1] == '\r' && wire[2] == '\n');
    count = 0;
    for (unsigned i = 0; i < 256; ++i) {
        if (!uart_try_queue(i)) {
            assert(enabled && i - count == 15);
            room = 16;
            uart_tx_service();
            assert(uart_try_queue(i));
        }
    }
    while (enabled) {
        room = 1;
        uart_tx_service();
    }
    assert(count == 256);
    for (unsigned i = 0; i < count; ++i) assert(wire[i] == i);
    room = 1;
    uart_print("B\n", 1);
    assert(enabled && wire[256] == 'B');
    room = 2;
    uart_tx_service();
    assert(!enabled && count == 259 && wire[257] == '\r' && wire[258] == '\n');
    puts("UART TX host tests passed");
}
