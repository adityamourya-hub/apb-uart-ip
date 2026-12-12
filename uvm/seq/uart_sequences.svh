// -----------------------------------------------------------------------------
// uart_sequences.svh -- Agent-level and virtual sequences.
// -----------------------------------------------------------------------------
class apb_rw_seq extends uvm_sequence #(apb_seq_item);     // one raw APB transfer
    `uvm_object_utils(apb_rw_seq)
    bit        write;
    bit [11:0] addr;
    bit [31:0] data;
    bit        slverr;
    function new(string name = "apb_rw_seq"); super.new(name); endfunction
    task body();
        req = apb_seq_item::type_id::create("req");
        start_item(req);
        req.c_aligned.constraint_mode(0); req.c_mapped.constraint_mode(0);
        if (!req.randomize() with { write == local::write; addr == local::addr; data == local::data; })
            `uvm_fatal("RAND", "apb item")
        finish_item(req);
        data = req.data; slverr = req.slverr;
    endtask
endclass

class uart_frames_seq extends uvm_sequence #(uart_seq_item);
    `uvm_object_utils(uart_frames_seq)
    int unsigned n = 4;
    bit          bad_parity, bad_stop, glitch;
    int          skew = 0;
    function new(string name = "uart_frames_seq"); super.new(name); endfunction
    task body();
        for (int i = 0; i < n; i++) begin
            req = uart_seq_item::type_id::create("req");
            start_item(req);
            if (!req.randomize() with {
                    bad_parity == local::bad_parity; bad_stop == local::bad_stop;
                    glitch_before == local::glitch; skew_pct == local::skew; })
                `uvm_fatal("RAND", "uart item")
            finish_item(req);
        end
    endtask
endclass

// Base virtual sequence: register helpers that keep cfg/scoreboard in sync.
class uart_base_vseq extends uvm_sequence;
    `uvm_object_utils(uart_base_vseq)
    `uvm_declare_p_sequencer(uart_vsequencer)
    function new(string name = "uart_base_vseq"); super.new(name); endfunction

    task apb(bit write, bit [11:0] addr, inout bit [31:0] data, output bit slverr);
        apb_rw_seq s = apb_rw_seq::type_id::create("s");
        s.write = write; s.addr = addr; s.data = data;
        s.start(p_sequencer.apb_sqr);
        data = s.data; slverr = s.slverr;
    endtask
    task wr(bit [11:0] addr, bit [31:0] data, bit expect_err = 0);
        bit e; bit [31:0] d = data;
        apb(1, addr, d, e);
        if (e !== expect_err) `uvm_error("VSEQ", $sformatf("write 0x%03h: PSLVERR=%0b expected %0b", addr, e, expect_err))
    endtask
    task rd(bit [11:0] addr, output bit [31:0] data, input bit expect_err = 0);
        bit e; data = 0;
        apb(0, addr, data, e);
        if (e !== expect_err) `uvm_error("VSEQ", $sformatf("read 0x%03h: PSLVERR=%0b expected %0b", addr, e, expect_err))
    endtask
    task configure(int unsigned div, int unsigned nbits = 8, bit par_en = 0, bit par_odd = 0,
                   bit stop2 = 0, bit lb = 0, bit tx_en = 1, bit rx_en = 1);
        uart_env_cfg c = p_sequencer.cfg;
        c.div = div; c.nbits = nbits; c.parity_en = par_en; c.parity_odd = par_odd;
        c.stop2 = stop2; c.loopback = lb;
        wr(12'h08, div);
        wr(12'h00, c.ctrl_word(tx_en, rx_en));
    endtask
    task send_tx(bit [7:0] b, bit expect_err = 0);
        wr(12'h0C, b, expect_err);
        if (p_sequencer.cfg.loopback && !expect_err) p_sequencer.sb.loopback_byte(b);
    endtask
    task wait_status(int bitpos, bit value, int max_polls = 100000);
        bit [31:0] s;
        for (int i = 0; i < max_polls; i++) begin
            rd(12'h04, s);
            if (s[bitpos] == value) return;
        end
        `uvm_error("VSEQ", $sformatf("timeout waiting for STATUS[%0d]==%0b", bitpos, value))
    endtask
    task wait_rx_level(int n);
        bit [31:0] s;
        for (int i = 0; i < 100000; i++) begin rd(12'h04, s); if (s[28:24] >= n) return; end
        `uvm_error("VSEQ", $sformatf("timeout waiting for %0d RX bytes", n))
    endtask
    task wait_tx_done();
        wait_status(1, 1'b1);             // TX FIFO empty
        wait_status(4, 1'b0);             // transmitter idle
        repeat (p_sequencer.cfg.bit_clocks()) @(posedge p_sequencer.uvif.clk);
    endtask
    task drain_rx(int n);                 // reads are checked by the scoreboard
        bit [31:0] d;
        for (int i = 0; i < n; i++) rd(12'h10, d);
    endtask
    task rx_frames(int n, bit bad_parity = 0, bit bad_stop = 0, int skew = 0, bit glitch = 0);
        uart_frames_seq s = uart_frames_seq::type_id::create("s");
        s.n = n; s.bad_parity = bad_parity; s.bad_stop = bad_stop; s.skew = skew; s.glitch = glitch;
        s.start(p_sequencer.uart_sqr);
    endtask
    task clear_errors(); wr(12'h04, 32'hF00); endtask
endclass

// ---------------------------------------------------------------- test vseqs
class reset_vseq extends uart_base_vseq;              // T1
    `uvm_object_utils(reset_vseq)
    function new(string name = "reset_vseq"); super.new(name); endfunction
    task body();
        uvm_status_e st;
        uvm_reg_hw_reset_seq rs = uvm_reg_hw_reset_seq::type_id::create("rs");
        rs.model = p_sequencer.regs;
        rs.start(null);                                 // every register == documented reset value
        p_sequencer.regs.id.mirror(st, UVM_CHECK);
    endtask
endclass

class reg_rw_vseq extends uart_base_vseq;             // T2
    `uvm_object_utils(reg_rw_vseq)
    function new(string name = "reg_rw_vseq"); super.new(name); endfunction
    task body();
        bit [31:0] d;
        uvm_reg_bit_bash_seq bb = uvm_reg_bit_bash_seq::type_id::create("bb");
        bb.model = p_sequencer.regs; bb.start(null);    // front-door walk of every bit of BAUD_DIV / INT_EN
        wr(12'h00, 32'h0000_00F3); rd(12'h00, d);       // CTRL fields (self-clearing bits excluded)
        if (d != 32'h0000_00F3) `uvm_error("REG", $sformatf("CTRL readback %08h", d))
        wr(12'h020, 32'h1, 1); rd(12'h020, d, 1);       // unmapped
        wr(12'h006, 32'h1, 1);                          // misaligned
        wr(12'h01C, 32'h0, 1); wr(12'h010, 32'h0, 1); wr(12'h018, 32'h0, 1);   // read-only
        rd(12'h01C, d); if (d != 32'h55A7_0100) `uvm_error("REG", "ID corrupted")
        wr(12'h00, 32'h0000_000C);
    endtask
endclass

class tx_vseq extends uart_base_vseq;                 // T3
    `uvm_object_utils(tx_vseq)
    function new(string name = "tx_vseq"); super.new(name); endfunction
    task body();
        configure(4);
        for (int i = 0; i < 12; i++) send_tx($urandom);
        send_tx(8'h00); send_tx(8'hFF);
        wait_tx_done();
    endtask
endclass

class rx_vseq extends uart_base_vseq;                 // T4
    `uvm_object_utils(rx_vseq)
    function new(string name = "rx_vseq"); super.new(name); endfunction
    task body();
        configure(4, 8, 0, 0, 0, 0, 0, 1);
        rx_frames(12);
        wait_rx_level(12);
        drain_rx(13);                                   // 13th read: empty (valid=0)
    endtask
endclass

class loopback_vseq extends uart_base_vseq;           // T5
    `uvm_object_utils(loopback_vseq)
    function new(string name = "loopback_vseq"); super.new(name); endfunction
    task body();
        configure(2, 8, 0, 0, 0, 1);
        for (int i = 0; i < 10; i++) send_tx($urandom);
        wait_rx_level(10);
        drain_rx(10);
        configure(2, 8, 0, 0, 0, 0);
    endtask
endclass

class b2b_vseq extends uart_base_vseq;                // T6
    `uvm_object_utils(b2b_vseq)
    function new(string name = "b2b_vseq"); super.new(name); endfunction
    task body();
        configure(3, 8, 0, 0, 0, 0, 0, 0);              // TX disabled: fill the FIFO first
        for (int i = 0; i < 16; i++) send_tx($urandom);
        configure(3, 8, 0, 0, 0, 0, 1, 0);              // release: 16 frames back-to-back
        wait_tx_done();
    endtask
endclass

class stop_err_vseq extends uart_base_vseq;           // T7
    `uvm_object_utils(stop_err_vseq)
    function new(string name = "stop_err_vseq"); super.new(name); endfunction
    task body();
        bit [31:0] s;
        configure(4, 8, 0, 0, 0, 0, 0, 1);
        rx_frames(2, 0, 1);                             // invalid stop bits
        rx_frames(2);                                   // receiver must recover
        wait_rx_level(4);
        rd(12'h04, s);                                  // scoreboard checks FRAME_ERR sticky
        drain_rx(4);
        clear_errors(); rd(12'h04, s);
    endtask
endclass

class rx_sync_vseq extends uart_base_vseq;            // T8
    `uvm_object_utils(rx_sync_vseq)
    function new(string name = "rx_sync_vseq"); super.new(name); endfunction
    task body();
        configure(8, 8, 0, 0, 0, 0, 0, 1);
        rx_frames(3, 0, 0, 0, 1);                       // glitch before each frame -> rejected
        rx_frames(3, 0, 0, 3);                          // +3 % baud error
        rx_frames(3, 0, 0, -3);                         // -3 % baud error
        wait_rx_level(9);
        drain_rx(9);
    endtask
endclass

class fifo_boundary_vseq extends uart_base_vseq;      // T9
    `uvm_object_utils(fifo_boundary_vseq)
    function new(string name = "fifo_boundary_vseq"); super.new(name); endfunction
    task body();
        bit [31:0] s;
        configure(2, 8, 0, 0, 0, 0, 0, 0);
        for (int i = 0; i < 16; i++) send_tx(i);
        send_tx(8'hEE, 1);                              // 17th write -> PSLVERR (overflow)
        rd(12'h04, s);
        wr(12'h00, 32'h100 | p_sequencer.cfg.ctrl_word(0, 0));   // TX_FIFO_CLR
        clear_errors();
        configure(2, 8, 0, 0, 0, 0, 0, 1);
        rx_frames(17);                                  // one more than the FIFO holds
        wait_rx_level(16);
        repeat (2 * p_sequencer.cfg.frame_clocks()) @(posedge p_sequencer.uvif.clk);
        rd(12'h04, s);                                  // RX full + RX_OVERRUN (scoreboard model)
        drain_rx(17);
        clear_errors();
    endtask
endclass

class error_vseq extends uart_base_vseq;              // T10
    `uvm_object_utils(error_vseq)
    function new(string name = "error_vseq"); super.new(name); endfunction
    task body();
        bit [31:0] s;
        configure(4, 8, 1, 0, 0, 0, 0, 1);              // even parity
        rx_frames(2, 1); rx_frames(2);
        configure(4, 8, 1, 1, 0, 0, 0, 1);              // odd parity
        rx_frames(2, 1); rx_frames(1, 0, 1);            // parity error, then framing error
        wait_rx_level(7);
        rd(12'h04, s);
        drain_rx(7);
        wr(12'h14, 32'h4);                              // ERROR interrupt
        repeat (4) @(posedge p_sequencer.uvif.clk);
        if (p_sequencer.uvif.irq !== 1'b1) `uvm_error("IRQ", "irq not asserted for sticky error")
        clear_errors();
        repeat (4) @(posedge p_sequencer.uvif.clk);
        if (p_sequencer.uvif.irq !== 1'b0) `uvm_error("IRQ", "irq not cleared after W1C")
        wr(12'h14, 32'h0);
    endtask
endclass

class baud_vseq extends uart_base_vseq;               // T11
    `uvm_object_utils(baud_vseq)
    function new(string name = "baud_vseq"); super.new(name); endfunction
    task body();
        int unsigned divs [] = '{1, 3, 7, 27, 54, 300};
        foreach (divs[k]) begin
            for (int fmt = 0; fmt < 4; fmt++) begin
                int unsigned nb = 8 - fmt;
                configure(divs[k], nb, fmt[0], fmt[1], (fmt == 2), 0, 1, 1);
                send_tx($urandom); send_tx($urandom);
                rx_frames(2);
                wait_tx_done();
                wait_rx_level(2);
                drain_rx(2);
                if (divs[k] >= 54) break;               // keep slow configurations short
            end
        end
    endtask
endclass
