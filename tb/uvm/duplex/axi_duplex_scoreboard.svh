  class axi_duplex_scoreboard extends uvm_subscriber #(axi_pin_sample);
    `uvm_component_utils(axi_duplex_scoreboard)
    uvm_analysis_imp_duplex_intent #(axi_duplex_request, axi_duplex_scoreboard) intent_export;
    axi_duplex_request write_intents[$], read_intents[$];
    bit [31:0] model[4];
    bit aw_seen, w_seen, expect_b, expect_r, reset_active;
    bit [31:0] saved_addr, saved_data, expected_read;
    bit [3:0] saved_strb;
    bit [1:0] expected_bresp, expected_rresp;
    int unsigned tick, aw_tick, w_tick, b_stalls, r_stalls;
    int unsigned issued_w, issued_r, writes, reads, aborted_w, aborted_r;
    int unsigned dual_cycles, changed_collisions, reset_events;
    bit [5:0] reset_windows;
    bit [2:0] blocked_channels, collision_orders;
    bit different_collision, dual_pending, triple_accept;

    function new(string name, uvm_component parent);
      super.new(name, parent);
      intent_export = new("intent_export", this);
    endfunction

    function void write_duplex_intent(axi_duplex_request item);
      if (item.write) begin
        write_intents.push_back(item);
        issued_w++;
      end else begin
        read_intents.push_back(item);
        issued_r++;
      end
    endfunction

    function bit mapped(bit [31:0] addr);
      return addr inside {32'h0, 32'h4, 32'h8, 32'hc};
    endfunction

    function bit [31:0] byte_mask(bit [3:0] strb);
      return {{8{strb[3]}}, {8{strb[2]}}, {8{strb[1]}}, {8{strb[0]}}};
    endfunction

    function void reset_model(axi_pin_sample pins);
      // Observe aborted request stages.
      if (!reset_active) begin
        if (write_intents.size() || read_intents.size()) begin
          reset_events++;
          if (expect_b && expect_r && pins.bvalid && pins.rvalid)
            reset_windows[5] = 1;
          else if (expect_b && pins.bvalid) reset_windows[4] = 1;
          else if (expect_r && pins.rvalid) reset_windows[3] = 1;
          else if (aw_seen && w_seen) reset_windows[2] = 1;
          else if (w_seen) reset_windows[1] = 1;
          else if (aw_seen) reset_windows[0] = 1;
        end
        aborted_w += write_intents.size();
        aborted_r += read_intents.size();
      end else if ({pins.bvalid, pins.rvalid, pins.bresp, pins.rresp, pins.rdata} !== '0)
        `uvm_error("RESET_RESPONSE", "Response state survived reset")
      if ({pins.awready, pins.wready, pins.arready} !== '0)
        `uvm_error("RESET_READY", "Ready asserted during reset")
      write_intents.delete();
      read_intents.delete();
      foreach (model[i]) model[i] = 0;
      aw_seen = 0;
      w_seen = 0;
      expect_b = 0;
      expect_r = 0;
      b_stalls = 0;
      r_stalls = 0;
      reset_active = 1;
    endfunction

    function void write(axi_pin_sample pins);
      bit commit_now, accept_aw, accept_w, accept_ar;
      bit [31:0] mask, next_data;
      write_order_t order;
      axi_duplex_request item;
      tick++;
      if (!pins.rst_n) begin
        reset_model(pins);
        return;
      end
      reset_active = 0;

      // Check available channel capacity.
      if (pins.awready !== (!aw_seen && !expect_b) ||
          pins.wready !== (!w_seen && !expect_b) ||
          pins.arready !== !expect_r)
        `uvm_fatal("CAPACITY", "Unexpected channel readiness")
      if (pins.bvalid !== expect_b || pins.rvalid !== expect_r)
        `uvm_fatal("RESPONSE_TIMING", "Unexpected response timing")
      if (expect_b && pins.bresp !== expected_bresp)
        `uvm_error("B_RESP", "Write response mismatch")
      if (expect_r && (pins.rresp !== expected_rresp || pins.rdata !== expected_read))
        `uvm_error("R_DATA", $sformatf("Expected data=%h resp=%b, got data=%h resp=%b",
                                    expected_read, expected_rresp, pins.rdata, pins.rresp))
      if (expect_b && expect_r) begin
        dual_pending = 1;
        dual_cycles++;
      end
      if (expect_b && pins.awvalid && !pins.awready) blocked_channels[0] = 1;
      if (expect_b && pins.wvalid && !pins.wready) blocked_channels[1] = 1;
      if (expect_r && pins.arvalid && !pins.arready) blocked_channels[2] = 1;

      commit_now = aw_seen && w_seen;
      accept_aw = pins.awvalid && pins.awready;
      accept_w = pins.wvalid && pins.wready;
      accept_ar = pins.arvalid && pins.arready;
      if (accept_aw && accept_w && accept_ar) triple_accept = 1;

      // Retire only accepted responses.
      if (expect_b) begin
        if (pins.bready) begin
          if (!write_intents.size())
            `uvm_fatal("INTENT", "Write response lacks intent")
          item = write_intents.pop_front();
          if (b_stalls != item.hold_cycles)
            `uvm_error("STALL", "Wrong write stall length")
          expect_b = 0;
          b_stalls = 0;
          writes++;
        end else b_stalls++;
      end
      if (expect_r) begin
        if (pins.rready) begin
          if (!read_intents.size())
            `uvm_fatal("INTENT", "Read response lacks intent")
          item = read_intents.pop_front();
          if (r_stalls != item.hold_cycles)
            `uvm_error("STALL", "Wrong read stall length")
          expect_r = 0;
          r_stalls = 0;
          reads++;
        end else r_stalls++;
      end

      // Sample reads before commits.
      if (accept_ar) begin
        if (!read_intents.size())
          `uvm_fatal("INTENT", "Read address lacks intent")
        if (pins.araddr !== read_intents[0].addr)
          `uvm_error("INTENT", "Read address mismatch")
        expected_rresp = mapped(pins.araddr) ? 2'b00 : 2'b10;
        expected_read = mapped(pins.araddr) ? model[pins.araddr[3:2]] : 32'b0;
        expect_r = 1;
      end

      // Commit previously accepted halves.
      if (commit_now) begin
        if (!write_intents.size())
          `uvm_fatal("INTENT", "Write commit lacks intent")
        order = aw_tick == w_tick ? SAME_CYCLE :
                (aw_tick < w_tick ? ADDRESS_FIRST : DATA_FIRST);
        if (order != write_intents[0].order)
          `uvm_error("ORDER", "Write channel order mismatch")
        expected_bresp = mapped(saved_addr) ? 2'b00 : 2'b10;
        if (mapped(saved_addr)) begin
          mask = byte_mask(saved_strb);
          next_data = (model[saved_addr[3:2]] & ~mask) | (saved_data & mask);
          if (accept_ar && mapped(pins.araddr)) begin
            if (pins.araddr == saved_addr && next_data != model[saved_addr[3:2]]) begin
              collision_orders[order] = 1;
              changed_collisions++;
            end else if (pins.araddr != saved_addr)
              different_collision = 1;
          end
          model[saved_addr[3:2]] = next_data;
        end
        expect_b = 1;
        aw_seen = 0;
        w_seen = 0;
      end

      // Record independent write handshakes.
      if (accept_aw) begin
        if (!write_intents.size())
          `uvm_fatal("INTENT", "Write address lacks intent")
        if (pins.awaddr !== write_intents[0].addr)
          `uvm_error("INTENT", "Write address mismatch")
        saved_addr = pins.awaddr;
        aw_seen = 1;
        aw_tick = tick;
      end
      if (accept_w) begin
        if (!write_intents.size())
          `uvm_fatal("INTENT", "Write data lacks intent")
        if (pins.wdata !== write_intents[0].data || pins.wstrb !== write_intents[0].strb)
          `uvm_error("INTENT", "Write payload mismatch")
        saved_data = pins.wdata;
        saved_strb = pins.wstrb;
        w_seen = 1;
        w_tick = tick;
      end
    endfunction

    function void check_phase(uvm_phase phase);
      int unsigned targets;
      super.check_phase(phase);
      targets = $countones(reset_windows) + $countones(blocked_channels) +
                $countones(collision_orders) + int'(different_collision) +
                int'(dual_pending) + int'(triple_accept);
      $display("DUPLEX_TARGETS: %0d/15 reset=%h blocked=%b collisions=%b", targets,
               reset_windows, blocked_channels, collision_orders);
      if (targets != 15 || reset_events != 6)
        `uvm_error("COVERAGE", "Missing duplex coverage target")
      if (write_intents.size() || read_intents.size() || aw_seen || w_seen ||
          expect_b || expect_r || issued_w != writes + aborted_w ||
          issued_r != reads + aborted_r)
        `uvm_error("ACCOUNTING", "Incomplete duplex transaction accounting")
      $display("DUPLEX_PASS reads=%0d writes=%0d aborted_r=%0d aborted_w=%0d dual_cycles=%0d changed_collisions=%0d resets=%0d",
               reads, writes, aborted_r, aborted_w, dual_cycles, changed_collisions, reset_events);
    endfunction
  endclass
