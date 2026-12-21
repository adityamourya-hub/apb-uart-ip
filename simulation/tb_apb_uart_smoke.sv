// -----------------------------------------------------------------------------
// tb_apb_uart_smoke.sv -- plain self-checking testbench for apb_uart (no UVM;
// runs on Icarus Verilog 12 / Verilator 5). The UVM environment in uvm/ needs a
// commercial simulator. Covers the same 11 test intents:
//   T1 reset values             T2 APB register R/W + PSLVERR + setup/access
//   T3 UART TX (frame + timing) T4 UART RX           T5 internal loopback
//   T6 back-to-back TX          T7 invalid stop bit  T8 RX synchronisation
//   T9 FIFO boundaries          T10 error conditions T11 baud/format matrix
// Compile with -DWAIT_STATES=n to run the whole suite with APB wait states,
// or with -DGLS against the synthesized SKY130 netlist + cell models.
// -----------------------------------------------------------------------------
`timescale 1ns/1ps
`ifndef WAIT_STATES
`define WAIT_STATES 0
`endif
module tb_apb_uart_smoke;
    localparam real TCLK = 20.0;                       // 50 MHz PCLK
    localparam int  WS   = `WAIT_STATES;

    logic PCLK = 0, PRESETn = 0;
    always #(TCLK/2) PCLK = ~PCLK;
    logic        PSEL = 0, PENABLE = 0, PWRITE = 0;
    logic [11:0] PADDR = 0;
    logic [31:0] PWDATA = 0;
    wire  [31:0] PRDATA;
    wire         PREADY, PSLVERR, txd, irq;
    logic        rxd = 1'b1;

`ifdef GLS
    // gate-level simulation: synthesized SKY130 netlist (parameters fixed at synthesis)
    apb_uart dut (
`else
    apb_uart #(.CLK_HZ(50_000_000), .BAUD(115_200), .FIFO_AW(4), .WAIT_STATES(WS)) dut (
`endif
        .PCLK(PCLK), .PRESETn(PRESETn), .PSEL(PSEL), .PENABLE(PENABLE), .PWRITE(PWRITE),
        .PADDR(PADDR), .PWDATA(PWDATA), .PRDATA(PRDATA), .PREADY(PREADY), .PSLVERR(PSLVERR),
        .rxd(rxd), .txd(txd), .irq(irq));

    localparam logic [11:0] CTRL = 12'h00, STATUS = 12'h04, BAUD = 12'h08, TXDATA = 12'h0C,
                            RXDATA = 12'h10, INT_EN = 12'h14, INT_ST = 12'h18, ID = 12'h1C;

    int errors = 0, checks = 0, test_err [1:11];
    int vcd_test = -1;
    int cur = 0;
    string tname [1:11];
    task automatic check(input bit cond, input string msg, input bit implicit = 0);
        if (!implicit) checks++;
        if (!cond) begin
            errors++; test_err[cur]++; $display("FAIL [T%0d %s] t=%0t %s", cur, tname[cur], $time, msg);
            if ($test$plusargs("fail_fast")) $fatal(1, "check failed");
        end
    endtask

    // ------------------------------------------------------------ APB BFM
    task automatic apb_write(input logic [11:0] a, input logic [31:0] d, output logic err);
        @(posedge PCLK); #1;
        PSEL = 1; PENABLE = 0; PWRITE = 1; PADDR = a; PWDATA = d;     // setup phase
        @(posedge PCLK); #1; PENABLE = 1;                             // access phase
        @(posedge PCLK); while (!PREADY) @(posedge PCLK);
        err = PSLVERR;
        #1; PSEL = 0; PENABLE = 0; PWRITE = 0;
    endtask
    task automatic apb_read(input logic [11:0] a, output logic [31:0] d, output logic err);
        @(posedge PCLK); #1;
        PSEL = 1; PENABLE = 0; PWRITE = 0; PADDR = a;
        @(posedge PCLK); #1; PENABLE = 1;
        @(posedge PCLK); while (!PREADY) @(posedge PCLK);
        d = PRDATA; err = PSLVERR;
        #1; PSEL = 0; PENABLE = 0;
    endtask
    task automatic wr(input logic [11:0] a, input logic [31:0] d);
        logic e; apb_write(a, d, e); check(!e, $sformatf("unexpected PSLVERR on write 0x%03h", a), 1);
    endtask
    task automatic rd(input logic [11:0] a, output logic [31:0] d);
        logic e; apb_read(a, d, e); check(!e, $sformatf("unexpected PSLVERR on read 0x%03h", a), 1);
    endtask
    task automatic expect_rd(input logic [11:0] a, input logic [31:0] exp, input logic [31:0] mask, input string what);
        logic [31:0] d; rd(a, d);
        check((d & mask) == (exp & mask), $sformatf("%s: read 0x%08h expected 0x%08h (mask %08h)", what, d, exp, mask));
    endtask

    // --------------------------------------------------- UART line config
    real bit_ns = 16 * 4 * TCLK;      // DIV = 4 by default in most tests
    int  nbits = 8; bit par_en = 0, par_odd = 0, stop2 = 0;
    function automatic logic [31:0] ctrl_word(bit tx, bit rx, bit lb);
        return {22'd0, 2'b00, lb, stop2, par_odd, par_en, 2'(nbits - 5), rx, tx};
    endfunction
    task automatic set_baud(input int div);
        wr(BAUD, div); bit_ns = 16.0 * div * TCLK;
    endtask

    // ------------------------------------------------- serial RX driver
    task automatic uart_drive(input logic [7:0] data, input bit bad_parity = 0, input bit bad_stop = 0,
                              input real skew = 1.0);
        real b; logic p;
        b = bit_ns * skew;
        p = ^(data & 8'((1 << nbits) - 1)) ^ par_odd ^ bad_parity;
        rxd = 0; #(b);
        for (int i = 0; i < nbits; i++) begin rxd = data[i]; #(b); end
        if (par_en) begin rxd = p; #(b); end
        rxd = bad_stop ? 1'b0 : 1'b1; #(b);
        if (stop2) begin rxd = 1'b1; #(b); end
        rxd = 1'b1;
    endtask

    // ------------------------------------------------ TX line monitor
    logic [7:0] mon_d [0:255]; bit mon_fe [0:255]; bit mon_pe [0:255];
    int mon_n = 0;
    bit mon_on = 1, mon_busy = 0, mon_abort = 0;
    // A reset in the middle of a frame aborts the decode in progress (checked at
    // every bit sample), so no stale frame is ever recorded.
    always @(negedge PRESETn) mon_abort = 1;
    always begin : mon_proc
        logic [7:0] d; logic p, s;
        @(negedge txd);
        if (mon_on && PRESETn) begin
            mon_busy = 1; mon_abort = 0;
            #(bit_ns / 2.0);
            if (txd == 1'b0 && !mon_abort) begin
                d = 0;
                for (int i = 0; i < nbits; i++) begin #(bit_ns); d[i] = txd; end
                p = 0;
                if (par_en) begin #(bit_ns); p = txd; end
                #(bit_ns); s = txd;
                if (!mon_abort) begin
                    mon_d[mon_n % 256]  = d;
                    mon_fe[mon_n % 256] = !s;
                    mon_pe[mon_n % 256] = par_en && ((^d ^ p) != par_odd);
                    mon_n++;
                end
            end
            mon_busy = 0;
        end
    end
    task automatic wait_tx_idle();
        logic [31:0] st;
        int guard = 0;
        do begin rd(STATUS, st); guard++; end while ((!st[1] || st[4]) && guard < 200000);
        #(bit_ns);
    endtask
    task automatic wait_rx_count(input int n);
        logic [31:0] st; int guard = 0;
        do begin rd(STATUS, st); guard++; end while (st[28:24] < n && guard < 200000);
    endtask
    task automatic clear_all();
        wr(CTRL, 32'h300 | ctrl_word(0, 0, 0));          // disable + clear both FIFOs
        wr(STATUS, 32'hF00);                              // W1C all sticky errors
        wait (!mon_busy);
        mon_n = 0;
    endtask

    // ================================================================ tests
    logic [31:0] d; logic e;
    int base, t0, t1, w;
    int divs [0:4];
    logic [7:0] exp_b;
    initial begin
        tname[1] = "reset"; tname[2] = "apb_register_rw"; tname[3] = "uart_tx"; tname[4] = "uart_rx";
        tname[5] = "loopback"; tname[6] = "back_to_back_tx"; tname[7] = "invalid_stop_bit";
        tname[8] = "rx_synchronisation"; tname[9] = "fifo_boundaries"; tname[10] = "error_conditions";
        tname[11] = "baud_format_matrix";
        foreach (test_err[k]) test_err[k] = 0;
        if ($test$plusargs("vcd")) begin $dumpfile("tb_apb_uart_smoke.vcd"); $dumpvars(0, tb_apb_uart_smoke); end
        if ($value$plusargs("VCD_TEST=%d", vcd_test)) begin     // figure generation
            $dumpfile("simulation/uart_test.vcd"); $dumpvars(1, tb_apb_uart_smoke); $dumpvars(1, dut);
`ifndef GLS
            $dumpvars(1, dut.u_tx); $dumpvars(1, dut.u_rx);   // RTL hierarchy only (netlist is flat)
`endif
            $dumpoff;
        end
        $display("tb_apb_uart_smoke: PCLK=50MHz WAIT_STATES=%0d", WS);

        // ---------------------------------------------------------- T1
        cur = 1; if (cur == vcd_test) $dumpon; else if (cur == vcd_test + 1) $dumpoff;
        #(3*TCLK);
        check(txd === 1'b1 && irq === 1'b0, "outputs during reset: txd idle high, irq low");
        PRESETn = 1;
        expect_rd(CTRL,   32'h0000_000C, 32'hFFFF_FFFF, "CTRL reset (8-N-1, disabled)");
        expect_rd(STATUS, 32'h0000_002A, 32'hFFFF_FFFF, "STATUS reset (tx_empty, rx_empty, tx_ready)");
        expect_rd(BAUD,   32'd27,        32'hFFFF_FFFF, "BAUD_DIV reset = round(50e6/(16*115200))");
        expect_rd(INT_EN, 32'd0,         32'hFFFF_FFFF, "INT_EN reset");
        expect_rd(INT_ST, 32'h2,         32'hFFFF_FFFF, "INT_STATUS reset (tx_empty)");
        expect_rd(ID,     32'h55A7_0100, 32'hFFFF_FFFF, "ID");
        expect_rd(RXDATA, 32'd0,         32'hFFFF_FFFF, "RXDATA empty reads 0 / valid=0");
        // reset in the middle of activity
        wr(CTRL, ctrl_word(1, 1, 0)); wr(TXDATA, 8'hA5); wr(TXDATA, 8'h5A);
        #(bit_ns * 3);
        PRESETn = 0; #(2*TCLK);
        check(txd === 1'b1, "txd forced idle by asynchronous reset");
        PRESETn = 1;
        expect_rd(STATUS, 32'h0000_002A, 32'hFFFF_FFFF, "STATUS after mid-frame reset (FIFOs empty)");
        expect_rd(CTRL,   32'h0000_000C, 32'hFFFF_FFFF, "CTRL after mid-frame reset");

        // ---------------------------------------------------------- T2
        cur = 2; if (cur == vcd_test) $dumpon; else if (cur == vcd_test + 1) $dumpoff;
        wr(CTRL, 32'h0000_00F3); expect_rd(CTRL, 32'h0000_00F3, 32'hFFFF_FFFF, "CTRL rw all fields");
        wr(CTRL, 32'h0000_030C); expect_rd(CTRL, 32'h0000_000C, 32'hFFFF_FFFF, "CTRL FIFO-clear bits read 0");
        wr(BAUD, 32'hDEAD_BEEF); expect_rd(BAUD, 32'h0000_BEEF, 32'hFFFF_FFFF, "BAUD_DIV holds 16 bits");
        wr(INT_EN, 32'hFFFF_FFFF); expect_rd(INT_EN, 32'h7, 32'hFFFF_FFFF, "INT_EN holds 3 bits");
        wr(INT_EN, 0); wr(BAUD, 4);
        expect_rd(TXDATA, 32'd0, 32'hFFFF_FFFF, "TXDATA reads 0");
        apb_read(12'h020, d, e);  check(e === 1'b1 && d == 0, "unmapped read -> PSLVERR, PRDATA=0");
        apb_write(12'h3FC, 1, e); check(e === 1'b1, "unmapped write (upper address) -> PSLVERR");
        apb_read(12'h006, d, e);  check(e === 1'b1, "misaligned address -> PSLVERR");
        apb_write(ID, 0, e);      check(e === 1'b1, "write to read-only ID -> PSLVERR");
        apb_write(RXDATA, 0, e);  check(e === 1'b1, "write to read-only RXDATA -> PSLVERR");
        expect_rd(ID, 32'h55A7_0100, 32'hFFFF_FFFF, "ID unchanged after illegal write");
        // the SETUP phase alone must not have side effects (protocol-legal: one
        // SETUP cycle, register sampled before the ACCESS phase completes)
        @(posedge PCLK); #1; PSEL = 1; PENABLE = 0; PWRITE = 1; PADDR = INT_EN; PWDATA = 32'h7;
        @(posedge PCLK); #1;
`ifndef GLS
        check(dut.int_en == 3'd0, "no register update after the APB SETUP cycle");
`endif
        PENABLE = 1;
        @(posedge PCLK);                                   // PREADY sampled AT the clock edge
        while (!PREADY) begin
            #1;
`ifndef GLS
            check(dut.int_en == 3'd0, "no register update while PREADY is low");
`endif
            @(posedge PCLK);
        end
        #1; PSEL = 0; PENABLE = 0;
`ifndef GLS
        check(dut.int_en == 3'd7, "register updated in the completing ACCESS cycle");
`else
        expect_rd(INT_EN, 32'h7, 32'hFFFF_FFFF, "register updated in the completing ACCESS cycle");
`endif
        wr(INT_EN, 0);
        if (WS > 0) begin
            w = 0;
            @(posedge PCLK); #1; PSEL = 1; PENABLE = 0; PWRITE = 0; PADDR = ID;
            @(posedge PCLK); #1; PENABLE = 1;
            @(posedge PCLK); while (!PREADY) begin w++; @(posedge PCLK); end
            check(w == WS, $sformatf("PREADY held low for %0d wait states (got %0d)", WS, w));
            #1; PSEL = 0; PENABLE = 0;
        end

        // ---------------------------------------------------------- T3
        cur = 3; if (cur == vcd_test) $dumpon; else if (cur == vcd_test + 1) $dumpoff;
        clear_all(); set_baud(4);
        wr(CTRL, ctrl_word(1, 0, 0));
        wr(TXDATA, 8'h00);
        @(negedge txd); t0 = $time; @(posedge txd); t1 = $time;
        check((t1 - t0) > 9 * bit_ns - TCLK * 5 && (t1 - t0) < 9 * bit_ns + TCLK * 5,
              $sformatf("0x00 frame low time %0d ns, expected 9 bit times = %0.0f ns", t1 - t0, 9 * bit_ns));
        for (int i = 0; i < 6; i++) wr(TXDATA, 8'h31 + i * 37);
        wait_tx_idle();
        check(mon_n == 7, $sformatf("TX frames observed %0d expected 7", mon_n));
        check(mon_d[0] == 8'h00, $sformatf("TX byte 0 = %02h (fe=%0d)", mon_d[0], mon_fe[0]));
        for (int i = 0; i < 6; i++)
            check(mon_d[i+1] == 8'(8'h31 + i * 37) && !mon_fe[i+1],
                  $sformatf("TX byte %0d = %02h expected %02h", i + 1, mon_d[i+1], 8'(8'h31 + i * 37)));

        // ---------------------------------------------------------- T4
        cur = 4; if (cur == vcd_test) $dumpon; else if (cur == vcd_test + 1) $dumpoff;
        clear_all(); set_baud(4);
        wr(CTRL, ctrl_word(0, 1, 0));
        for (int i = 0; i < 8; i++) uart_drive(8'hC3 ^ (i * 29));
        wait_rx_count(8);
        for (int i = 0; i < 8; i++) begin
            rd(RXDATA, d);
            check(d[31] && d[7:0] == 8'(8'hC3 ^ (i * 29)) && d[9:8] == 0,
                  $sformatf("RX byte %0d got %08h expected %02h", i, d, 8'(8'hC3 ^ (i * 29))));
        end
        expect_rd(RXDATA, 0, 32'h8000_0000, "RX FIFO empty after reading all bytes");

        // ---------------------------------------------------------- T5
        cur = 5; if (cur == vcd_test) $dumpon; else if (cur == vcd_test + 1) $dumpoff;
        clear_all(); set_baud(2);
        wr(CTRL, ctrl_word(1, 1, 1));
        for (int i = 0; i < 12; i++) wr(TXDATA, 8'(i * 21 + 7));
        wait_rx_count(12);
        check(txd === 1'b1, "external txd held idle during internal loopback");
        for (int i = 0; i < 12; i++) begin
            rd(RXDATA, d);
            check(d[31] && d[7:0] == 8'(i * 21 + 7), $sformatf("loopback byte %0d got %02h", i, d[7:0]));
        end

        // ---------------------------------------------------------- T6
        cur = 6; if (cur == vcd_test) $dumpon; else if (cur == vcd_test + 1) $dumpoff;
        clear_all(); set_baud(3);
        wr(CTRL, ctrl_word(0, 0, 0));
        for (int i = 0; i < 16; i++) wr(TXDATA, 8'(255 - i * 13));
        expect_rd(STATUS, 32'h0010_0001, 32'h001F_0001, "TX FIFO full with 16 entries");
        wr(CTRL, ctrl_word(1, 0, 0));
        @(negedge txd); t0 = $time;
        wait_tx_idle();
        check(mon_n == 16, $sformatf("back-to-back frames %0d expected 16", mon_n));
        for (int i = 0; i < 16; i++) check(mon_d[i] == 8'(255 - i * 13), $sformatf("b2b byte %0d", i));
        // 16 frames x 10 bits with no idle gap between frames (+ final settling)
        check(($time - t0) < 16 * 10 * bit_ns + 3 * bit_ns + 200 * TCLK, "frames transmitted back-to-back (no gaps)");

        // ---------------------------------------------------------- T7
        cur = 7; if (cur == vcd_test) $dumpon; else if (cur == vcd_test + 1) $dumpoff;
        clear_all(); set_baud(4);
        wr(CTRL, ctrl_word(0, 1, 0));
        uart_drive(8'h96, 0, 1);                               // stop bit = 0
        #(bit_ns * 3);                                         // line returns idle
        uart_drive(8'h69);                                     // next frame must be clean
        wait_rx_count(2);
        rd(RXDATA, d); check(d[31] && d[7:0] == 8'h96 && d[8] && !d[9], $sformatf("frame_err flagged with data (%08h)", d));
        rd(RXDATA, d); check(d[31] && d[7:0] == 8'h69 && !d[8], "receiver recovers after framing error");
        expect_rd(STATUS, 32'h100, 32'h100, "STATUS.FRAME_ERR sticky");
        wr(STATUS, 32'h100);
        expect_rd(STATUS, 32'h000, 32'h100, "FRAME_ERR cleared by W1C");

        // ---------------------------------------------------------- T8
        cur = 8; if (cur == vcd_test) $dumpon; else if (cur == vcd_test + 1) $dumpoff;
        clear_all(); set_baud(8);
        wr(CTRL, ctrl_word(0, 1, 0));
        #(7.3);                                                // arbitrary phase vs. PCLK
        rxd = 0; #(bit_ns * 0.3); rxd = 1;                     // glitch shorter than half a bit
        #(bit_ns * 4);
        expect_rd(STATUS, 32'h0, 32'h1F00_0000, "glitch rejected as false start (no byte)");
        for (int i = 0; i < 6; i++) begin
            #(3.1 + i * 4.7);                                  // asynchronous start phase
            uart_drive(8'h3C + i, 0, 0, (i % 2) ? 1.03 : 0.97); // +/-3 % baud mismatch
        end
        wait_rx_count(6);
        for (int i = 0; i < 6; i++) begin
            rd(RXDATA, d); check(d[31] && d[7:0] == 8'(8'h3C + i) && !d[8], $sformatf("async/skewed frame %0d got %08h", i, d));
        end
`ifndef GLS
        check(dut.u_rx.sync == 2'b11, "synchronizer settled to idle");
`endif

        // ---------------------------------------------------------- T9
        cur = 9; if (cur == vcd_test) $dumpon; else if (cur == vcd_test + 1) $dumpoff;
        clear_all(); set_baud(2);
        for (int i = 0; i < 16; i++) wr(TXDATA, i);
        apb_write(TXDATA, 8'hEE, e);
        check(e === 1'b1, "17th TXDATA write while full -> PSLVERR");
        expect_rd(STATUS, 32'h0010_0801, 32'h001F_0821, "TX full (TX_READY=0), level 16, TX_OVERFLOW sticky");
        wr(CTRL, 32'h100 | ctrl_word(0, 0, 0));                // TX_FIFO_CLR
        expect_rd(STATUS, 32'h0000_0022, 32'h001F_0023, "TX FIFO cleared");
        wr(CTRL, ctrl_word(0, 1, 0));
        for (int i = 0; i < 17; i++) uart_drive(8'(i + 100));
        #(bit_ns * 2);
        expect_rd(STATUS, 32'h1000_0404, 32'h1F00_0404, "RX full, level 16, RX_OVERRUN sticky");
        for (int i = 0; i < 16; i++) begin rd(RXDATA, d); check(d[7:0] == 8'(i + 100), $sformatf("RX FIFO order %0d", i)); end
        expect_rd(RXDATA, 0, 32'h8000_0000, "17th byte was dropped (overrun)");
        uart_drive(8'h77); wait_rx_count(1);
        wr(CTRL, 32'h200 | ctrl_word(0, 1, 0));                // RX_FIFO_CLR
        expect_rd(STATUS, 32'h0000_0008, 32'h1F00_0008, "RX FIFO cleared");

        // ---------------------------------------------------------- T10
        cur = 10; if (cur == vcd_test) $dumpon; else if (cur == vcd_test + 1) $dumpoff;
        clear_all(); set_baud(4);
        par_en = 1; par_odd = 0;
        wr(CTRL, ctrl_word(0, 1, 0));
        uart_drive(8'h5B, 1, 0);                               // wrong even parity
        uart_drive(8'h5B, 0, 0);
        wait_rx_count(2);
        rd(RXDATA, d); check(d[9] && d[7:0] == 8'h5B, "parity error flagged (even)");
        rd(RXDATA, d); check(!d[9], "correct even parity accepted");
        par_odd = 1; wr(CTRL, ctrl_word(0, 1, 0));
        uart_drive(8'h0F, 1, 0); uart_drive(8'h0F, 0, 0);
        wait_rx_count(2);
        rd(RXDATA, d); check(d[9], "parity error flagged (odd)");
        rd(RXDATA, d); check(!d[9], "correct odd parity accepted");
        expect_rd(STATUS, 32'h200, 32'h200, "PARITY_ERR sticky");
        // W1C must clear ONLY the bits written as 1
        uart_drive(8'h3A, 0, 1); wait_rx_count(1); rd(RXDATA, d);   // also set FRAME_ERR
        expect_rd(STATUS, 32'h300, 32'h300, "FRAME_ERR and PARITY_ERR both set");
        wr(STATUS, 32'h100);
        expect_rd(STATUS, 32'h200, 32'h300, "W1C of FRAME_ERR leaves PARITY_ERR set");
        wr(STATUS, 32'h200);
        expect_rd(STATUS, 32'h000, 32'h300, "W1C of PARITY_ERR clears it");
        uart_drive(8'h0F, 1, 0); wait_rx_count(1); rd(RXDATA, d);   // re-arm PARITY_ERR for irq test
        wr(INT_EN, 32'h4); #(TCLK * 2);
        check(irq === 1'b1, "irq asserted for sticky error when ERROR interrupt enabled");
        wr(STATUS, 32'hF00); #(TCLK * 2);
        check(irq === 1'b0, "irq deasserted after W1C");
        wr(INT_EN, 32'h1); uart_drive(8'h11); wait_rx_count(1); #(TCLK * 2);
        check(irq === 1'b1, "irq on RX data available");
        rd(RXDATA, d); #(TCLK * 2); check(irq === 1'b0, "irq clears when RX FIFO drained");
        wr(INT_EN, 32'h2); #(TCLK * 2); check(irq === 1'b1, "irq on TX empty");
        // The final byte has left the FIFO but is still on the wire.
        wr(CTRL, ctrl_word(1, 0, 0));
        wr(TXDATA, 8'h41);
        #(bit_ns * 2);
        expect_rd(STATUS, 32'h12, 32'h12, "FIFO empty while shifting");
        expect_rd(INT_ST, 0, 2, "TX interrupt waits for frame completion");
        check(irq === 1'b0, "no early TX irq");
        wait_tx_idle();
        check(irq === 1'b1, "TX irq after stop bit");
        wr(INT_EN, 0); par_en = 0; par_odd = 0;

        // ---------------------------------------------------------- T11
        cur = 11; if (cur == vcd_test) $dumpon; else if (cur == vcd_test + 1) $dumpoff;
        begin
            divs[0] = 1; divs[1] = 3; divs[2] = 7; divs[3] = 27; divs[4] = 54;
            for (int k = 0; k < 5; k++) begin
                for (int fmt = 0; fmt < 4; fmt++) begin
                    nbits = (fmt == 0) ? 8 : (fmt == 1) ? 7 : (fmt == 2) ? 6 : 5;
                    par_en = (fmt == 1 || fmt == 3); par_odd = (fmt == 3); stop2 = (fmt == 2);
                    if (!(divs[k] > 7 && fmt > 1)) begin       // keep the sim short at slow baud
                    clear_all(); set_baud(divs[k]);
                    wr(CTRL, ctrl_word(1, 1, 1));               // loopback: TX and RX share the format
                    base = (k * 97 + fmt * 59 + 13) & 8'hFF;   // deterministic pattern per config
                    for (int i = 0; i < 3; i++) wr(TXDATA, 8'(base + i * 77));
                    wait_rx_count(3);
                    for (int i = 0; i < 3; i++) begin
                        exp_b = 8'(base + i * 77) & 8'((1 << nbits) - 1);
                        rd(RXDATA, d);
                        check(d[31] && d[7:0] == exp_b && d[9:8] == 0,
                              $sformatf("DIV=%0d %0d%s%0d byte %0d got %08h exp %02h", divs[k], nbits,
                                        par_en ? (par_odd ? "O" : "E") : "N", stop2 ? 2 : 1, i, d, exp_b));
                    end
                    end
                end
            end
            nbits = 8; par_en = 0; par_odd = 0; stop2 = 0;
            // frame length on the external line for 8N2 / 7E1: start-to-start of
            // back-to-back frames must be (1 + data + parity + stop) bit times
            for (int f = 0; f < 2; f++) begin
                nbits = f ? 7 : 8; par_en = f; par_odd = 0; stop2 = !f;
                clear_all(); set_baud(3); wr(CTRL, ctrl_word(0, 0, 0));
                wr(TXDATA, 8'h00); wr(TXDATA, 8'h00);           // one low run per frame: start..data(..parity)
                wr(CTRL, ctrl_word(1, 0, 0));
                @(negedge txd); t0 = $time; @(posedge txd); @(negedge txd); t1 = $time;
                check((t1 - t0) > (1 + nbits + par_en + 1 + stop2) * bit_ns - 2 * TCLK &&
                      (t1 - t0) < (1 + nbits + par_en + 1 + stop2) * bit_ns + 2 * TCLK,
                      $sformatf("%0d%s%0d frame period %0d ns, expected %0.0f ns", nbits, par_en ? "E" : "N",
                                stop2 ? 2 : 1, t1 - t0, (1 + nbits + par_en + 1 + stop2) * bit_ns));
                wait_tx_idle();
            end
            nbits = 8; par_en = 0; par_odd = 0; stop2 = 0;
            // real 115200 baud external TX frame check
            clear_all(); set_baud(27); wr(CTRL, ctrl_word(1, 0, 0)); wr(TXDATA, 8'hA7); wait_tx_idle();
            check(mon_n == 1 && mon_d[0] == 8'hA7, "115200-baud TX frame decoded");
        end

        // ---------------------------------------------------------- report
        $display("---------------------------------------------------------------");
        $display(" tb_apb_uart_smoke report (WAIT_STATES=%0d)", WS);
        for (int k = 1; k <= 11; k++)
            $display("  [%s] T%0d %s", test_err[k] == 0 ? "PASS" : "FAIL", k, tname[k]);
        $display("  explicit checks=%0d errors=%0d (every APB access is also checked for PSLVERR)", checks, errors);
        if (errors == 0) $display("TEST tb_apb_uart_smoke (WS=%0d): PASS", WS);
        else             $fatal(1, "TEST tb_apb_uart_smoke (WS=%0d): FAIL", WS);
        $finish;
    end
    initial begin #100_000_000; $fatal(1, "TEST tb_apb_uart_smoke: FAIL (timeout in T%0d)", cur); $finish; end
endmodule
