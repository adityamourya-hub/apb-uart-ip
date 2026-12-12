// -----------------------------------------------------------------------------
// uart_env_cfg.svh -- Shared configuration: line format and baud divisor that
// the serial agent must use. Updated by the virtual sequences whenever they
// program CTRL / BAUD_DIV, so driver, monitor and DUT always agree.
// -----------------------------------------------------------------------------
class uart_env_cfg extends uvm_object;
    `uvm_object_utils(uart_env_cfg)
    int unsigned div        = 27;      // BAUD_DIV
    int unsigned nbits      = 8;       // 5..8
    bit          parity_en  = 0;
    bit          parity_odd = 0;
    bit          stop2      = 0;
    bit          loopback   = 0;
    int unsigned fifo_depth = 16;
    function new(string name = "uart_env_cfg"); super.new(name); endfunction
    function int unsigned bit_clocks(); return 16 * ((div == 0) ? 1 : div); endfunction
    function bit [7:0] data_mask(); return 8'((32'd1 << nbits) - 32'd1); endfunction
    function bit [31:0] ctrl_word(bit tx_en, bit rx_en);
        return {24'd0, loopback, stop2, parity_odd, parity_en, 2'(nbits - 5), rx_en, tx_en};
    endfunction
    function int unsigned frame_clocks();
        return bit_clocks() * (2 + nbits + 32'(parity_en) + 32'(stop2));
    endfunction
endclass
