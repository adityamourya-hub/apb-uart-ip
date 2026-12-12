// -----------------------------------------------------------------------------
// uart_env.svh -- Environment: agents, RAL + predictor, scoreboard, coverage,
// virtual sequencer.
// -----------------------------------------------------------------------------
class uart_vsequencer extends uvm_sequencer;
    `uvm_component_utils(uart_vsequencer)
    apb_sequencer   apb_sqr;
    uart_sequencer  uart_sqr;
    uart_reg_block  regs;
    uart_env_cfg    cfg;
    uart_scoreboard sb;
    virtual uart_if uvif;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
endclass

class uart_env extends uvm_env;
    `uvm_component_utils(uart_env)
    apb_agent          apb;
    uart_agent         uart;
    uart_scoreboard    sb;
    uart_coverage      cov;
    uart_frame_cov_fwd cov_tx, cov_rx;
    uart_vsequencer    vsqr;
    uart_reg_block     regs;
    reg2apb_adapter    adapter;
    uvm_reg_predictor #(apb_seq_item) predictor;
    uart_env_cfg       cfg;

    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        if (!uvm_config_db #(uart_env_cfg)::get(this, "", "cfg", cfg)) `uvm_fatal("NOCFG", "cfg")
        apb    = apb_agent::type_id::create("apb", this);
        uart   = uart_agent::type_id::create("uart", this);
        sb     = uart_scoreboard::type_id::create("sb", this);
        cov    = uart_coverage::type_id::create("cov", this);
        cov_tx = uart_frame_cov_fwd::type_id::create("cov_tx", this);
        cov_rx = uart_frame_cov_fwd::type_id::create("cov_rx", this);
        vsqr   = uart_vsequencer::type_id::create("vsqr", this);
        regs   = uart_reg_block::type_id::create("regs");
        regs.build();
        adapter   = reg2apb_adapter::type_id::create("adapter");
        predictor = uvm_reg_predictor #(apb_seq_item)::type_id::create("predictor", this);
    endfunction
    function void connect_phase(uvm_phase phase);
        regs.default_map.set_sequencer(apb.sqr, adapter);
        regs.default_map.set_auto_predict(0);
        predictor.map     = regs.default_map;
        predictor.adapter = adapter;
        apb.mon.ap.connect(predictor.bus_in);
        apb.mon.ap.connect(sb.apb_imp);
        apb.mon.ap.connect(cov.analysis_export);
        uart.mon.ap_tx.connect(sb.tx_imp);
        uart.mon.ap_rx.connect(sb.rx_imp);
        cov_tx.cov = cov; cov_tx.is_tx = 1; cov_rx.cov = cov; cov_rx.is_tx = 0;
        uart.mon.ap_tx.connect(cov_tx.analysis_export);
        uart.mon.ap_rx.connect(cov_rx.analysis_export);
        vsqr.apb_sqr = apb.sqr; vsqr.uart_sqr = uart.sqr; vsqr.regs = regs; vsqr.cfg = cfg; vsqr.sb = sb;
        if (!uvm_config_db #(virtual uart_if)::get(this, "", "uart_vif", vsqr.uvif)) `uvm_fatal("NOVIF", "uart_vif")
    endfunction
endclass
