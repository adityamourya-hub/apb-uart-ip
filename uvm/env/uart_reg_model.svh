// -----------------------------------------------------------------------------
// uart_reg_model.svh -- UVM register model (RAL) of the apb_uart register map
// plus the reg2apb adapter. Volatile / side-effect registers are excluded from
// the generic built-in register sequences via NO_REG_TESTS.
// -----------------------------------------------------------------------------
class uart_ctrl_reg extends uvm_reg;
    `uvm_object_utils(uart_ctrl_reg)
    rand uvm_reg_field tx_en, rx_en, data_bits, parity_en, parity_odd, stop2, loopback, tx_clr, rx_clr;
    function new(string name = "ctrl"); super.new(name, 32, UVM_NO_COVERAGE); endfunction
    virtual function void build();
        tx_en      = uvm_reg_field::type_id::create("tx_en");
        rx_en      = uvm_reg_field::type_id::create("rx_en");
        data_bits  = uvm_reg_field::type_id::create("data_bits");
        parity_en  = uvm_reg_field::type_id::create("parity_en");
        parity_odd = uvm_reg_field::type_id::create("parity_odd");
        stop2      = uvm_reg_field::type_id::create("stop2");
        loopback   = uvm_reg_field::type_id::create("loopback");
        tx_clr     = uvm_reg_field::type_id::create("tx_fifo_clr");
        rx_clr     = uvm_reg_field::type_id::create("rx_fifo_clr");
        //               parent size lsb access  volatile reset has_reset rand indiv
        tx_en.configure     (this, 1, 0, "RW", 0, 1'b0, 1, 1, 0);
        rx_en.configure     (this, 1, 1, "RW", 0, 1'b0, 1, 1, 0);
        data_bits.configure (this, 2, 2, "RW", 0, 2'd3, 1, 1, 0);
        parity_en.configure (this, 1, 4, "RW", 0, 1'b0, 1, 1, 0);
        parity_odd.configure(this, 1, 5, "RW", 0, 1'b0, 1, 1, 0);
        stop2.configure     (this, 1, 6, "RW", 0, 1'b0, 1, 1, 0);
        loopback.configure  (this, 1, 7, "RW", 0, 1'b0, 1, 1, 0);
        tx_clr.configure    (this, 1, 8, "WO", 1, 1'b0, 1, 0, 0);   // self-clearing strobe
        rx_clr.configure    (this, 1, 9, "WO", 1, 1'b0, 1, 0, 0);
    endfunction
endclass

class uart_status_reg extends uvm_reg;
    `uvm_object_utils(uart_status_reg)
    uvm_reg_field tx_full, tx_empty, rx_full, rx_empty, tx_busy, tx_ready, rx_valid;
    uvm_reg_field frame_err, parity_err, rx_overrun, tx_overflow, tx_level, rx_level;
    function new(string name = "status"); super.new(name, 32, UVM_NO_COVERAGE); endfunction
    virtual function void build();
        tx_full     = uvm_reg_field::type_id::create("tx_full");
        tx_empty    = uvm_reg_field::type_id::create("tx_empty");
        rx_full     = uvm_reg_field::type_id::create("rx_full");
        rx_empty    = uvm_reg_field::type_id::create("rx_empty");
        tx_busy     = uvm_reg_field::type_id::create("tx_busy");
        tx_ready    = uvm_reg_field::type_id::create("tx_ready");
        rx_valid    = uvm_reg_field::type_id::create("rx_valid");
        frame_err   = uvm_reg_field::type_id::create("frame_err");
        parity_err  = uvm_reg_field::type_id::create("parity_err");
        rx_overrun  = uvm_reg_field::type_id::create("rx_overrun");
        tx_overflow = uvm_reg_field::type_id::create("tx_overflow");
        tx_level    = uvm_reg_field::type_id::create("tx_level");
        rx_level    = uvm_reg_field::type_id::create("rx_level");
        tx_full.configure    (this, 1,  0, "RO",  1, 1'b0, 1, 0, 0);
        tx_empty.configure   (this, 1,  1, "RO",  1, 1'b1, 1, 0, 0);
        rx_full.configure    (this, 1,  2, "RO",  1, 1'b0, 1, 0, 0);
        rx_empty.configure   (this, 1,  3, "RO",  1, 1'b1, 1, 0, 0);
        tx_busy.configure    (this, 1,  4, "RO",  1, 1'b0, 1, 0, 0);
        tx_ready.configure   (this, 1,  5, "RO",  1, 1'b1, 1, 0, 0);
        rx_valid.configure   (this, 1,  6, "RO",  1, 1'b0, 1, 0, 0);
        frame_err.configure  (this, 1,  8, "W1C", 1, 1'b0, 1, 0, 0);
        parity_err.configure (this, 1,  9, "W1C", 1, 1'b0, 1, 0, 0);
        rx_overrun.configure (this, 1, 10, "W1C", 1, 1'b0, 1, 0, 0);
        tx_overflow.configure(this, 1, 11, "W1C", 1, 1'b0, 1, 0, 0);
        tx_level.configure   (this, 5, 16, "RO",  1, 5'd0, 1, 0, 0);
        rx_level.configure   (this, 5, 24, "RO",  1, 5'd0, 1, 0, 0);
    endfunction
endclass

class uart_simple_reg extends uvm_reg;     // single-field register helper
    `uvm_object_utils(uart_simple_reg)
    rand uvm_reg_field f;
    int unsigned       fsize = 32;
    string             faccess = "RW";
    bit                fvolatile = 0;
    uvm_reg_data_t     freset = 0;
    function new(string name = "simple"); super.new(name, 32, UVM_NO_COVERAGE); endfunction
    function void setup(int unsigned size, string access, bit vol, uvm_reg_data_t rst);
        fsize = size; faccess = access; fvolatile = vol; freset = rst;
    endfunction
    virtual function void build();
        f = uvm_reg_field::type_id::create("value");
        f.configure(this, fsize, 0, faccess, fvolatile, freset, 1, (faccess == "RW"), 1);
    endfunction
endclass

class uart_reg_block extends uvm_reg_block;
    `uvm_object_utils(uart_reg_block)
    rand uart_ctrl_reg   ctrl;
    uart_status_reg      status;
    rand uart_simple_reg baud_div, int_en;
    uart_simple_reg      txdata, rxdata, int_status, id;
    function new(string name = "uart_reg_block"); super.new(name, UVM_NO_COVERAGE); endfunction
    virtual function void build();
        default_map = create_map("apb_map", 'h0, 4, UVM_LITTLE_ENDIAN);
        ctrl   = uart_ctrl_reg::type_id::create("ctrl");
        ctrl.configure(this); ctrl.build();
        status = uart_status_reg::type_id::create("status");
        status.configure(this); status.build();
        baud_div   = make("baud_div",   16, "RW", 0, 27);
        txdata     = make("txdata",      8, "WO", 1, 0);
        rxdata     = make("rxdata",     32, "RO", 1, 0);
        int_en     = make("int_en",      3, "RW", 0, 0);
        int_status = make("int_status",  3, "RO", 1, 2);
        id         = make("id",         32, "RO", 0, 32'h55A7_0100);
        default_map.add_reg(ctrl,       'h00, "RW");
        default_map.add_reg(status,     'h04, "RW");
        default_map.add_reg(baud_div,   'h08, "RW");
        default_map.add_reg(txdata,     'h0C, "WO");
        default_map.add_reg(rxdata,     'h10, "RO");
        default_map.add_reg(int_en,     'h14, "RW");
        default_map.add_reg(int_status, 'h18, "RO");
        default_map.add_reg(id,         'h1C, "RO");
        // side-effect / volatile registers are not suitable for generic bit-bash
        uvm_resource_db #(bit)::set({"REG::", get_full_name(), ".status"},     "NO_REG_TESTS", 1, this);
        uvm_resource_db #(bit)::set({"REG::", get_full_name(), ".txdata"},     "NO_REG_TESTS", 1, this);
        uvm_resource_db #(bit)::set({"REG::", get_full_name(), ".rxdata"},     "NO_REG_TESTS", 1, this);
        uvm_resource_db #(bit)::set({"REG::", get_full_name(), ".int_status"}, "NO_REG_TESTS", 1, this);
        uvm_resource_db #(bit)::set({"REG::", get_full_name(), ".ctrl"},       "NO_REG_BIT_BASH_TEST", 1, this);
        uvm_resource_db #(bit)::set({"REG::", get_full_name(), ".id"},         "NO_REG_BIT_BASH_TEST", 1, this);  // RO: writes -> PSLVERR
        lock_model();
    endfunction
    function uart_simple_reg make(string n, int unsigned size, string acc, bit vol, uvm_reg_data_t rst);
        uart_simple_reg r = uart_simple_reg::type_id::create(n);
        r.setup(size, acc, vol, rst);
        r.configure(this);
        r.build();
        return r;
    endfunction
endclass

class reg2apb_adapter extends uvm_reg_adapter;
    `uvm_object_utils(reg2apb_adapter)
    function new(string name = "reg2apb_adapter");
        super.new(name);
        supports_byte_enable = 0;
        provides_responses   = 0;
    endfunction
    virtual function uvm_sequence_item reg2bus(const ref uvm_reg_bus_op rw);
        apb_seq_item t = apb_seq_item::type_id::create("t");
        t.write = (rw.kind == UVM_WRITE);
        t.addr  = rw.addr[11:0];
        t.data  = rw.data[31:0];
        return t;
    endfunction
    virtual function void bus2reg(uvm_sequence_item bus_item, ref uvm_reg_bus_op rw);
        apb_seq_item t;
        if (!$cast(t, bus_item)) `uvm_fatal("ADAPT", "not an apb_seq_item")
        rw.kind   = t.write ? UVM_WRITE : UVM_READ;
        rw.addr   = t.addr;
        rw.data   = t.data;
        rw.status = t.slverr ? UVM_NOT_OK : UVM_IS_OK;
    endfunction
endclass
