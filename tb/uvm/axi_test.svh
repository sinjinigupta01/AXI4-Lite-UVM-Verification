  class axi_smoke_test extends uvm_test;
    `uvm_component_utils(axi_smoke_test)
    axi_env env;
    bit extended_test;

    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      env = axi_env::type_id::create("env", this);
    endfunction

    task run_phase(uvm_phase phase);
      axi_sequence stimulus;
      phase.raise_objection(this);
      stimulus = axi_sequence::type_id::create("stimulus");
      stimulus.extended_test = extended_test;
      stimulus.start(env.agent.sequencer);
      if (env.scoreboard.reads != stimulus.expected_reads ||
          env.scoreboard.writes != stimulus.expected_writes)
        `uvm_error("COUNT", "Scoreboard did not observe all planned responses")
      $display("INTENT_MATCH: %0d/%0d", env.scoreboard.matched,
               stimulus.expected_reads + stimulus.expected_writes);
      if (extended_test)
        env.coverage_collector.check_regression();
      `uvm_info("CHECKED", $sformatf("Checked %0d reads and %0d writes",
                                   env.scoreboard.reads, env.scoreboard.writes), UVM_LOW)
      phase.drop_objection(this);
    endtask
  endclass

  class axi_corrupt_write_test extends axi_smoke_test;
    `uvm_component_utils(axi_corrupt_write_test)

    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
      // Isolate deliberate corruption.
      uvm_config_db#(bit)::set(this, "env.agent.driver", "inject_fault", 1);
      super.build_phase(phase);
    endfunction
  endclass

  class axi_regression_test extends axi_smoke_test;
    `uvm_component_utils(axi_regression_test)

    function new(string name, uvm_component parent);
      super.new(name, parent);
      extended_test = 1;
    endfunction
  endclass

  class axi_random_regression_test extends axi_regression_test;
    `uvm_component_utils(axi_random_regression_test)

    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      // Replace stimulus through factory.
      axi_sequence::type_id::set_type_override(axi_random_sequence::get_type());
    endfunction
  endclass
