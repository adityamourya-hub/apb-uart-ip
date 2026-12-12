// -----------------------------------------------------------------------------
// uart_agent.svh -- Serial-line agent: item, driver (drives DUT rxd), monitor
// (decodes BOTH lines: DUT txd -> ap_tx, TB-driven rxd -> ap_rx), agent.
// Line format / bit time come from the shared uart_env_cfg.
// -----------------------------------------------------------------------------
class uart_seq_item extends uvm_sequence_item;
    rand bit [7:0] data;
    rand bit       bad_parity;      // inject a parity error
    rand bit       bad_stop;        // inject an invalid (low) stop bit
    rand int       skew_pct;        // baud mismatch of this frame, in percent
    rand int       idle_bits;       // idle time before the frame
    rand bit       glitch_before;   // short low pulse (< 1/2 bit) before the frame
    // filled in by the monitor
    bit            frame_err;
    bit            parity_err;
    int unsigned   nbits;
    constraint c_defaults {
        soft bad_parity == 0; soft bad_stop == 0; soft glitch_before == 0;
        skew_pct inside {[-3:3]}; soft skew_pct == 0;
        idle_bits inside {[0:4]};
    }
    `uvm_object_utils_begin(uart_seq_item)
        `uvm_field_int(data,       UVM_ALL_ON | UVM_HEX)
        `uvm_field_int(bad_parity, UVM_ALL_ON)
        `uvm_field_int(bad_stop,   UVM_ALL_ON)
        `uvm_field_int(frame_err,  UVM_ALL_ON)
        `uvm_field_int(parity_err, UVM_ALL_ON)
    `uvm_object_utils_end
    function new(string name = "uart_seq_item"); super.new(name); endfunction
    function string convert2string();
        return $sformatf("data=0x%02h fe=%0b pe=%0b skew=%0d%%", data, frame_err, parity_err, skew_pct);
    endfunction
endclass

typedef uvm_sequencer #(uart_seq_item) uart_sequencer;

class uart_driver extends uvm_driver #(uart_seq_item);
    `uvm_component_utils(uart_driver)
    virtual uart_if vif;
    uart_env_cfg    cfg;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        if (!uvm_config_db #(virtual uart_if)::get(this, "", "uart_vif", vif)) `uvm_fatal("NOVIF", "uart_vif")
        if (!uvm_config_db #(uart_env_cfg)::get(this, "", "cfg", cfg))         `uvm_fatal("NOCFG", "cfg")
    endfunction
    task run_phase(uvm_phase phase);
        vif.rxd <= 1'b1;
        forever begin
            seq_item_port.get_next_item(req);
            drive_frame(req);
            seq_item_port.item_done();
        end
    endtask
    task hold(int cycles); repeat (cycles) @(posedge vif.clk); endtask
    task drive_frame(uart_seq_item t);
        int bit_clks = cfg.bit_clocks() * (100 + t.skew_pct) / 100;
        bit par;
        par = ^(t.data & cfg.data_mask()) ^ cfg.parity_odd ^ t.bad_parity;
        hold(t.idle_bits * cfg.bit_clocks());
        if (t.glitch_before) begin
            vif.rxd <= 1'b0; hold(bit_clks / 4); vif.rxd <= 1'b1; hold(2 * bit_clks);
        end
        vif.rxd <= 1'b0; hold(bit_clks);                                   // start
        for (int i = 0; i < cfg.nbits; i++) begin vif.rxd <= t.data[i]; hold(bit_clks); end
        if (cfg.parity_en) begin vif.rxd <= par; hold(bit_clks); end
        vif.rxd <= t.bad_stop ? 1'b0 : 1'b1; hold(bit_clks);               // stop
        vif.rxd <= 1'b1;
        if (t.bad_stop) hold(bit_clks);                                    // let the line idle
        if (cfg.stop2) hold(bit_clks);
        `uvm_info("UART_DRV", t.convert2string(), UVM_HIGH)
    endtask
endclass

class uart_monitor extends uvm_monitor;
    `uvm_component_utils(uart_monitor)
    virtual uart_if vif;
    uart_env_cfg    cfg;
    uvm_analysis_port #(uart_seq_item) ap_tx;   // frames sent by the DUT
    uvm_analysis_port #(uart_seq_item) ap_rx;   // frames driven into the DUT
    function new(string name, uvm_component parent);
        super.new(name, parent); ap_tx = new("ap_tx", this); ap_rx = new("ap_rx", this);
    endfunction
    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        if (!uvm_config_db #(virtual uart_if)::get(this, "", "uart_vif", vif)) `uvm_fatal("NOVIF", "uart_vif")
        if (!uvm_config_db #(uart_env_cfg)::get(this, "", "cfg", cfg))         `uvm_fatal("NOCFG", "cfg")
    endfunction
    task run_phase(uvm_phase phase);
        fork
            forever watch(1'b1);
            forever watch(1'b0);
        join
    endtask
    // Decode one frame on txd (is_tx=1) or rxd (is_tx=0); abort on reset.
    task watch(bit is_tx);
        uart_seq_item t;
        int bc;
        bit p;
        @(negedge (is_tx ? vif.txd : vif.rxd));
        if (vif.rst_n !== 1'b1) return;
        bc = cfg.bit_clocks();
        repeat (bc / 2) @(posedge vif.clk);
        if ((is_tx ? vif.txd : vif.rxd) !== 1'b0) return;                  // glitch, not a start bit
        t = uart_seq_item::type_id::create(is_tx ? "tx_frame" : "rx_frame");
        t.data = 0; t.nbits = cfg.nbits;
        for (int i = 0; i < cfg.nbits; i++) begin
            repeat (bc) @(posedge vif.clk);
            t.data[i] = is_tx ? vif.txd : vif.rxd;
        end
        if (cfg.parity_en) begin
            repeat (bc) @(posedge vif.clk);
            p = is_tx ? vif.txd : vif.rxd;
            t.parity_err = ((^t.data) ^ p) != cfg.parity_odd;
        end
        repeat (bc) @(posedge vif.clk);
        t.frame_err = ((is_tx ? vif.txd : vif.rxd) !== 1'b1);
        if (vif.rst_n !== 1'b1) return;
        if (is_tx) ap_tx.write(t); else ap_rx.write(t);
        // finish the stop bit before re-arming so a bad stop is not re-triggered
        repeat (bc / 2) @(posedge vif.clk);
        if (t.frame_err) wait ((is_tx ? vif.txd : vif.rxd) === 1'b1);
    endtask
endclass

class uart_agent extends uvm_agent;
    `uvm_component_utils(uart_agent)
    uart_sequencer sqr;
    uart_driver    drv;
    uart_monitor   mon;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        mon = uart_monitor::type_id::create("mon", this);
        if (get_is_active() == UVM_ACTIVE) begin
            sqr = uart_sequencer::type_id::create("sqr", this);
            drv = uart_driver::type_id::create("drv", this);
        end
    endfunction
    function void connect_phase(uvm_phase phase);
        if (get_is_active() == UVM_ACTIVE) drv.seq_item_port.connect(sqr.seq_item_export);
    endfunction
endclass
