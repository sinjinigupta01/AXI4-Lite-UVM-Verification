  class axi_duplex_agent extends uvm_agent;
    `uvm_component_utils(axi_duplex_agent)
    axi_lane_driver driver;
    uvm_sequencer #(axi_duplex_batch) sequencer;
    bit write_lane;

    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if (!uvm_config_db#(bit)::get(this, "", "write_lane", write_lane))
        `uvm_fatal("CONFIG", "Missing agent direction")
      uvm_config_db#(bit)::set(this, "driver", "write_lane", write_lane);
      driver = axi_lane_driver::type_id::create("driver", this);
      sequencer = new("sequencer", this);
    endfunction

    function void connect_phase(uvm_phase phase);
      driver.seq_item_port.connect(sequencer.seq_item_export);
    endfunction
  endclass

  class axi_duplex_env extends uvm_env;
    `uvm_component_utils(axi_duplex_env)
    axi_duplex_agent write_agent, read_agent;
    axi_pin_monitor monitor;
    axi_duplex_scoreboard scoreboard;

    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      uvm_config_db#(bit)::set(this, "write_agent", "write_lane", 1);
      uvm_config_db#(bit)::set(this, "read_agent", "write_lane", 0);
      write_agent = axi_duplex_agent::type_id::create("write_agent", this);
      read_agent = axi_duplex_agent::type_id::create("read_agent", this);
      monitor = axi_pin_monitor::type_id::create("monitor", this);
      scoreboard = axi_duplex_scoreboard::type_id::create("scoreboard", this);
    endfunction

    function void connect_phase(uvm_phase phase);
      write_agent.driver.intended.connect(scoreboard.intent_export);
      read_agent.driver.intended.connect(scoreboard.intent_export);
      monitor.observed.connect(scoreboard.analysis_export);
    endfunction
  endclass
