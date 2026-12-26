// DPI-free register access.
interface ral_hw_if(input logic clk);
  bit [31:0] status, irq_set, err_set, deposit_data;
  bit done, deposit, deposit_counter;
  wire [31:0] sampled [8];
  wire irq;
endinterface

package axi_ral_pkg;
  import uvm_pkg::*;
  import axi_lite_pkg::*;
  `include "uvm_macros.svh"

  typedef enum int {CONTROL, STATUS, INTERRUPT_STATUS, INTERRUPT_ENABLE,
                    CONFIGURATION, ERROR_STATUS, PERFORMANCE_COUNTER, DEVICE_ID} csr_id;

  class csr_backdoor extends uvm_reg_backdoor;
    virtual ral_hw_if hw;
    csr_id id;
    function new(csr_id id, virtual ral_hw_if hw);
      super.new("csr_backdoor");
      this.id = id;
      this.hw = hw;
    endfunction

    virtual task read(uvm_reg_item rw);
      do_pre_read(rw);
      if (id == DEVICE_ID) rw.set_status(UVM_NOT_OK);
      else begin
        rw.set_value(uvm_reg_data_t'(hw.sampled[id]), 0);
        rw.set_status(UVM_IS_OK);
      end
      do_post_read(rw);
    endtask

    virtual task write(uvm_reg_item rw);
      do_pre_write(rw);
      // Deposit only while quiescent.
      if (!(id inside {CONTROL, PERFORMANCE_COUNTER})) rw.set_status(UVM_NOT_OK);
      else begin
        @(posedge hw.clk);
        hw.deposit_data = 32'(rw.get_value(0));
        hw.deposit_counter = (id == PERFORMANCE_COUNTER);
        hw.deposit = 1;
        @(negedge hw.clk);
        @(posedge hw.clk);
        hw.deposit = 0;
        rw.set_status(UVM_IS_OK);
      end
      do_post_write(rw);
    endtask
  endclass

  class csr_word extends uvm_reg;
    uvm_reg_field lane[4];
    function new(string name);
      super.new(name, 32, UVM_NO_COVERAGE);
    endfunction

    function void build(string policy, bit changing, bit [31:0] reset_word, bit has_reset);
      // Match fields to byte strobes.
      foreach (lane[i]) begin
        lane[i] = uvm_reg_field::type_id::create($sformatf("byte%0d", i));
        lane[i].configure(this, 8, 8*i, policy, changing,
                          uvm_reg_data_t'(reset_word[8*i +: 8]), has_reset, 0, 1);
      end
    endfunction
  endclass

  class peripheral_block extends uvm_reg_block;
    csr_word words[8];
    function new(string name = "peripheral");
      super.new(name, UVM_NO_COVERAGE);
    endfunction
    function void build(virtual ral_hw_if hw);
      default_map = create_map("axi", 0, 4, UVM_LITTLE_ENDIAN, 1);
      foreach (words[i]) begin
        csr_id id = csr_id'(i);
        csr_backdoor bd = new(id, hw);
        string policy;
        case (id)
          STATUS, PERFORMANCE_COUNTER, DEVICE_ID: policy = "RO";
          INTERRUPT_STATUS, ERROR_STATUS: policy = "W1C";
          default: policy = "RW";
        endcase
        words[i] = new(id.name());
        words[i].configure(this);
        words[i].build(policy, id inside {STATUS, INTERRUPT_STATUS, ERROR_STATUS, PERFORMANCE_COUNTER},
                       id == DEVICE_ID ? 32'h41584901 : 0, id != STATUS);
        words[i].set_backdoor(bd);
        default_map.add_reg(words[i], 4*i, policy == "RO" ? "RO" : "RW");
      end
      lock_model();
      default_map.set_auto_predict(0);
    endfunction
  endclass

  class axi_adapter extends uvm_reg_adapter;
    function new(string name = "adapter");
      super.new(name);
      supports_byte_enable = 1;
      provides_responses = 0;
    endfunction
    virtual function uvm_sequence_item reg2bus(const ref uvm_reg_bus_op rw);
      axi_item tr = new("register_access");
      tr.write = (rw.kind == UVM_WRITE);
      tr.addr = rw.addr[31:0];
      tr.data = rw.data[31:0];
      tr.strb = rw.byte_en[3:0];
      return tr;
    endfunction
    virtual function void bus2reg(uvm_sequence_item bus_item, ref uvm_reg_bus_op rw);
      axi_item tr;
      if (!$cast(tr, bus_item)) `uvm_fatal("ADAPTER","Expected axi_item")
      rw.kind = tr.write ? UVM_WRITE : UVM_READ;
      rw.addr = uvm_reg_addr_t'(tr.addr);
      rw.data = uvm_reg_data_t'(tr.data);
      rw.byte_en = tr.write ? uvm_reg_byte_en_t'(tr.strb) : '1;
      rw.status = tr.resp == 0 ? UVM_IS_OK : UVM_NOT_OK;
    endfunction
  endclass

  // Field writes may expand.
  // Drive byte strobes explicitly.
  class strobe_sequence extends uvm_sequence #(axi_item);
    axi_adapter adapter;
    uvm_reg_bus_op op;
    function new(string name = "strobe_sequence");
      super.new(name);
    endfunction
    task body();
      axi_item item;
      uvm_sequence_item raw = adapter.reg2bus(op);
      if (!$cast(item,raw)) `uvm_fatal("CAST","bad adapter output")
      start_item(item);
      finish_item(item);
      adapter.bus2reg(item,op);
    endtask
  endclass

  class axi_predictor extends uvm_reg_predictor #(axi_item);
    int unsigned accepted, rejected;
    bit [3:0] last_strobe;
    function new(string name, uvm_component parent);
      super.new(name,parent);
    endfunction
    virtual function void write(axi_item tr);
      if (tr.resp != 0) begin
        if (tr.resp != 2'b10) `uvm_fatal("RESP","Unexpected AXI response code")
        rejected++;
        return;
      end
      if (tr.write) last_strobe = tr.strb;
      accepted++;
      super.write(tr);
    endfunction
  endclass

  class axi_ral_test extends uvm_test;
    `uvm_component_utils(axi_ral_test)
    axi_agent agent;
    axi_adapter adapter;
    axi_predictor predictor;
    peripheral_block model;
    virtual ral_hw_if hw;
    virtual axi_lite_if bus;
    int unsigned comparisons, bits_tested;

    function new(string name, uvm_component parent);
      super.new(name,parent);
    endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if (!uvm_config_db#(virtual ral_hw_if)::get(this,"","hw",hw))
        `uvm_fatal("CONFIG","Missing hw interface")
      if (!uvm_config_db#(virtual axi_lite_if)::get(this,"","bus",bus))
        `uvm_fatal("CONFIG","Missing AXI interface")
      agent = axi_agent::type_id::create("agent",this);
      predictor = new("predictor",this);
      adapter = new();
      model = new();
      model.build(hw);
    endfunction
    function void connect_phase(uvm_phase phase);
      model.default_map.set_sequencer(agent.sequencer, adapter);
      predictor.map = model.default_map;
      predictor.adapter = adapter;
      agent.monitor.observed.connect(predictor.bus_in);
    endfunction

    function void expect_word(csr_id id, string what, uvm_reg_data_t actual, bit [31:0] expected);
      if (actual !== uvm_reg_data_t'(expected))
        `uvm_fatal("DATA",$sformatf("%s %s got %h expected %h",id.name(),what,actual,expected))
      comparisons++;
    endfunction
    task check_word(csr_id id, bit [31:0] expected);
      uvm_status_e status;
      uvm_reg_data_t value;
      model.words[id].read(status,value,UVM_FRONTDOOR);
      if (status != UVM_IS_OK) `uvm_fatal("READ",id.name())
      expect_word(id,"frontdoor",value,expected);
      expect_word(id,"predicted",model.words[id].get_mirrored_value(),expected);
      // DEVICE_ID has no backing storage.
      if (id == DEVICE_ID) return;
      model.words[id].peek(status,value);
      if (status != UVM_IS_OK) `uvm_fatal("PEEK",id.name())
      expect_word(id,"backdoor",value,expected);
    endtask
    task write_word(csr_id id, bit [31:0] data, bit [31:0] expected);
      uvm_status_e status;
      model.words[id].write(status,uvm_reg_data_t'(data),UVM_FRONTDOOR);
      if (status != UVM_IS_OK) `uvm_fatal("WRITE",id.name())
      // Check prediction before readback.
      expect_word(id,"write prediction",model.words[id].get_mirrored_value(),expected);
      check_word(id,expected);
    endtask

    task check_reset();
      model.reset();
      foreach (model.words[i]) begin
        bit [31:0] expected = i == DEVICE_ID ? 32'h41584901 : 0;
        if (i != STATUS)
          expect_word(csr_id'(i),"reset mirror",model.words[i].get_mirrored_value(),expected);
        check_word(csr_id'(i),expected);
      end
    endtask

    task bit_bash(csr_id id);
      for (int i=0; i<32; i++) begin
        write_word(id,32'b1 << i,32'b1 << i);
        write_word(id,0,0);
        bits_tested++;
      end
    endtask

    task strobe_checks();
      bit [31:0] expected = 0;
      for (int i=0; i<16; i++) begin
        strobe_sequence seq = new();
        seq.adapter = adapter;
        seq.op.kind = UVM_WRITE;
        seq.op.addr = 16;
        seq.op.n_bits = 32;
        seq.op.byte_en = uvm_reg_byte_en_t'(i);
        seq.op.data = {32'b0, ~expected};
        seq.start(agent.sequencer);
        if (seq.op.status != UVM_IS_OK || predictor.last_strobe != i[3:0])
          `uvm_fatal("WSTRB","monitor observed wrong write mask or response")
        for (int lane=0; lane<4; lane++)
          if (i[lane]) expected[8*lane +: 8] = ~expected[8*lane +: 8];
        expect_word(CONFIGURATION,"masked prediction",
                    model.words[CONFIGURATION].get_mirrored_value(),expected);
        check_word(CONFIGURATION,expected);
      end
    endtask

    task check_rejection();
      strobe_sequence seq = new();
      seq.adapter = adapter;
      seq.op.kind = UVM_WRITE;
      seq.op.addr = 28;
      seq.op.n_bits = 32;
      seq.op.byte_en = '1;
      seq.op.data = '1;
      seq.start(agent.sequencer);
      if (seq.op.status != UVM_NOT_OK || predictor.rejected != 1)
        `uvm_fatal("RO","expected SLVERR and one rejected transaction")
      expect_word(DEVICE_ID,"after SLVERR",model.words[DEVICE_ID].get_mirrored_value(),'h41584901);
      check_word(DEVICE_ID,'h41584901);
    endtask

    task run_phase(uvm_phase phase);
      uvm_status_e status;
      int unsigned before_poke;
      phase.raise_objection(this);
      repeat (3) @(negedge bus.clk);
      bus.rst_n = 1;
      check_reset();
      bit_bash(CONTROL);
      bit_bash(INTERRUPT_ENABLE);
      bit_bash(CONFIGURATION);
      write_word(CONTROL,'h12345678,'h12345678);
      strobe_checks();
      check_rejection();
      model.words[CONTROL].mirror(status,UVM_CHECK,UVM_FRONTDOOR);
      if (status != UVM_IS_OK) `uvm_fatal("MIRROR","compare failed")

      before_poke = predictor.accepted;
      model.words[CONTROL].poke(status,64'h89abcdef);
      if (status != UVM_IS_OK || predictor.accepted != before_poke)
        `uvm_fatal("POKE","direct deposit failed or used the bus")
      check_word(CONTROL,'h89abcdef);
      write_word(CONTROL,32'h12345678,32'h12345678);

      @(negedge bus.clk);
      hw.status = 'h55aa;
      hw.irq_set = 'h80000007;
      hw.err_set = 'h4401;
      hw.done = 1;
      @(negedge bus.clk);
      hw.irq_set = 0;
      hw.err_set = 0;
      hw.done = 0;
      check_word(STATUS,'h55aa);
      check_word(PERFORMANCE_COUNTER,1);
      check_word(INTERRUPT_STATUS,'h80000007);
      check_word(ERROR_STATUS,'h4401);
      write_word(INTERRUPT_ENABLE,2,2);
      if (!hw.irq) `uvm_fatal("IRQ","pending event masked unexpectedly")
      write_word(INTERRUPT_STATUS,3,'h80000004);
      if (hw.irq) `uvm_fatal("IRQ","acknowledged interrupt still high")
      write_word(ERROR_STATUS,'h0401,'h4000);
      @(negedge bus.clk);
      hw.status = 0;
      bus.rst_n = 0;
      repeat (2) @(negedge bus.clk);
      bus.rst_n = 1;
      check_reset();
      if (predictor.accepted != 449 || predictor.rejected != 1 || bits_tested != 96)
        `uvm_fatal("COUNTS","no predictions or incomplete bit bash")
      `uvm_info("RAL_PASS",$sformatf("predictions=%0d rejected=%0d comparisons=%0d bits=%0d",
                  predictor.accepted,predictor.rejected,comparisons,bits_tested),UVM_LOW)
      phase.drop_objection(this);
    endtask
  endclass

  class axi_counter_rollover_test extends axi_ral_test;
    `uvm_component_utils(axi_counter_rollover_test)

    bit [31:0] rising_bits, falling_bits;
    int unsigned steps;

    covergroup counter_cg with function sample(int unsigned bit_index, bit direction);
      index_cp: coverpoint bit_index { bins bit_index_bins[] = {[0:31]}; }
      direction_cp: coverpoint direction;
      bit_by_direction: cross index_cp, direction_cp;
    endgroup

    function new(string name, uvm_component parent);
      super.new(name, parent);
      counter_cg = new();
    endfunction

    task check_increment(bit [31:0] start_value);
      uvm_status_e status;
      int unsigned accepted_before;
      bit [31:0] prior_value, next_value;
      accepted_before = predictor.accepted;

      // Seed state without bus writes.
      model.words[PERFORMANCE_COUNTER].poke(status, uvm_reg_data_t'(start_value));
      if (status != UVM_IS_OK || predictor.accepted != accepted_before)
        `uvm_fatal("COUNTER_POKE", "Counter initialization failed")
      check_word(PERFORMANCE_COUNTER, start_value);

      // Confirm the idle counter holds.
      repeat (2) @(negedge bus.clk);
      check_word(PERFORMANCE_COUNTER, start_value);
      prior_value = hw.sampled[PERFORMANCE_COUNTER];

      // Advance through normal hardware.
      @(negedge bus.clk);
      hw.done = 1;
      @(negedge bus.clk);
      hw.done = 0;
      next_value = hw.sampled[PERFORMANCE_COUNTER];
      check_word(PERFORMANCE_COUNTER, start_value + 32'd1);

      // Ignore transitions during deposit.
      for (int bit_index = 0; bit_index < 32; bit_index++) begin
        if (prior_value[bit_index] != next_value[bit_index]) begin
          counter_cg.sample(bit_index, next_value[bit_index]);
          if (next_value[bit_index]) rising_bits[bit_index] = 1;
          else falling_bits[bit_index] = 1;
        end
      end
      steps++;
    endtask

    task check_counter_ro();
      strobe_sequence seq = new();
      int unsigned rejected_before = predictor.rejected;
      seq.adapter = adapter;
      seq.op.kind = UVM_WRITE;
      seq.op.addr = 24;
      seq.op.n_bits = 32;
      seq.op.byte_en = '1;
      seq.op.data = '1;
      seq.start(agent.sequencer);
      if (seq.op.status != UVM_NOT_OK || predictor.rejected != rejected_before + 1)
        `uvm_fatal("COUNTER_RO", "Counter write must return SLVERR")
      check_word(PERFORMANCE_COUNTER, 0);
    endtask

    task run_phase(uvm_phase phase);
      phase.raise_objection(this);
      repeat (3) @(negedge bus.clk);
      bus.rst_n = 1;
      check_reset();

      // Carry into each counter bit.
      for (int b = 0; b < 32; b++)
        check_increment((32'd1 << b) - 32'd1);
      check_increment(32'hffff_ffff);
      check_counter_ro();

      // Check reset from nonzero state.
      check_increment(32'h7fff_ffff);
      @(negedge bus.clk);
      bus.rst_n = 0;
      repeat (2) @(negedge bus.clk);
      bus.rst_n = 1;
      check_reset();
      if (rising_bits != '1 || falling_bits != '1 || steps != 34)
        `uvm_fatal("COUNTER_COVERAGE", $sformatf("rise=%h fall=%h steps=%0d",
                    rising_bits, falling_bits, steps))
      `uvm_info("COUNTER_PASS", $sformatf("rise=%h fall=%h steps=%0d coverage=%.1f%%",
                rising_bits, falling_bits, steps, counter_cg.get_inst_coverage()), UVM_LOW)
      phase.drop_objection(this);
    endtask
  endclass
endpackage
