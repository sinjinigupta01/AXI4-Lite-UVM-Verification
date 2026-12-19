// Base proof allows indefinite stalls.
// Prove response production and retention.
reg past_valid = 0;
reg pending_a, pending_w, pending_r;
always @(posedge clk) begin
  past_valid <= 1;
  // Start from reset.
  if (!past_valid) assume(!rst_n);
  if (!rst_n) begin
    pending_r <= 0;
    pending_a <= 0;
    pending_w <= 0;
  end else begin
    if (arvalid && arready) pending_r <= 1;
    if (rvalid && rready) pending_r <= 0;
    if (awvalid && awready) pending_a <= 1;
    if (wvalid && wready) pending_w <= 1;
    if (bvalid && bready) begin
      pending_a <= 0;
      pending_w <= 0;
    end
    if (past_valid) begin
      assert(pending_r == rvalid);
      assert(arready == !pending_r);
      assert(awready == !pending_a);
      assert(wready == !pending_w);
      // Track each accepted half.
      assert(pending_a == (have_aw || bvalid));
      assert(pending_w == (have_w || bvalid));
      assert(!(have_aw && bvalid));
      assert(!(have_w && bvalid));
    end
  end
  if (past_valid && !$past(rst_n)) begin
    assert(!rvalid && !bvalid && !have_aw && !have_w);
    assert(!(control_o | configuration_o | interrupt_status | error_status |
             interrupt_enable | performance_counter));
  end
  if (past_valid && $past(rst_n)) begin
    if (rst_n) begin
      // Require stable stalled requests.
      if ($past(awvalid && !awready)) assume(awvalid && awaddr == $past(awaddr));
      if ($past(wvalid && !wready)) assume(wvalid && {wdata,wstrb} == $past({wdata,wstrb}));
      if ($past(arvalid && !arready)) assume(arvalid && araddr == $past(araddr));
    end
    assert(rvalid == $past((arvalid && arready) || (rvalid && !rready)));
    assert(bvalid == $past((have_aw && have_w) || (bvalid && !bready)));
    if ($past(rvalid && !rready)) assert({rdata,rresp} == $past({rdata,rresp}));
    if ($past(bvalid && !bready)) assert(bresp == $past(bresp));
    if ($past(awready && awvalid)) assert(have_aw && address_q == $past(awaddr));
    if ($past(wready && wvalid)) assert(have_w && {data_q,strobe_q} == $past({wdata,wstrb}));
    if ($past(have_aw && !have_w)) assert(have_aw && address_q == $past(address_q));
    if ($past(have_w && !have_aw)) assert(have_w && {data_q,strobe_q} == $past({data_q,strobe_q}));
    if ($past(commit)) assert(bresp == ($past(address_q == 0 || address_q == 8 ||
      address_q == 12 || address_q == 16 || address_q == 20) ? 0 : 2));
    if ($past(arvalid && arready)) begin
      assert(rresp == ($past(araddr[31:5] == 0 && araddr[1:0] == 0) ? 0 : 2));
      if (rresp == 2) assert(rdata == 0);
      if ($past(araddr == 8)) assert(rdata == $past(interrupt_status));
      if ($past(araddr == 12)) assert(rdata == $past(interrupt_enable));
      if ($past(araddr == 16)) assert(rdata == $past(configuration_o));
      if ($past(araddr == 20)) assert(rdata == $past(error_status));
      if ($past(araddr == DEVICE_ID)) assert(rdata == 32'h41584901);
      if ($past(araddr == STATUS)) assert(rdata == $past(status_i));
      if ($past(araddr == CONTROL)) assert(rdata == $past(control_o));
      if ($past(araddr == PERFORMANCE_COUNTER)) assert(rdata == $past(performance_counter));
    end
    assert(performance_counter == $past(performance_counter) + $past(transfer_done_i));
    assert(irq_o == |(interrupt_status & interrupt_enable));
    for (integer lane=0;lane<4;lane=lane+1) begin
      assert(control_o[8*lane+:8] == ($past(commit && address_q==0 && strobe_q[lane]) ?
        $past(data_q[8*lane+:8]) : $past(control_o[8*lane+:8])));
      assert(configuration_o[8*lane+:8] == ($past(commit && address_q==16 && strobe_q[lane]) ?
        $past(data_q[8*lane+:8]) : $past(configuration_o[8*lane+:8])));
      assert(interrupt_enable[8*lane+:8] == ($past(commit && address_q==12 && strobe_q[lane]) ?
        $past(data_q[8*lane+:8]) : $past(interrupt_enable[8*lane+:8])));
      // Decode sticky lanes independently.
      assert(interrupt_status[8*lane+:8] == ($past(interrupt_set_i[8*lane+:8]) |
        ($past(interrupt_status[8*lane+:8]) & ($past(have_aw && have_w && address_q==8 && strobe_q[lane]) ?
          ~$past(data_q[8*lane+:8]) : 8'hff))));
      assert(error_status[8*lane+:8] == ($past(error_set_i[8*lane+:8]) |
        ($past(error_status[8*lane+:8]) & ($past(have_aw && have_w && address_q==20 && strobe_q[lane]) ?
          ~$past(data_q[8*lane+:8]) : 8'hff))));
    end
`ifndef FAIR
    // Exercise simultaneous response stalls.
    cover(rst_n && bvalid && !bready && rvalid && !rready);
    cover(commit && arready && arvalid && araddr == address_q && araddr == 0);
    cover(rst_n && |(clear_irq & interrupt_set_i));
    cover(!rst_n && have_w && !have_aw);
    cover(!rst_n && have_aw && !have_w);
    cover(!rst_n && bvalid && rvalid);
    if (rst_n) begin
      cover(have_aw && !have_w && wvalid && wready);
      cover(have_w && !have_aw && awvalid && awready);
      cover(commit && address_q == DEVICE_ID && strobe_q == 15 && data_q == 0);
      cover(commit && address_q == CONTROL && strobe_q == 5 && data_q == '1 && control_o == 0);
      cover(commit && |(clear_err & error_set_i));
      cover(rvalid && rready && rresp == SLVERR && bvalid && bready && bresp == SLVERR);
    end
`endif
  end
end

`ifdef FAIR
  `include "progress.svh"
`endif
