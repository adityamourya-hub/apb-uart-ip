// sva_binds.sv -- attaches the protocol and white-box assertions to apb_uart
// for the executable (non-UVM) environment.
module sva_binds;
    bind apb_uart apb_protocol_checker #(.AW(AW)) u_apb_chk (
        .PCLK(PCLK), .PRESETn(PRESETn), .PSEL(PSEL), .PENABLE(PENABLE), .PWRITE(PWRITE),
        .PADDR(PADDR), .PWDATA(PWDATA), .PRDATA(PRDATA), .PREADY(PREADY), .PSLVERR(PSLVERR));
    bind apb_uart apb_uart_sva u_sva (
        .PCLK(PCLK), .PRESETn(PRESETn), .PSEL(PSEL), .PENABLE(PENABLE), .PREADY(PREADY),
        .PSLVERR(PSLVERR), .txd(txd), .irq(irq), .tx_busy(tx_busy), .txf_full(txf_full),
        .txf_empty(txf_empty), .rxf_full(rxf_full), .rxf_empty(rxf_empty),
        .txf_level(txf_level), .rxf_level(rxf_level), .loopback(loopback),
        .int_en(int_en), .int_st(int_st));
endmodule
