// -----------------------------------------------------------------------------
// apb_if.sv -- APB3 interface: clocking blocks plus protocol assertions.
// -----------------------------------------------------------------------------
interface apb_if #(parameter int AW = 12) (input logic PCLK, input logic PRESETn);
    logic          PSEL;
    logic          PENABLE;
    logic          PWRITE;
    logic [AW-1:0] PADDR;
    logic [31:0]   PWDATA;
    logic [31:0]   PRDATA;
    logic          PREADY;
    logic          PSLVERR;

    clocking drv_cb @(posedge PCLK);
        default input #1step output #1;
        output PSEL, PENABLE, PWRITE, PADDR, PWDATA;
        input  PRDATA, PREADY, PSLVERR;
    endclocking
    clocking mon_cb @(posedge PCLK);
        default input #1step;
        input PSEL, PENABLE, PWRITE, PADDR, PWDATA, PRDATA, PREADY, PSLVERR;
    endclocking
    modport drv (clocking drv_cb, input PRESETn);
    modport mon (clocking mon_cb, input PRESETn);

    // ------------------------------------------------ APB3 protocol checks
    // (AMBA APB Protocol Specification, IHI 0024C, section 3)
    // A transfer starts with a SETUP cycle (PSEL=1, PENABLE=0)...
    property p_setup_then_access;
        @(posedge PCLK) disable iff (!PRESETn)
        (PSEL && !PENABLE) |=> (PSEL && PENABLE);
    endproperty
    // ...PENABLE is never asserted without PSEL...
    property p_enable_needs_sel;
        @(posedge PCLK) disable iff (!PRESETn) PENABLE |-> PSEL;
    endproperty
    // ...address, direction and write data are stable from SETUP to completion...
    property p_stable_in_access;
        @(posedge PCLK) disable iff (!PRESETn)
        (PSEL && PENABLE && !PREADY) |=> ($stable(PADDR) && $stable(PWRITE) && $stable(PWDATA) && PENABLE);
    endproperty
    property p_stable_setup_to_access;
        @(posedge PCLK) disable iff (!PRESETn)
        (PSEL && !PENABLE) |=> ($stable(PADDR) && $stable(PWRITE) && $stable(PWDATA));
    endproperty
    // ...PENABLE is deasserted after the completing cycle (no back-to-back ACCESS)
    property p_enable_drops;
        @(posedge PCLK) disable iff (!PRESETn) (PSEL && PENABLE && PREADY) |=> !PENABLE;
    endproperty
    // ...slave outputs are never X during a completing access
    property p_no_x_on_completion;
        @(posedge PCLK) disable iff (!PRESETn)
        (PSEL && PENABLE && PREADY) |-> (!$isunknown(PSLVERR) && (PWRITE || !$isunknown(PRDATA)));
    endproperty

    a_setup_then_access:      assert property (p_setup_then_access)      else $error("APB: SETUP not followed by ACCESS");
    a_enable_needs_sel:       assert property (p_enable_needs_sel)       else $error("APB: PENABLE without PSEL");
    a_stable_in_access:       assert property (p_stable_in_access)       else $error("APB: signals changed during wait states");
    a_stable_setup_to_access: assert property (p_stable_setup_to_access) else $error("APB: signals changed SETUP->ACCESS");
    a_enable_drops:           assert property (p_enable_drops)           else $error("APB: PENABLE held after completion");
    a_no_x_on_completion:     assert property (p_no_x_on_completion)     else $error("APB: X on PRDATA/PSLVERR");
    c_wait_state:             cover property (@(posedge PCLK) PSEL && PENABLE && !PREADY);
    c_slverr:                 cover property (@(posedge PCLK) PSEL && PENABLE && PREADY && PSLVERR);
endinterface
