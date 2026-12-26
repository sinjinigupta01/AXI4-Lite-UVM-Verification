  class axi_scoreboard extends uvm_subscriber #(axi_item);
    `uvm_component_utils(axi_scoreboard)
    bit [31:0] model [4];
    int reads, writes;
    int unsigned matched;
    axi_item pending_intent[$];
    uvm_analysis_imp_intent #(axi_item, axi_scoreboard) intent_export;

    function new(string name, uvm_component parent);
      super.new(name, parent);
      intent_export = new("intent_export", this);
    endfunction

    function void write_intent(axi_item t);
      pending_intent.push_back(t);
    endfunction

    function void check_intent(axi_item t);
      axi_item expected;
      // Match independently observed responses.
      if (pending_intent.size() == 0) begin
        `uvm_error("AXI_INTENT", "Unexpected bus transaction")
        return;
      end
      expected = pending_intent.pop_front();
      if (t.write !== expected.write || t.addr !== expected.addr ||
          t.stalled !== expected.stalled ||
          (expected.write && (t.data !== expected.data ||
                              t.strb !== expected.strb ||
                              t.order !== expected.order))) begin
        `uvm_error("AXI_INTENT", $sformatf(
          "expected write=%b addr=%h data=%h strb=%h order=%0d stall=%b; observed write=%b addr=%h data=%h strb=%h order=%0d stall=%b",
          expected.write, expected.addr, expected.data, expected.strb, expected.order,
          expected.stalled, t.write, t.addr, t.data, t.strb, t.order, t.stalled))
      end else
        matched++;
    endfunction

    function void check_phase(uvm_phase phase);
      super.check_phase(phase);
      if (pending_intent.size() != 0)
        `uvm_error("AXI_PENDING", $sformatf("%0d unmatched requests", pending_intent.size()))
    endfunction

    function void write(axi_item t);
      int index;
      bit legal;
      bit [1:0] expected_resp;
      bit [31:0] expected_data, mask;
      check_intent(t);
      // Model actual accepted writes.
      legal = t.addr inside {32'h0, 32'h4, 32'h8, 32'hc};
      index = int'(t.addr[3:2]);
      expected_resp = legal ? 2'b00 : 2'b10;
      if (t.resp !== expected_resp)
        `uvm_error("RESP", $sformatf("addr=%h write=%b expected=%b saw=%b",
                                    t.addr, t.write, expected_resp, t.resp))
      if (t.write) begin
        writes++;
        if (legal) begin
          mask = {{8{t.strb[3]}}, {8{t.strb[2]}}, {8{t.strb[1]}}, {8{t.strb[0]}}};
          model[index] = (model[index] & ~mask) | (t.data & mask);
        end
      end else begin
        reads++;
        expected_data = legal ? model[index] : 32'b0;
        if (t.data !== expected_data)
          `uvm_error("DATA", $sformatf("addr=%h expected=%h saw=%h",
                                      t.addr, expected_data, t.data))
      end
    endfunction
  endclass
