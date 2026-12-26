  class axi_coverage extends uvm_subscriber #(axi_item);
    `uvm_component_utils(axi_coverage)
    int read_hits[2][2];
    int write_hits[3][2][2];
    int strobe_hits[16];
    bit [3:0] register_hits;
    bit misaligned_read, misaligned_write, unmapped_read, unmapped_write;

    covergroup reads_cg with function sample(bit error_response, bit stalled);
      response: coverpoint error_response;
      backpressure: coverpoint stalled;
      response_by_backpressure: cross response, backpressure;
    endgroup

    // Cross ordering, response and stalls.
    covergroup writes_cg with function sample(write_order_t order, bit error_response,
                                              bit stalled, bit [3:0] strb);
      channel_order: coverpoint order;
      response: coverpoint error_response;
      backpressure: coverpoint stalled;
      strobes: coverpoint strb;
      order_by_response_by_backpressure: cross channel_order, response, backpressure;
    endgroup

    function new(string name, uvm_component parent);
      super.new(name, parent);
      reads_cg = new();
      writes_cg = new();
    endfunction

    function void write(axi_item t);
      bit error_response;
      error_response = t.resp != 2'b00;
      if (!error_response)
        register_hits[t.addr[3:2]] = 1;
      if (t.write) begin
        write_hits[t.order][error_response][t.stalled]++;
        strobe_hits[t.strb]++;
        misaligned_write |= t.addr[1:0] != 0;
        unmapped_write |= t.addr >= 16;
        writes_cg.sample(t.order, error_response, t.stalled, t.strb);
      end else begin
        read_hits[error_response][t.stalled]++;
        misaligned_read |= t.addr[1:0] != 0;
        unmapped_read |= t.addr >= 16;
        reads_cg.sample(error_response, t.stalled);
      end
    endfunction

    function void check_regression();
      int unsigned hit = 0;
      // Count explicit coverage targets.
      foreach (read_hits[response, stall])
        if (read_hits[response][stall] == 0)
          `uvm_error("COVERAGE", $sformatf("Missing read cross %0d/%0d", response, stall))
        else hit++;
      foreach (write_hits[order, response, stall])
        if (write_hits[order][response][stall] == 0)
          `uvm_error("COVERAGE", $sformatf("Missing write cross %0d/%0d/%0d",
                                          order, response, stall))
        else hit++;
      foreach (strobe_hits[mask])
        if (strobe_hits[mask] == 0)
          `uvm_error("COVERAGE", $sformatf("Missing strobe mask %h", mask))
        else hit++;
      hit += $countones(register_hits);
      hit += $countones({misaligned_read, misaligned_write, unmapped_read, unmapped_write});
      if (register_hits != 4'b1111 ||
          !(misaligned_read && misaligned_write && unmapped_read && unmapped_write))
        `uvm_error("COVERAGE", "Missing a register or an invalid address category")
      $display("COVERAGE_TARGETS: %0d/40", hit);
      `uvm_info("COVERAGE", $sformatf("Read covergroup %.1f%%, write covergroup %.1f%%",
                                    reads_cg.get_inst_coverage(),
                                    writes_cg.get_inst_coverage()), UVM_LOW)
    endfunction
  endclass
