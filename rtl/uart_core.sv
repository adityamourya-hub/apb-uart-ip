// -----------------------------------------------------------------------------
// uart_core.sv -- the pieces uart_tx/uart_rx are built from. Plain synthesizable
// Verilog, no FPGA or ASIC assumptions.
//
//   uart_baud_gen  16x oversampling tick:  baud = f_clk / (16 * DIV)
//   uart_tx        transmitter: start, 5..8 data bits (LSB first), optional
//                  even/odd parity, 1 or 2 stop bits; every bit = 16 ticks
//   uart_rx        receiver: 2-flop synchronizer on the async RXD, start-bit
//                  detect with false-start rejection, 3-sample majority vote
//                  at mid-bit, parity check, stop-bit (framing) check, and it
//                  only re-arms once the line is idle again
//   uart_fifo      synchronous FIFO (power-of-two depth) with a level output
// -----------------------------------------------------------------------------
`timescale 1ns/1ps
`default_nettype none

module uart_baud_gen (
    input  logic        clk,
    input  logic        rst_n,
    input  logic [15:0] div,          // 0 is treated as 1
    output logic        tick          // one-cycle pulse at 16 x baud
);
    logic [15:0] cnt;
    wire  [15:0] last = (div == 16'd0) ? 16'd0 : div - 16'd1;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cnt <= 16'd0; tick <= 1'b0;
        end else if (cnt >= last) begin
            cnt <= 16'd0; tick <= 1'b1;
        end else begin
            cnt <= cnt + 16'd1; tick <= 1'b0;
        end
    end
endmodule

module uart_tx (
    input  logic       clk,
    input  logic       rst_n,
    input  logic       tick,
    input  logic       enable,
    input  logic [1:0] data_bits,     // 0:5 1:6 2:7 3:8
    input  logic       parity_en,
    input  logic       parity_odd,
    input  logic       stop2,
    input  logic       in_valid,      // TX FIFO not empty
    input  logic [7:0] in_data,
    output logic       in_pop,        // pops the FIFO when a frame starts
    output logic       txd,
    output logic       busy
);
    typedef enum logic [2:0] {S_IDLE, S_START, S_DATA, S_PARITY, S_STOP} st_t;
    st_t        st;
    logic [3:0] tcnt;
    logic [2:0] bit_idx, nbits_m1;
    logic [7:0] sh;
    logic       par, par_odd_q, par_en_q, stop2_q, second_stop;
    wire        bit_end = tick && (tcnt == 4'd15);

    // A new frame starts on a tick from IDLE, or chains directly at the end of
    // the (last) stop bit when more data is waiting -> back-to-back frames have
    // no idle gap (exactly 1 + data + parity + stop bit times each).
    wire frame_done = (st == S_STOP) && bit_end && (!stop2_q || second_stop);
    wire start_now  = enable && in_valid && (((st == S_IDLE) && tick) || frame_done);
    assign in_pop = start_now;
    assign busy   = (st != S_IDLE);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            st <= S_IDLE; tcnt <= 0; bit_idx <= 0; nbits_m1 <= 3'd7; sh <= 0; par <= 0;
            par_odd_q <= 0; par_en_q <= 0; stop2_q <= 0; second_stop <= 0; txd <= 1'b1;
        end else begin
            if (tick && st != S_IDLE) tcnt <= tcnt + 4'd1;
            case (st)
                S_IDLE: txd <= 1'b1;
                S_START: if (bit_end) begin st <= S_DATA; txd <= sh[0]; end
                S_DATA: if (bit_end) begin
                    par <= par ^ sh[0];
                    if (bit_idx == nbits_m1) begin
                        if (par_en_q) begin st <= S_PARITY; txd <= par ^ sh[0] ^ par_odd_q; end
                        else          begin st <= S_STOP;   txd <= 1'b1; end
                    end else begin
                        bit_idx <= bit_idx + 3'd1; sh <= {1'b0, sh[7:1]}; txd <= sh[1];
                    end
                end
                S_PARITY: if (bit_end) begin st <= S_STOP; txd <= 1'b1; end
                S_STOP: if (bit_end) begin
                    if (stop2_q && !second_stop) second_stop <= 1'b1;
                    else st <= S_IDLE;                      // overridden below when chaining
                end
                default: st <= S_IDLE;
            endcase
            if (start_now) begin                            // load a new frame (priority)
                st <= S_START; tcnt <= 4'd0; txd <= 1'b0;
                sh <= in_data; par <= 1'b0; bit_idx <= 3'd0;
                nbits_m1 <= {1'b1, data_bits};              // 4..7 -> 5..8 bits
                par_en_q <= parity_en; par_odd_q <= parity_odd; stop2_q <= stop2;
                second_stop <= 1'b0;
            end
        end
    end
endmodule

module uart_rx (
    input  logic       clk,
    input  logic       rst_n,
    input  logic       tick,
    input  logic       enable,
    input  logic       rxd_async,     // asynchronous serial input
    input  logic [1:0] data_bits,
    input  logic       parity_en,
    input  logic       parity_odd,
    output logic       out_valid,     // one-cycle pulse per received frame
    output logic [7:0] out_data,
    output logic       out_frame_err,
    output logic       out_parity_err,
    output logic       rxd_sync       // synchronized line (observability / loopback checks)
);
    // ---- 2-flop synchronizer (reset to idle-high so no false start at reset)
    (* ASYNC_REG = "TRUE" *) logic [1:0] sync;
    always_ff @(posedge clk or negedge rst_n)
        if (!rst_n) sync <= 2'b11; else sync <= {sync[0], rxd_async};
    assign rxd_sync = sync[1];

    typedef enum logic [2:0] {R_IDLE, R_START, R_DATA, R_PARITY, R_STOP, R_WAIT_IDLE} st_t;
    st_t        st;
    logic [3:0] tcnt;
    logic [2:0] bit_idx, nbits_m1;
    logic [7:0] sh;
    logic [2:0] smp;                  // samples at ticks 7, 8, 9 of the bit
    logic       par, par_bit, par_en_q, par_odd_q;
    wire        maj = (smp[0] & smp[1]) | (smp[1] & smp[2]) | (smp[0] & smp[2]);
    // samples are captured at ticks 7,8,9 (non-blocking), so the vote is taken
    // one tick later, when all three samples are in 'smp'
    wire        decide = tick && (tcnt == 4'd10);
    wire        bit_end = tick && (tcnt == 4'd15);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            st <= R_IDLE; tcnt <= 0; bit_idx <= 0; nbits_m1 <= 3'd7; sh <= 0; smp <= 3'b111;
            par <= 0; par_bit <= 0; par_en_q <= 0; par_odd_q <= 0;
            out_valid <= 0; out_data <= 0; out_frame_err <= 0; out_parity_err <= 0;
        end else begin
            out_valid <= 1'b0;
            if (tick && st != R_IDLE && st != R_WAIT_IDLE) begin
                tcnt <= tcnt + 4'd1;
                if (tcnt >= 4'd7 && tcnt <= 4'd9) smp <= {rxd_sync, smp[2:1]};
            end
            case (st)
                R_IDLE: if (enable && tick && !rxd_sync) begin      // line low seen at a tick
                    st <= R_START; tcnt <= 4'd1;                     // this tick counts as #0
                    nbits_m1 <= {1'b1, data_bits}; par_en_q <= parity_en; par_odd_q <= parity_odd;
                    bit_idx <= 3'd0; par <= 1'b0; sh <= 8'd0;
                end
                R_START: begin
                    if (decide && maj) st <= R_IDLE;                 // glitch: false start rejected
                    else if (bit_end) st <= R_DATA;
                end
                R_DATA: begin
                    if (decide) begin
                        sh  <= {maj, sh[7:1]};
                        par <= par ^ maj;
                    end
                    if (bit_end) begin
                        if (bit_idx == nbits_m1) st <= par_en_q ? R_PARITY : R_STOP;
                        else bit_idx <= bit_idx + 3'd1;
                    end
                end
                R_PARITY: begin
                    if (decide) par_bit <= maj;
                    if (bit_end) st <= R_STOP;
                end
                R_STOP: if (decide) begin                           // first stop bit only
                    out_valid      <= 1'b1;
                    out_data       <= sh >> (3'd7 - nbits_m1);       // right-align 5..8 bits
                    out_frame_err  <= !maj;
                    out_parity_err <= par_en_q && ((par ^ par_bit) != par_odd_q);
                    st             <= maj ? R_IDLE : R_WAIT_IDLE;   // re-arm early on a good stop
                end
                R_WAIT_IDLE: if (rxd_sync) st <= R_IDLE;             // break / bad stop: wait for idle
                default: st <= R_IDLE;
            endcase
        end
    end
endmodule

module uart_fifo #(
    parameter int DW = 8,
    parameter int AW = 4              // depth = 2**AW
) (
    input  logic          clk,
    input  logic          rst_n,
    input  logic          clr,
    input  logic          push,
    input  logic [DW-1:0] wdata,
    input  logic          pop,
    output logic [DW-1:0] rdata,      // first-word-fall-through
    output logic          full,
    output logic          empty,
    output logic [AW:0]   level
);
    localparam int DEPTH = 1 << AW;
    logic [DW-1:0] mem [0:DEPTH-1];
    logic [AW-1:0] wp, rp;
    wire do_push = push && !full;
    wire do_pop  = pop  && !empty;
    assign full  = level[AW];
    assign empty = (level == '0);
    assign rdata = mem[rp];
    always_ff @(posedge clk) if (do_push) mem[wp] <= wdata;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)   begin wp <= '0; rp <= '0; level <= '0; end
        else if (clr) begin wp <= '0; rp <= '0; level <= '0; end
        else begin
            if (do_push) wp <= wp + 1'b1;
            if (do_pop)  rp <= rp + 1'b1;
            level <= level + {{AW{1'b0}}, do_push} - {{AW{1'b0}}, do_pop};
        end
    end
endmodule

`default_nettype wire
