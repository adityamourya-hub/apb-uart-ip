// -----------------------------------------------------------------------------
// tb_top.sv -- UVM top level: clock/reset, interfaces, DUT, SVA bind, run_test().
//   +UVM_TESTNAME=uart_tx_test     (see tests/uart_tests.svh for the 11 tests)
//   +define+APB_WAIT_STATES=2      (optional: run with APB wait states)
// -----------------------------------------------------------------------------
`timescale 1ns/1ps
`include "uvm_macros.svh"
`ifndef APB_WAIT_STATES
`define APB_WAIT_STATES 0
`endif
module tb_top;
    import uvm_pkg::*;
    import uart_env_pkg::*;

    logic clk = 1'b0, rst_n = 1'b0;
    always #10 clk = ~clk;                         // 50 MHz PCLK
    initial begin repeat (5) @(posedge clk); rst_n <= 1'b1; end

    apb_if  apb (.PCLK(clk), .PRESETn(rst_n));
    uart_if uif (.clk(clk),  .rst_n(rst_n));

    apb_uart #(.CLK_HZ(50_000_000), .BAUD(115_200), .FIFO_AW(4), .WAIT_STATES(`APB_WAIT_STATES)) dut (
        .PCLK(clk), .PRESETn(rst_n),
        .PSEL(apb.PSEL), .PENABLE(apb.PENABLE), .PWRITE(apb.PWRITE), .PADDR(apb.PADDR),
        .PWDATA(apb.PWDATA), .PRDATA(apb.PRDATA), .PREADY(apb.PREADY), .PSLVERR(apb.PSLVERR),
        .rxd(uif.rxd), .txd(uif.txd), .irq(uif.irq));

    bind apb_uart apb_uart_sva u_sva (
        .PCLK(PCLK), .PRESETn(PRESETn), .PSEL(PSEL), .PENABLE(PENABLE), .PREADY(PREADY),
        .PSLVERR(PSLVERR), .txd(txd), .irq(irq), .tx_busy(tx_busy), .txf_full(txf_full),
        .txf_empty(txf_empty), .rxf_full(rxf_full), .rxf_empty(rxf_empty),
        .txf_level(txf_level), .rxf_level(rxf_level), .loopback(loopback),
        .int_en(int_en), .int_st(int_st));

    initial begin
        uart_env_cfg cfg;
        cfg = new("cfg");
        uvm_config_db #(virtual apb_if.drv)::set(null, "uvm_test_top.env.apb.drv", "apb_vif", apb.drv);
        uvm_config_db #(virtual apb_if.mon)::set(null, "uvm_test_top.env.apb.mon", "apb_vif", apb.mon);
        uvm_config_db #(virtual uart_if)::set(null, "*", "uart_vif", uif);
        uvm_config_db #(uart_env_cfg)::set(null, "*", "cfg", cfg);
        run_test("uart_tx_test");
    end
endmodule
