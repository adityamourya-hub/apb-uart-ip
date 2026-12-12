// -----------------------------------------------------------------------------
// uart_scoreboard.svh -- End-to-end checking.
//  TX path : APB writes to TXDATA (accepted, no PSLVERR) -> expected frames on
//            txd (or on the internal loopback) in order, masked to nbits.
//  RX path : frames driven on rxd (decoded by the UART monitor incl. injected
//            errors) -> expected APB RXDATA reads (data + frame/parity flags).
//  A 16-entry model of the RX FIFO predicts overruns exactly; a model of the
//  TX FIFO occupancy predicts TX overflow (PSLVERR on TXDATA).
//  Snoops CTRL writes to follow loopback / FIFO clears.
// -----------------------------------------------------------------------------
`uvm_analysis_imp_decl(_apb)
`uvm_analysis_imp_decl(_tx)
`uvm_analysis_imp_decl(_rx)

class uart_scoreboard extends uvm_scoreboard;
    `uvm_component_utils(uart_scoreboard)
    uvm_analysis_imp_apb #(apb_seq_item, uart_scoreboard)  apb_imp;
    uvm_analysis_imp_tx  #(uart_seq_item, uart_scoreboard) tx_imp;
    uvm_analysis_imp_rx  #(uart_seq_item, uart_scoreboard) rx_imp;
    uart_env_cfg cfg;

    bit [7:0] exp_tx [$];          // bytes expected on the serial output
    bit [9:0] exp_rx [$];          // {parity_err, frame_err, data} expected from RXDATA
    int unsigned tx_checked, rx_checked, rx_dropped_overrun, tx_rejected, errors;
    bit          loopback;
    bit          exp_overrun, exp_frame_err, exp_parity_err;

    function new(string name, uvm_component parent);
        super.new(name, parent);
        apb_imp = new("apb_imp", this); tx_imp = new("tx_imp", this); rx_imp = new("rx_imp", this);
    endfunction
    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        if (!uvm_config_db #(uart_env_cfg)::get(this, "", "cfg", cfg)) `uvm_fatal("NOCFG", "cfg")
    endfunction

    // the RX FIFO model receives a byte; overflow beyond depth is dropped
    function void rx_arrival(bit [9:0] entry);
        if (exp_rx.size() >= cfg.fifo_depth) begin
            rx_dropped_overrun++; exp_overrun = 1;
        end else exp_rx.push_back(entry);
        if (entry[8]) exp_frame_err = 1;
        if (entry[9]) exp_parity_err = 1;
    endfunction

    function void write_apb(apb_seq_item t);
        case (t.addr)
            12'h00: if (t.write) begin
                loopback = t.data[7];
                if (t.data[8]) exp_tx.delete();          // TX_FIFO_CLR (used with TX idle)
                if (t.data[9]) exp_rx.delete();          // RX_FIFO_CLR
            end
            12'h04: if (t.write) begin                   // W1C of sticky errors
                if (t.data[8])  exp_frame_err  = 0;
                if (t.data[9])  exp_parity_err = 0;
                if (t.data[10]) exp_overrun    = 0;
            end
            12'h0C: if (t.write) begin
                if (t.slverr) tx_rejected++;             // FIFO full: byte dropped
                else exp_tx.push_back(t.data[7:0] & cfg.data_mask());
            end
            12'h10: if (!t.write && !t.slverr) begin
                if (t.data[31]) begin
                    bit [9:0] e;
                    if (exp_rx.size() == 0) begin
                        `uvm_error("SB_RX", $sformatf("RXDATA returned %08h but no byte was expected", t.data))
                        errors++;
                    end else begin
                        e = exp_rx.pop_front();
                        if (t.data[9:0] !== e) begin
                            `uvm_error("SB_RX", $sformatf("RXDATA %03h expected %03h", t.data[9:0], e)); errors++;
                        end
                        rx_checked++;
                    end
                end else if (exp_rx.size() != 0) begin
                    `uvm_error("SB_RX", "RXDATA reported empty while bytes are expected"); errors++;
                end
            end
            default: ;
        endcase
        if (t.addr == 12'h04 && !t.write) begin           // sticky error flags must match the model
            if (t.data[8] !== exp_frame_err || t.data[9] !== exp_parity_err || t.data[10] !== exp_overrun) begin
                `uvm_error("SB_STATUS", $sformatf("STATUS errors fe/pe/ov=%0b%0b%0b expected %0b%0b%0b",
                    t.data[8], t.data[9], t.data[10], exp_frame_err, exp_parity_err, exp_overrun)); errors++;
            end
        end
    endfunction

    function void write_tx(uart_seq_item t);      // frame observed on the DUT txd pin
        bit [7:0] e;
        if (exp_tx.size() == 0) begin `uvm_error("SB_TX", $sformatf("unexpected TX frame %s", t.convert2string())); errors++; return; end
        e = exp_tx.pop_front();
        if (t.data !== e || t.frame_err || t.parity_err) begin
            `uvm_error("SB_TX", $sformatf("TX frame %s expected data=0x%02h", t.convert2string(), e)); errors++;
        end
        tx_checked++;
    endfunction

    function void write_rx(uart_seq_item t);      // frame driven on rxd
        if (!loopback) rx_arrival({t.parity_err, t.frame_err, t.data & cfg.data_mask()});
    endfunction

    // loopback: the frame never reaches txd; the sequences call this when a
    // byte is known to have been looped back (TXDATA accepted in loopback mode)
    function void loopback_byte(bit [7:0] d);
        void'(exp_tx.pop_front());
        rx_arrival({2'b00, d & cfg.data_mask()});
        tx_checked++;
    endfunction

    function void check_phase(uvm_phase phase);
        if (!loopback && exp_tx.size() != 0) begin
            `uvm_error("SB_TX", $sformatf("%0d expected TX bytes never transmitted", exp_tx.size())); errors++;
        end
    endfunction
    function void report_phase(uvm_phase phase);
        `uvm_info("SB", $sformatf("TX frames checked=%0d  RX bytes checked=%0d  RX overrun drops=%0d  TX rejected=%0d  errors=%0d",
                                  tx_checked, rx_checked, rx_dropped_overrun, tx_rejected, errors), UVM_LOW)
    endfunction
endclass
