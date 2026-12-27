  class axi_duplex_test extends uvm_test;
    `uvm_component_utils(axi_duplex_test)
    axi_duplex_env env;
    virtual axi_lite_if bus;
    int unsigned planned_w, planned_r, aborted_w, aborted_r;

    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if (!uvm_config_db#(virtual axi_lite_if)::get(this, "", "bus", bus))
        `uvm_fatal("CONFIG", "Missing AXI interface")
      env = axi_duplex_env::type_id::create("env", this);
    endfunction

    function void configure(axi_duplex_request item, bit direction, bit [31:0] addr,
                            bit [31:0] data = 0, bit [3:0] strb = 0,
                            write_order_t order = SAME_CYCLE,
                            int unsigned delay_cycles = 0, int unsigned hold_cycles = 0);
      item.write = direction;
      item.addr = addr;
      item.data = data;
      item.strb = strb;
      item.order = order;
      item.delay_cycles = delay_cycles;
      item.hold_cycles = hold_cycles;
    endfunction

    function axi_duplex_sequence make_seq(bit direction, bit [31:0] addr,
                                          bit [31:0] data = 0, bit [3:0] strb = 0,
                                          write_order_t order = SAME_CYCLE,
                                          int unsigned delay_cycles = 0,
                                          int unsigned hold_cycles = 0);
      axi_duplex_sequence seq = new("lane_stimulus");
      configure(seq.batch.requests[0], direction, addr, data, strb, order,
                delay_cycles, hold_cycles);
      return seq;
    endfunction

    function void check_batch(axi_duplex_sequence seq, bit direction, bit abort_expected);
      if (seq == null) return;
      if (seq.batch.aborted != abort_expected ||
          seq.batch.completed != (abort_expected ? 0 : seq.batch.count))
        `uvm_fatal("COMPLETION", "Unexpected batch completion status")
      if (direction) begin
        planned_w += seq.batch.completed;
        if (abort_expected) aborted_w++;
      end else begin
        planned_r += seq.batch.completed;
        if (abort_expected) aborted_r++;
      end
    endfunction

    task run_pair(axi_duplex_sequence wseq, axi_duplex_sequence rseq);
      // Separate sequencers run concurrently.
      fork
        begin
          if (wseq != null) wseq.start(env.write_agent.sequencer);
        end
        begin
          if (rseq != null) rseq.start(env.read_agent.sequencer);
        end
      join
      check_batch(wseq, 1, 0);
      check_batch(rseq, 0, 0);
    endtask

    function bit reached_window(int window);
      case (window)
        0: return env.scoreboard.aw_seen && !env.scoreboard.w_seen;
        1: return env.scoreboard.w_seen && !env.scoreboard.aw_seen;
        2: return env.scoreboard.aw_seen && env.scoreboard.w_seen;
        3: return bus.rvalid && !bus.rready;
        4: return bus.bvalid && !bus.bready;
        5: return bus.bvalid && !bus.bready && bus.rvalid && !bus.rready;
        default: return 0;
      endcase
    endfunction

    task reset_case(int window);
      axi_duplex_sequence wseq, rseq;
      // Establish nonzero register state.
      run_pair(make_seq(1, 0, 32'hffff_ffff, 4'hf), null);
      run_pair(null, make_seq(0, 0));
      // Windows 3 and 4 abort an error response, so its code must clear too.
      if (window != 3)
        wseq = make_seq(1, window == 4 ? 32'h40 : 0, 32'h7654_3210, 4'hf,
                        window == 0 ? ADDRESS_FIRST : (window == 1 ? DATA_FIRST : SAME_CYCLE),
                        0, 12);
      if (window == 3 || window == 5)
        rseq = make_seq(0, window == 3 ? 32'h40 : 0, 0, 0, SAME_CYCLE, 0, 12);
      fork
        begin
          if (wseq != null) wseq.start(env.write_agent.sequencer);
        end
        begin
          if (rseq != null) rseq.start(env.read_agent.sequencer);
        end
        begin
          // Trigger reset from observations.
          do @(negedge bus.clk); while (!reached_window(window));
          bus.rst_n = 0;
          repeat (3) @(negedge bus.clk);
          bus.rst_n = 1;
        end
      join
      check_batch(wseq, 1, 1);
      check_batch(rseq, 0, 1);
      if (!env.scoreboard.reset_windows[window])
        `uvm_fatal("RESET_WINDOW", $sformatf("Reset window %0d not observed", window))
      // Read every cleared register.
      for (int i = 0; i < 4; i++)
        run_pair(null, make_seq(0, 32'(i * 4)));
      // Verify traffic after reset.
      run_pair(make_seq(1, 0, 32'h1357_9bdf, 4'hf), null);
      run_pair(null, make_seq(0, 0));
    endtask

    task run_phase(uvm_phase phase);
      axi_duplex_sequence wseq, rseq;
      bit [31:0] addr, read_addr, data;
      bit [3:0] strb;
      write_order_t order;
      phase.raise_objection(this);
      wait (bus.rst_n);
      @(negedge bus.clk);

      // Exercise every register bit.
      for (int i = 0; i < 4; i++) begin
        run_pair(make_seq(1, 32'(i * 4), '1, 4'hf), null);
        run_pair(null, make_seq(0, 32'(i * 4)));
        run_pair(make_seq(1, 32'(i * 4), 0, 4'hf), null);
        run_pair(null, make_seq(0, 32'(i * 4)));
      end

      // Toggle high address bits.
      run_pair(make_seq(1, 32'hffff_ffff, '1, 4'hf), make_seq(0, 32'hffff_ffff));
      run_pair(make_seq(1, 32'h10, 0, 0), make_seq(0, 32'h10));
      run_pair(make_seq(1, 32'h1, '1, 4'hf), make_seq(0, 32'h1));
      run_pair(make_seq(1, 0, 0, 0), make_seq(0, 0));

      // Align reads with commits.
      for (int i = 0; i < 3; i++) begin
        order = write_order_t'(i);
        run_pair(make_seq(1, 0, 0, 4'hf), null);
        run_pair(make_seq(1, 0, 32'hffff_ffff, 4'hf, order, 0, 4),
                 make_seq(0, 0, 0, 0, SAME_CYCLE, i == 0 ? 1 : 4, 4));
        run_pair(null, make_seq(0, 0));
      end
      run_pair(make_seq(1, 4, 32'habcd_1234, 4'hf), make_seq(0, 8, 0, 0, SAME_CYCLE, 1));

      // Offer blocked second requests.
      wseq = make_seq(1, 8, 32'hffff_ffff, 4'hf, SAME_CYCLE, 0, 8);
      rseq = make_seq(0, 4, 0, 0, SAME_CYCLE, 0, 8);
      wseq.batch.count = 2;
      rseq.batch.count = 2;
      configure(wseq.batch.requests[1], 1, 12, 32'h5555_aaaa, 4'hf);
      configure(rseq.batch.requests[1], 0, 12);
      run_pair(wseq, rseq);

      // Vary both channel schedules.
      for (int i = 0; i < 64; i++) begin
        addr = 32'($urandom_range(4, 0) * 4);
        read_addr = 32'($urandom_range(4, 0) * 4);
        data = $urandom();
        strb = 4'($urandom());
        order = write_order_t'($urandom_range(2, 0));
        wseq = make_seq(1, addr, data, strb, order, $urandom_range(2, 0), $urandom_range(4, 0));
        rseq = make_seq(0, read_addr, 0, 0, SAME_CYCLE, $urandom_range(5, 0), $urandom_range(4, 0));
        run_pair(wseq, rseq);
      end
      for (int i = 0; i < 6; i++)
        reset_case(i);

      // Reconcile independent driver totals.
      if (env.scoreboard.writes != planned_w || env.scoreboard.reads != planned_r ||
          env.scoreboard.aborted_w != aborted_w || env.scoreboard.aborted_r != aborted_r ||
          env.write_agent.driver.issued != planned_w + aborted_w ||
          env.read_agent.driver.issued != planned_r + aborted_r)
        `uvm_fatal("ACCOUNTING", "Driver, sequence and scoreboard disagree")
      if (planned_w != 97 || planned_r != 121 || aborted_w != 5 || aborted_r != 2)
        `uvm_fatal("PLAN", "Unexpected duplex plan counts")
      phase.drop_objection(this);
    endtask
  endclass
