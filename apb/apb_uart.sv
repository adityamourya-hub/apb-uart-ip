// -----------------------------------------------------------------------------
// apb_uart.sv -- APB3 UART peripheral (top level, works on FPGA or ASIC)
//
// APB3 slave: PSEL, PENABLE, PWRITE, PADDR, PWDATA, PRDATA, PREADY, PSLVERR.
// A transfer finishes in the access phase when PREADY=1 (WAIT_STATES adds wait
// cycles). Side effects -- FIFO push/pop, W1C clears -- happen exactly once, in
// the completing cycle, never during SETUP or wait states.
//
// Register map (32-bit, word aligned; PADDR[1:0] != 0 -> PSLVERR)
//  0x00 CTRL       RW  [0] TX_EN [1] RX_EN [3:2] DATA_BITS (0:5 .. 3:8)
//                      [4] PARITY_EN [5] PARITY_ODD [6] STOP2 [7] LOOPBACK
//                      [8] TX_FIFO_CLR (W1, reads 0) [9] RX_FIFO_CLR (W1, reads 0)
//                      reset 0x0000_000C  (8-N-1, TX/RX disabled)
//  0x04 STATUS     RO  [0] TX_FULL [1] TX_EMPTY [2] RX_FULL [3] RX_EMPTY
//                      [4] TX_BUSY [5] TX_READY (=!TX_FULL) [6] RX_VALID (=!RX_EMPTY)
//                      [20:16] TX_LEVEL [28:24] RX_LEVEL
//                  W1C [8] FRAME_ERR [9] PARITY_ERR [10] RX_OVERRUN [11] TX_OVERFLOW
//  0x08 BAUD_DIV   RW  [15:0] baud = PCLK / (16 * DIV); reset = round(CLK_HZ/(16*BAUD))
//  0x0C TXDATA     WO  [7:0] push into TX FIFO (full -> dropped, TX_OVERFLOW, PSLVERR)
//                      reads return 0
//  0x10 RXDATA     RO  pop RX FIFO: [7:0] data [8] frame_err [9] parity_err [31] valid
//                      (empty -> 0, no pop); writes -> PSLVERR
//  0x14 INT_EN     RW  [0] RX_VALID [1] TX_IDLE [2] ERROR
//  0x18 INT_STATUS RO  [0] rx_valid [1] tx_empty && !tx_busy [2] any sticky error; irq = |(INT_STATUS & INT_EN)
//  0x1C ID         RO  0x55A7_0100
//  others          -> PSLVERR, PRDATA = 0
// -----------------------------------------------------------------------------
`timescale 1ns/1ps
`default_nettype none
module apb_uart #(
    parameter int CLK_HZ      = 50_000_000,
    parameter int BAUD        = 115_200,
    parameter int FIFO_AW     = 4,          // 16-entry TX and RX FIFOs (max 4: 5-bit level fields)
    parameter int WAIT_STATES = 0,          // extra APB access-phase cycles
    parameter int AW          = 12
) (
    input  logic          PCLK,
    input  logic          PRESETn,
    input  logic          PSEL,
    input  logic          PENABLE,
    input  logic          PWRITE,
    input  logic [AW-1:0] PADDR,
    input  logic [31:0]   PWDATA,
    output logic [31:0]   PRDATA,
    output logic          PREADY,
    output logic          PSLVERR,
    input  logic          rxd,
    output logic          txd,
    output logic          irq
);
    localparam logic [15:0] DIV_RESET = 16'((CLK_HZ + 8 * BAUD) / (16 * BAUD));
    localparam logic [31:0] ID_VALUE  = 32'h55A7_0100;

    // ------------------------------------------------------------ registers
    logic        tx_en, rx_en, par_en, par_odd, stop2, loopback;
    logic [1:0]  data_bits;
    logic [15:0] baud_div;
    logic [2:0]  int_en;
    logic        err_frame, err_parity, err_overrun, err_txovf;

    // ------------------------------------------------------------ APB timing
    logic [3:0] wcnt;
    always_ff @(posedge PCLK or negedge PRESETn)
        if (!PRESETn)                       wcnt <= '0;
        else if (PSEL && PENABLE && !PREADY) wcnt <= wcnt + 4'd1;
        else                                wcnt <= '0;
    localparam logic [3:0] WS = WAIT_STATES[3:0];
    assign PREADY = (WAIT_STATES == 0) ? 1'b1 : (wcnt == WS);

    wire        xfer  = PSEL && PENABLE && PREADY;        // completing cycle
    wire        wr    = xfer &&  PWRITE;
    wire        rd    = xfer && !PWRITE;
    wire [5:0]  widx  = PADDR[7:2];
    wire        upper = (AW > 8) ? |PADDR[AW-1:8] : 1'b0;
    wire        misal = |PADDR[1:0];
    localparam logic [5:0] A_CTRL = 6'h0, A_STAT = 6'h1, A_BAUD = 6'h2, A_TXD = 6'h3,
                           A_RXD = 6'h4, A_IEN = 6'h5, A_IST = 6'h6, A_ID = 6'h7;
    wire mapped = !upper && !misal && (widx <= A_ID);

    // ------------------------------------------------------------ datapath
    logic       tick;
    logic       txf_full, txf_empty, rxf_full, rxf_empty;
    logic [FIFO_AW:0] txf_level, rxf_level;
    logic [7:0] txf_rdata;
    logic [9:0] rxf_rdata;
    logic       tx_pop, tx_busy, txd_int;
    logic       rx_valid, rx_ferr, rx_perr, rxd_sync;
    logic [7:0] rx_data;

    wire tx_push   = wr && widx == A_TXD && mapped;
    wire rx_pop    = rd && widx == A_RXD && mapped && !rxf_empty;
    wire tx_clr    = wr && widx == A_CTRL && mapped && PWDATA[8];
    wire rx_clr    = wr && widx == A_CTRL && mapped && PWDATA[9];

    uart_baud_gen u_baud (.clk(PCLK), .rst_n(PRESETn), .div(baud_div), .tick(tick));

    uart_fifo #(.DW(8), .AW(FIFO_AW)) u_txf (
        .clk(PCLK), .rst_n(PRESETn), .clr(tx_clr), .push(tx_push && !txf_full), .wdata(PWDATA[7:0]),
        .pop(tx_pop), .rdata(txf_rdata), .full(txf_full), .empty(txf_empty), .level(txf_level));

    uart_tx u_tx (
        .clk(PCLK), .rst_n(PRESETn), .tick(tick), .enable(tx_en), .data_bits(data_bits),
        .parity_en(par_en), .parity_odd(par_odd), .stop2(stop2),
        .in_valid(!txf_empty), .in_data(txf_rdata), .in_pop(tx_pop), .txd(txd_int), .busy(tx_busy));

    assign txd = loopback ? 1'b1 : txd_int;           // line held idle during internal loopback

    uart_rx u_rx (
        .clk(PCLK), .rst_n(PRESETn), .tick(tick), .enable(rx_en),
        .rxd_async(loopback ? txd_int : rxd), .data_bits(data_bits),
        .parity_en(par_en), .parity_odd(par_odd),
        .out_valid(rx_valid), .out_data(rx_data), .out_frame_err(rx_ferr),
        .out_parity_err(rx_perr), .rxd_sync(rxd_sync));

    uart_fifo #(.DW(10), .AW(FIFO_AW)) u_rxf (
        .clk(PCLK), .rst_n(PRESETn), .clr(rx_clr), .push(rx_valid && !rxf_full),
        .wdata({rx_perr, rx_ferr, rx_data}), .pop(rx_pop), .rdata(rxf_rdata),
        .full(rxf_full), .empty(rxf_empty), .level(rxf_level));

    // ------------------------------------------------------------ register writes
    wire ro_write = wr && mapped && (widx == A_RXD || widx == A_IST || widx == A_ID);
    always_ff @(posedge PCLK or negedge PRESETn) begin
        if (!PRESETn) begin
            tx_en <= 1'b0; rx_en <= 1'b0; data_bits <= 2'd3; par_en <= 1'b0; par_odd <= 1'b0;
            stop2 <= 1'b0; loopback <= 1'b0; baud_div <= DIV_RESET; int_en <= 3'd0;
            err_frame <= 1'b0; err_parity <= 1'b0; err_overrun <= 1'b0; err_txovf <= 1'b0;
        end else begin
            if (wr && mapped) begin
                case (widx)
                    A_CTRL: begin
                        tx_en <= PWDATA[0]; rx_en <= PWDATA[1]; data_bits <= PWDATA[3:2];
                        par_en <= PWDATA[4]; par_odd <= PWDATA[5]; stop2 <= PWDATA[6];
                        loopback <= PWDATA[7];
                    end
                    A_STAT: begin                           // write-1-to-clear
                        if (PWDATA[8])  err_frame   <= 1'b0;
                        if (PWDATA[9])  err_parity  <= 1'b0;
                        if (PWDATA[10]) err_overrun <= 1'b0;
                        if (PWDATA[11]) err_txovf   <= 1'b0;
                    end
                    A_BAUD: baud_div <= PWDATA[15:0];
                    A_IEN:  int_en   <= PWDATA[2:0];
                    default: ;
                endcase
            end
            // sticky error capture (set has priority over a simultaneous clear)
            if (rx_valid && rx_ferr)            err_frame   <= 1'b1;
            if (rx_valid && rx_perr)            err_parity  <= 1'b1;
            if (rx_valid && rxf_full)           err_overrun <= 1'b1;
            if (tx_push && txf_full)            err_txovf   <= 1'b1;
        end
    end

    // ------------------------------------------------------------ read mux / errors
    // level fields are 5 bits wide: FIFO_AW must be <= 4 (depth <= 16)
    wire [31:0] status = {3'b0, 5'(rxf_level), 3'b0, 5'(txf_level),
                          4'b0, err_txovf, err_overrun, err_parity, err_frame,
                          1'b0, !rxf_empty, !txf_full, tx_busy, rxf_empty, rxf_full, txf_empty, txf_full};
    wire        any_err = err_frame | err_parity | err_overrun | err_txovf;
    wire [2:0]  int_st  = {any_err, txf_empty && !tx_busy, !rxf_empty};

    always_comb begin
        PRDATA = 32'd0;
        if (PSEL && !PWRITE && mapped) begin
            case (widx)
                A_CTRL: PRDATA = {24'd0, loopback, stop2, par_odd, par_en, data_bits, rx_en, tx_en};
                A_STAT: PRDATA = status;
                A_BAUD: PRDATA = {16'd0, baud_div};
                A_RXD:  PRDATA = rxf_empty ? 32'd0 : {1'b1, 21'd0, rxf_rdata[9], rxf_rdata[8], rxf_rdata[7:0]};
                A_IEN:  PRDATA = {29'd0, int_en};
                A_IST:  PRDATA = {29'd0, int_st};
                A_ID:   PRDATA = ID_VALUE;
                default: PRDATA = 32'd0;                    // TXDATA reads 0
            endcase
        end
    end
    assign PSLVERR = xfer && (!mapped || ro_write || (tx_push && txf_full));
    assign irq     = |(int_st & int_en);

    /* verilator lint_off UNUSEDSIGNAL */
    wire unused = rxd_sync;                                   // exported for SVA / debug
    /* verilator lint_on UNUSEDSIGNAL */
endmodule
`default_nettype wire
