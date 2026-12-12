// -----------------------------------------------------------------------------
// uart_tests.svh -- UVM tests. Each test builds the same environment and runs
// one virtual sequence; pass/fail is decided from the UVM report server
// (any UVM_ERROR/UVM_FATAL -> "TEST FAILED").
// -----------------------------------------------------------------------------
class uart_base_test extends uvm_test;
    `uvm_component_utils(uart_base_test)
    uart_env     env;
    uart_env_cfg cfg;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        if (!uvm_config_db #(uart_env_cfg)::get(this, "", "cfg", cfg)) begin
            cfg = uart_env_cfg::type_id::create("cfg");
            uvm_config_db #(uart_env_cfg)::set(this, "*", "cfg", cfg);
        end
        env = uart_env::type_id::create("env", this);
    endfunction
    virtual function uart_base_vseq make_vseq(); return null; endfunction
    task run_phase(uvm_phase phase);
        uart_base_vseq vs = make_vseq();
        phase.raise_objection(this);
        wait (env.vsqr.uvif.rst_n === 1'b1);
        repeat (5) @(posedge env.vsqr.uvif.clk);
        if (vs != null) vs.start(env.vsqr);
        repeat (100) @(posedge env.vsqr.uvif.clk);
        phase.drop_objection(this);
    endtask
    function void report_phase(uvm_phase phase);
        uvm_report_server rs = uvm_report_server::get_server();
        int n = rs.get_severity_count(UVM_ERROR) + rs.get_severity_count(UVM_FATAL);
        `uvm_info("RESULT", $sformatf("%s: %s (%0d errors)", get_type_name(), n ? "TEST FAILED" : "TEST PASSED", n), UVM_NONE)
    endfunction
endclass

`define UART_TEST(TNAME, VSEQ) \
class TNAME extends uart_base_test; \
    `uvm_component_utils(TNAME) \
    function new(string name, uvm_component parent); super.new(name, parent); endfunction \
    virtual function uart_base_vseq make_vseq(); return VSEQ::type_id::create("vseq"); endfunction \
endclass

`UART_TEST(uart_reset_test,         reset_vseq)          //  1 reset values (RAL hw-reset)
`UART_TEST(uart_reg_rw_test,        reg_rw_vseq)         //  2 APB register R/W, PSLVERR
`UART_TEST(uart_tx_test,            tx_vseq)             //  3 transmission
`UART_TEST(uart_rx_test,            rx_vseq)             //  4 reception
`UART_TEST(uart_loopback_test,      loopback_vseq)       //  5 TX->RX internal loopback
`UART_TEST(uart_b2b_tx_test,        b2b_vseq)            //  6 back-to-back transmissions
`UART_TEST(uart_stop_err_test,      stop_err_vseq)       //  7 invalid stop bits
`UART_TEST(uart_rx_sync_test,       rx_sync_vseq)        //  8 RX synchronisation, glitch, skew
`UART_TEST(uart_fifo_boundary_test, fifo_boundary_vseq)  //  9 FIFO full/overflow/overrun/clear
`UART_TEST(uart_error_test,         error_vseq)          // 10 parity/framing errors, irq
`UART_TEST(uart_baud_test,          baud_vseq)           // 11 baud-rate / format matrix
