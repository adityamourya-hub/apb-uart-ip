// -----------------------------------------------------------------------------
// apb_protocol_checker.sv -- APB3 protocol assertions as a bindable module
// (same properties as uvm/tb/apb_if.sv, for when you're not using the UVM
// interface).
// -----------------------------------------------------------------------------
module apb_protocol_checker #(parameter int AW = 12) (
    input logic          PCLK,
    input logic          PRESETn,
    input logic          PSEL,
    input logic          PENABLE,
    input logic          PWRITE,
    input logic [AW-1:0] PADDR,
    input logic [31:0]   PWDATA,
    input logic [31:0]   PRDATA,
    input logic          PREADY,
    input logic          PSLVERR
);
    a_setup_then_access: assert property (@(posedge PCLK) disable iff (!PRESETn) (PSEL && !PENABLE) |=> (PSEL && PENABLE));
    a_enable_needs_sel:  assert property (@(posedge PCLK) disable iff (!PRESETn) PENABLE |-> PSEL);
    a_stable_access:     assert property (@(posedge PCLK) disable iff (!PRESETn) (PSEL && PENABLE && !PREADY) |=>
                                          ($stable(PADDR) && $stable(PWRITE) && $stable(PWDATA) && PENABLE));
    a_stable_setup:      assert property (@(posedge PCLK) disable iff (!PRESETn) (PSEL && !PENABLE) |=> ($stable(PADDR) && $stable(PWRITE) && $stable(PWDATA)));
    a_enable_drops:      assert property (@(posedge PCLK) disable iff (!PRESETn) (PSEL && PENABLE && PREADY) |=> !PENABLE);
    a_rdata_known:       assert property (@(posedge PCLK) disable iff (!PRESETn) (PSEL && PENABLE && PREADY && !PWRITE) |-> !$isunknown(PRDATA));
    a_slverr_known:      assert property (@(posedge PCLK) disable iff (!PRESETn) (PSEL && PENABLE && PREADY) |-> !$isunknown(PSLVERR));
endmodule
