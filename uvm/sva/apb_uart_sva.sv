// -----------------------------------------------------------------------------
// apb_uart_sva.sv -- white-box assertions bound into apb_uart.
//   bind apb_uart apb_uart_sva u_sva (.*);   (see tb/tb_top.sv)
// Kept to the SVA subset both Verilator 5.x and commercial simulators accept
// (|-> / |=> / $stable / $rose / disable iff).
// -----------------------------------------------------------------------------
module apb_uart_sva (
    input logic       PCLK,
    input logic       PRESETn,
    input logic       PSEL,
    input logic       PENABLE,
    input logic       PREADY,
    input logic       PSLVERR,
    input logic       txd,
    input logic       irq,
    input logic       tx_busy,
    input logic       txf_full,
    input logic       txf_empty,
    input logic       rxf_full,
    input logic       rxf_empty,
    input logic [4:0] txf_level,
    input logic [4:0] rxf_level,
    input logic       loopback,
    input logic [2:0] int_en,
    input logic [2:0] int_st
);

    // PSLVERR is only meaningful (and only asserted) in the completing cycle
    a_slverr_only_on_completion: assert property (@(posedge PCLK) disable iff (!PRESETn) PSLVERR |-> (PSEL && PENABLE && PREADY));
    // FIFO flags are consistent with the level counters
    a_txf_flags: assert property (@(posedge PCLK) disable iff (!PRESETn) txf_full == (txf_level == 5'd16) && txf_empty == (txf_level == 5'd0));
    a_rxf_flags: assert property (@(posedge PCLK) disable iff (!PRESETn) rxf_full == (rxf_level == 5'd16) && rxf_empty == (rxf_level == 5'd0));
    a_txf_bound: assert property (@(posedge PCLK) disable iff (!PRESETn) txf_level <= 5'd16);
    a_rxf_bound: assert property (@(posedge PCLK) disable iff (!PRESETn) rxf_level <= 5'd16);
    // serial line idles high whenever the transmitter is idle (or in loopback)
    a_txd_idle:  assert property (@(posedge PCLK) disable iff (!PRESETn) (!tx_busy || loopback) |-> txd);
    // interrupt output is exactly the enabled-and-pending OR
    a_irq_def:   assert property (@(posedge PCLK) disable iff (!PRESETn) irq == |(int_st & int_en));
    // a frame is only started when data is available
    a_tx_start_needs_data: assert property (@(posedge PCLK) disable iff (!PRESETn) $rose(tx_busy) |-> $past(!txf_empty));

    c_tx_full:   cover property (@(posedge PCLK) disable iff (!PRESETn) txf_full);
    c_rx_full:   cover property (@(posedge PCLK) disable iff (!PRESETn) rxf_full);
    c_irq:       cover property (@(posedge PCLK) disable iff (!PRESETn) $rose(irq));
endmodule
