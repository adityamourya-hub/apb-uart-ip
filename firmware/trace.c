/* Host demonstration. One simulated TX slot becomes available per event. */
#include <assert.h>
#include <stdio.h>

static int ready = 1, enabled;
static char sent;
static int tx_ready(void) { return ready; }
static void tx_irq(int on) { enabled = on; }
static void tx_send(unsigned char c)
{
    assert(ready);
    sent = c;
    ready = 0;
}
#include "uart_tx.h"

static void show(const char *event)
{
    char queue[16] = {0};
    unsigned n = 0;
    for (unsigned i = tail; i != head; i = (i + 1) & 15)
        queue[n++] = data[i];
    printf("%-16s   %-10c   %-12s   %s\n", event, sent ? sent : '-',
           n ? queue : "(empty)", enabled ? "on" : "off");
    sent = 0;
}

int main(void)
{
    puts("Event              TX write     Queue          TX IRQ enable");
    uart_print("U", 1);
    show("enqueue U");
    uart_print("ART", 1);
    show("enqueue ART");
    for (const char *p = "ART"; *p; ++p) {
        assert(enabled);
        ready = 1;
        uart_tx_service();
        assert(sent == *p);
        show("TX ready");
    }
    assert(!enabled && head == tail);
}
