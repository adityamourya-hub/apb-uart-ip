// -----------------------------------------------------------------------------
// uart_coverage.svh -- Functional coverage collector (subscriber of the APB
// monitor; the UART monitor feeds frame-level coverage via write_frame()).
// -----------------------------------------------------------------------------
class uart_coverage extends uvm_subscriber #(apb_seq_item);
    `uvm_component_utils(uart_coverage)
    uart_env_cfg cfg;
    apb_seq_item tr;
    bit [31:0]   ctrl_shadow = 32'hC;
    bit [15:0]   div_shadow  = 16'd27;
    uart_seq_item fr;
    bit          fr_is_tx;

    covergroup cg_reg_access;
        cp_addr: coverpoint tr.addr {
            bins ctrl = {12'h00}; bins status = {12'h04}; bins baud = {12'h08}; bins txdata = {12'h0C};
            bins rxdata = {12'h10}; bins int_en = {12'h14}; bins int_st = {12'h18}; bins id = {12'h1C};
            bins unmapped = {[12'h020:12'hFFF]} with (item[1:0] == 0);
            bins misaligned = {[0:12'hFFF]} with (item[1:0] != 0);
        }
        cp_dir:    coverpoint tr.write { bins rd = {0}; bins wr = {1}; }
        cp_slverr: coverpoint tr.slverr;
        cp_wait:   coverpoint tr.wait_cycles { bins zero = {0}; bins some = {[1:15]}; }
        x_addr_dir: cross cp_addr, cp_dir;
        x_err:      cross cp_addr, cp_slverr {
            ignore_bins legal_ok = binsof(cp_addr.unmapped) && binsof(cp_slverr) intersect {0};
            ignore_bins mis_ok   = binsof(cp_addr.misaligned) && binsof(cp_slverr) intersect {0};
        }
    endgroup

    covergroup cg_config;   // sampled on every CTRL/BAUD write
        cp_bits:   coverpoint ctrl_shadow[3:2] { bins b5 = {0}; bins b6 = {1}; bins b7 = {2}; bins b8 = {3}; }
        cp_parity: coverpoint ctrl_shadow[5:4] { bins none = {2'b00, 2'b10}; bins even = {2'b01}; bins odd = {2'b11}; }
        cp_stop:   coverpoint ctrl_shadow[6]   { bins one = {0}; bins two = {1}; }
        cp_lb:     coverpoint ctrl_shadow[7];
        cp_div:    coverpoint div_shadow {
            bins div_1 = {1}; bins fast = {[2:7]}; bins mid = {[8:31]}; bins slow = {[32:255]}; bins very_slow = {[256:$]};
        }
        x_format: cross cp_bits, cp_parity, cp_stop;
    endgroup

    covergroup cg_status;   // sampled on STATUS reads
        cp_txlvl: coverpoint tr.data[20:16] { bins empty = {0}; bins partial = {[1:15]}; bins full = {16}; }
        cp_rxlvl: coverpoint tr.data[28:24] { bins empty = {0}; bins partial = {[1:15]}; bins full = {16}; }
        cp_fe:    coverpoint tr.data[8];
        cp_pe:    coverpoint tr.data[9];
        cp_ov:    coverpoint tr.data[10];
        cp_txovf: coverpoint tr.data[11];
        cp_busy:  coverpoint tr.data[4];
    endgroup

    covergroup cg_frame;    // sampled per decoded serial frame
        cp_dir:  coverpoint fr_is_tx { bins rx = {0}; bins tx = {1}; }
        cp_data: coverpoint fr.data { bins zero = {8'h00}; bins ones = {8'hFF}; bins alt = {8'h55, 8'hAA}; bins other = default; }
        cp_fe:   coverpoint fr.frame_err;
        cp_pe:   coverpoint fr.parity_err;
        x_err:   cross cp_dir, cp_fe, cp_pe;
    endgroup

    function new(string name, uvm_component parent);
        super.new(name, parent);
        cg_reg_access = new(); cg_config = new(); cg_status = new(); cg_frame = new();
    endfunction
    function void write(apb_seq_item t);
        tr = t;
        cg_reg_access.sample();
        if (t.write && !t.slverr && t.addr == 12'h00) begin ctrl_shadow = t.data; cg_config.sample(); end
        if (t.write && !t.slverr && t.addr == 12'h08) begin div_shadow  = t.data[15:0]; cg_config.sample(); end
        if (!t.write && t.addr == 12'h04) cg_status.sample();
    endfunction
    function void write_frame(uart_seq_item f, bit is_tx);
        fr = f; fr_is_tx = is_tx; cg_frame.sample();
    endfunction
    function void report_phase(uvm_phase phase);
        `uvm_info("COV", $sformatf("functional coverage: reg_access=%0.1f%% config=%0.1f%% status=%0.1f%% frame=%0.1f%%",
                  cg_reg_access.get_inst_coverage(), cg_config.get_inst_coverage(),
                  cg_status.get_inst_coverage(), cg_frame.get_inst_coverage()), UVM_LOW)
    endfunction
endclass

// forwards serial frames to the coverage collector
class uart_frame_cov_fwd extends uvm_subscriber #(uart_seq_item);
    `uvm_component_utils(uart_frame_cov_fwd)
    uart_coverage cov;
    bit           is_tx;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void write(uart_seq_item t); cov.write_frame(t, is_tx); endfunction
endclass
