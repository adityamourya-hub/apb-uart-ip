# =============================================================================
# apb_uart.sdc -- Timing constraints for the SKY130 implementation of apb_uart
#
# Clock: PCLK = 50 MHz (20.0 ns). Derivation (docs/ASIC_FLOW.md):
#  * functional need : 16x oversampling of 115200 baud = 1.843 MHz minimum;
#                      at 50 MHz BAUD_DIV = 27 -> 115741 baud (+0.47 % error,
#                      well inside the ~+/-3 % a 16x receiver tolerates)
#  * SoC context     : APB peripheral buses typically run at 25..100 MHz
#  * timing margin   : Yosys/ABC pre-layout worst combinational path = 3.26 ns
#                      (TT 25C 1.80 V, no wire load) -> 20 ns leaves ample room
#                      for clock-to-Q, setup, wire RC, CTS skew and the SS corner
# IO: APB is an on-chip bus -> 20 % of the period budgeted outside the block.
#     rxd is asynchronous (2-flop synchronizer inside) -> false path.
# =============================================================================
set clk_period 20.0
create_clock -name PCLK -period $clk_period [get_ports PCLK]
set_clock_uncertainty 0.25 [get_clocks PCLK]
set_clock_transition  0.15 [get_clocks PCLK]

set io_delay [expr {0.2 * $clk_period}]
set apb_in  [list PSEL PENABLE PWRITE {PADDR[*]} {PWDATA[*]}]
set_input_delay  $io_delay -clock PCLK [get_ports $apb_in]
set_output_delay $io_delay -clock PCLK [get_ports {PRDATA[*] PREADY PSLVERR txd irq}]

# asynchronous inputs
set_false_path -from [get_ports rxd]
set_false_path -from [get_ports PRESETn]

# environment (OpenLane defaults for SKY130 HD)
set_driving_cell -lib_cell sky130_fd_sc_hd__inv_2 -pin Y [all_inputs]
set_load 0.0334 [all_outputs]
set_max_fanout 10 [current_design]
