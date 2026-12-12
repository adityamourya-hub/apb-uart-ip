// -----------------------------------------------------------------------------
// apb_agent.svh -- APB3 master agent: item, driver, monitor, agent
// -----------------------------------------------------------------------------
class apb_seq_item extends uvm_sequence_item;
    rand bit        write;
    rand bit [11:0] addr;
    rand bit [31:0] data;          // write data, or read data returned by the driver
    bit             slverr;
    int unsigned    wait_cycles;   // observed PREADY wait states (monitor)
    constraint c_aligned { addr[1:0] == 2'b00; }
    constraint c_mapped  { addr inside {[12'h000:12'h01C]}; }

    `uvm_object_utils_begin(apb_seq_item)
        `uvm_field_int(write,  UVM_ALL_ON)
        `uvm_field_int(addr,   UVM_ALL_ON | UVM_HEX)
        `uvm_field_int(data,   UVM_ALL_ON | UVM_HEX)
        `uvm_field_int(slverr, UVM_ALL_ON)
    `uvm_object_utils_end
    function new(string name = "apb_seq_item"); super.new(name); endfunction
    function string convert2string();
        return $sformatf("%s addr=0x%03h data=0x%08h%s", write ? "WR" : "RD", addr, data,
                         slverr ? " SLVERR" : "");
    endfunction
endclass

typedef uvm_sequencer #(apb_seq_item) apb_sequencer;

class apb_driver extends uvm_driver #(apb_seq_item);
    `uvm_component_utils(apb_driver)
    virtual apb_if.drv vif;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        if (!uvm_config_db #(virtual apb_if.drv)::get(this, "", "apb_vif", vif))
            `uvm_fatal("NOVIF", "apb_vif not set")
    endfunction
    task run_phase(uvm_phase phase);
        vif.drv_cb.PSEL <= 1'b0; vif.drv_cb.PENABLE <= 1'b0;
        forever begin
            seq_item_port.get_next_item(req);
            wait (vif.PRESETn === 1'b1);
            drive(req);
            seq_item_port.item_done();
        end
    endtask
    // SETUP phase (PSEL=1, PENABLE=0) followed by ACCESS phase until PREADY.
    task drive(apb_seq_item t);
        @(vif.drv_cb);
        vif.drv_cb.PSEL    <= 1'b1;
        vif.drv_cb.PENABLE <= 1'b0;
        vif.drv_cb.PWRITE  <= t.write;
        vif.drv_cb.PADDR   <= t.addr;
        vif.drv_cb.PWDATA  <= t.write ? t.data : 32'h0;
        @(vif.drv_cb);
        vif.drv_cb.PENABLE <= 1'b1;
        do @(vif.drv_cb); while (vif.drv_cb.PREADY !== 1'b1);
        if (!t.write) t.data = vif.drv_cb.PRDATA;
        t.slverr = vif.drv_cb.PSLVERR;
        vif.drv_cb.PSEL    <= 1'b0;
        vif.drv_cb.PENABLE <= 1'b0;
        `uvm_info("APB_DRV", t.convert2string(), UVM_HIGH)
    endtask
endclass

class apb_monitor extends uvm_monitor;
    `uvm_component_utils(apb_monitor)
    virtual apb_if.mon vif;
    uvm_analysis_port #(apb_seq_item) ap;
    function new(string name, uvm_component parent); super.new(name, parent); ap = new("ap", this); endfunction
    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        if (!uvm_config_db #(virtual apb_if.mon)::get(this, "", "apb_vif", vif))
            `uvm_fatal("NOVIF", "apb_vif not set")
    endfunction
    task run_phase(uvm_phase phase);
        int unsigned waits = 0;
        forever begin
            @(vif.mon_cb);
            if (vif.PRESETn !== 1'b1) begin waits = 0; continue; end
            if (vif.mon_cb.PSEL && vif.mon_cb.PENABLE) begin
                if (vif.mon_cb.PREADY) begin
                    apb_seq_item t = apb_seq_item::type_id::create("t");
                    t.write       = vif.mon_cb.PWRITE;
                    t.addr        = vif.mon_cb.PADDR;
                    t.data        = vif.mon_cb.PWRITE ? vif.mon_cb.PWDATA : vif.mon_cb.PRDATA;
                    t.slverr      = vif.mon_cb.PSLVERR;
                    t.wait_cycles = waits;
                    waits = 0;
                    ap.write(t);
                end else waits++;
            end
        end
    endtask
endclass

class apb_agent extends uvm_agent;
    `uvm_component_utils(apb_agent)
    apb_sequencer sqr;
    apb_driver    drv;
    apb_monitor   mon;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        mon = apb_monitor::type_id::create("mon", this);
        if (get_is_active() == UVM_ACTIVE) begin
            sqr = apb_sequencer::type_id::create("sqr", this);
            drv = apb_driver::type_id::create("drv", this);
        end
    endfunction
    function void connect_phase(uvm_phase phase);
        if (get_is_active() == UVM_ACTIVE) drv.seq_item_port.connect(sqr.seq_item_export);
    endfunction
endclass
