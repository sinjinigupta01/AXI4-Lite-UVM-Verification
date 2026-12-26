  class axi_env extends uvm_env;
    `uvm_component_utils(axi_env)
    axi_agent agent;
    axi_scoreboard scoreboard;
    axi_coverage coverage_collector;

    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      agent = axi_agent::type_id::create("agent", this);
      scoreboard = axi_scoreboard::type_id::create("scoreboard", this);
      coverage_collector = axi_coverage::type_id::create("coverage_collector", this);
    endfunction

    function void connect_phase(uvm_phase phase);
      agent.driver.intended.connect(scoreboard.intent_export);
      agent.monitor.observed.connect(scoreboard.analysis_export);
      agent.monitor.observed.connect(coverage_collector.analysis_export);
    endfunction
  endclass
