// -----------------------------------------------------------------------------
// uart_if.sv -- Serial line interface (TB drives rxd, observes txd).
// clk is the DUT clock, used by the agents for exact bit timing.
// -----------------------------------------------------------------------------
interface uart_if (input logic clk, input logic rst_n);
    logic rxd;      // driven by the UVM UART driver  (DUT input)
    logic txd;      // driven by the DUT              (DUT output)
    logic irq;

    // line idles high whenever the DUT is in reset
    a_txd_idle_in_reset: assert property (@(posedge clk) !rst_n |-> txd === 1'b1)
        else $error("UART: txd not idle during reset");
    // no X on the serial output after reset
    a_txd_known: assert property (@(posedge clk) disable iff (!rst_n) !$isunknown(txd))
        else $error("UART: X on txd");
endinterface
