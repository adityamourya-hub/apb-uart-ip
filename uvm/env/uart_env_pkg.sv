// -----------------------------------------------------------------------------
// uart_env_pkg.sv -- UVM verification package for apb_uart.
// Compile order: uvm_pkg -> interfaces -> this package -> sva -> DUT -> tb_top
// -----------------------------------------------------------------------------
package uart_env_pkg;
    import uvm_pkg::*;
    `include "uvm_macros.svh"
    `include "uart_env_cfg.svh"
    `include "apb_agent.svh"
    `include "uart_agent.svh"
    `include "uart_reg_model.svh"
    `include "uart_scoreboard.svh"
    `include "uart_coverage.svh"
    `include "uart_env.svh"
    `include "uart_sequences.svh"
    `include "uart_tests.svh"
endpackage
