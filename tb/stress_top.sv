// Both runners share this checker.
interface stress_if (
    input logic clk
);
  logic rst_n, awvalid, wvalid, arvalid, bready, rready;
  logic awready, wready, arready, bvalid, rvalid, irq;
  logic [31:0] awaddr, wdata, araddr, rdata, control_value, config_value, status, events, errors;
  logic [3:0] wstrb;
  logic [1:0] bresp, rresp;
  logic done;
  int unsigned model[8], seed;
  int unsigned write_addr, write_data, byte_mask, expected_read;
  bit have_address, have_data, expect_b, expect_r;
  bit write_error, read_error, write_stalled, read_stalled;
  int reads, writes, write_order, collisions;
  bit [11:0] write_bins;
  bit [3:0] read_bins;
  bit [47:0] mask_bins;
  bit [15:0] reset_bins;
  bit [17:0] collision_bins;
  bit [7:0] w1c_bins;
  bit collision_pending;
  bit took_aw, took_w, took_ar, in_reset;
  int blocked_aw, blocked_w, blocked_ar, error_resets;
  int collision_index;

  function automatic int policy(input int addr);
    case (addr)
      0, 12, 16: return 0;
      8, 20: return 1;
      default: return 2;
    endcase
  endfunction

  responses_reset:
    assert property (@(posedge clk) !rst_n |=> !rvalid && !bvalid);
  outputs_reset:
    assert property (@(posedge clk) !rst_n |=> !irq && control_value == 0 && config_value == 0);
  hold_write_response:
    assert property (@(posedge clk) disable iff (!rst_n) bvalid && !bready |=> bvalid && $stable(bresp));
  hold_read_response:
    assert property (@(posedge clk) disable iff (!rst_n) rvalid && !rready |=> rvalid && $stable(
      {rresp, rdata}
  ));
  block_next_write:
    assert property (@(posedge clk) disable iff (!rst_n) bvalid |-> !awready && !wready);
  block_next_read:
    assert property (@(posedge clk) disable iff (!rst_n) rvalid |-> !arready);
  read_response_due:
    assert property (@(posedge clk) disable iff (!rst_n) arvalid && arready |=> rvalid);
  retire_read:
    assert property (@(posedge clk) disable iff (!rst_n) rvalid && rready |=> !rvalid);
  retire_write:
    assert property (@(posedge clk) disable iff (!rst_n) bvalid && bready |=> !bvalid);
  buffer_address:
    assert property (@(posedge clk) disable iff (!rst_n) awvalid && awready |=> !awready);
  buffer_data:
    assert property (@(posedge clk) disable iff (!rst_n) wvalid && wready |=> !wready);
  wait_for_commit:
    assert property (@(posedge clk) disable iff (!rst_n) awvalid && awready && wvalid && wready |=> !bvalid);
  wait_for_data:
    assert property (@(posedge clk) disable iff (!rst_n)
      !bvalid && !awready && wready && !wvalid |=> !bvalid && !awready && wready);
  wait_for_address:
    assert property (@(posedge clk) disable iff (!rst_n)
      !bvalid && !wready && awready && !awvalid |=> !bvalid && !wready && awready);
  paired_response_due:
    assert property (@(posedge clk) disable iff (!rst_n)
      !bvalid && !awready && !wready |=> bvalid);
  legal_bresp:
    assert property (@(posedge clk) disable iff (!rst_n) bvalid |-> bresp inside {0, 2});
  legal_rresp:
    assert property (@(posedge clk) disable iff (!rst_n) rvalid |-> rresp inside {0, 2});
  invalid_read_zero:
    assert property (@(posedge clk) disable iff (!rst_n) rvalid && rresp == 2 |-> rdata == 0);
  read_device_id:
    assert property (@(posedge clk) disable iff (!rst_n) arvalid && arready && araddr==28 |=> rdata==32'h41584901);
  snapshot_status:
    assert property (@(posedge clk) disable iff (!rst_n) arvalid && arready && araddr==4 |=> rdata==$past(
      status
  ));
  snapshot_control:
    assert property (@(posedge clk) disable iff (!rst_n) arvalid && arready && araddr==0 |=> rdata==$past(
      control_value
  ));
  snapshot_config:
    assert property (@(posedge clk) disable iff (!rst_n) arvalid && arready && araddr==16 |=> rdata==$past(
      config_value
  ));
  reject_bad_address:
    assert property (@(posedge clk) disable iff (!rst_n) arvalid && arready && (araddr>=32 || araddr[1:0]!=0) |=> rresp==2);
  accept_mapped_address:
    assert property (@(posedge clk) disable iff (!rst_n) arvalid && arready && araddr<32 && araddr[1:0]==0 |=> rresp==0);

  function automatic int random_address();
    case ($urandom_range(
        11
    ))
      8: return 3;
      9: return 'h20;
      10: return $urandom | 1;
      default: return $urandom_range(7) * 4;
    endcase
  endfunction

  // Predict from observed handshakes.
  task automatic tick();
    bit take_aw, take_w, take_ar;
    int slot;
    // Sample READY after signals settle.
    @(posedge clk);
    took_aw = 0;
    took_w  = 0;
    took_ar = 0;
    if (!rst_n) begin
      if ({awready, wready, arready} !== 0) $fatal(1, "READY during reset %0t", $time);
      if (in_reset && {bresp, rresp, rdata} !== 0) $fatal(1, "response state survived reset %0t", $time);
      if (!in_reset && ((expect_b && write_error) || (expect_r && read_error))) error_resets++;
      in_reset = 1;
      collision_pending = 0;
      have_address = 0;
      have_data = 0;
      expect_b = 0;
      expect_r = 0;
      foreach (model[i]) model[i] = 0;
      model[7] = 'h41584901;
    end else begin
      in_reset = 0;
      // READY is fully determined by what is pending.
      if ({awready, wready, arready} !== {!have_address && !expect_b, !have_data && !expect_b, !expect_r})
        $fatal(1, "READY seed=%0d time=%0t", seed, $time);
      if ({rvalid,bvalid} !== {expect_r,expect_b} || control_value!==model[0] || config_value!==model[4] ||
          irq!== (|(model[2]&model[3])))
        $fatal(1, "STATE seed=%0d time=%0t", seed, $time);
      if (expect_r) begin
        if (rdata !== expected_read || rresp !== (read_error ? 2'b10 : 2'b00))
          $fatal(1, "READ %0t", $time);
        if (rready) begin
          reads++;
          if (collision_pending) collision_bins[collision_index + read_stalled] = 1;
          read_bins[2*read_error+read_stalled] = 1;
          expect_r = 0;
        end else read_stalled = 1;
      end
      if (expect_b) begin
        if (bresp !== (write_error ? 2'b10 : 2'b00)) $fatal(1, "BRESP %0t", $time);
        if (bready) begin
          writes++;
          write_bins[4*write_order+2*write_error+write_stalled] = 1;
          expect_b = 0;
        end else write_stalled = 1;
      end
      blocked_aw += int'(awvalid && !awready);
      blocked_w  += int'(wvalid && !wready);
      blocked_ar += int'(arvalid && !arready);
      take_aw = awvalid && awready;
      take_w  = wvalid && wready;
      take_ar = arvalid && arready;
      took_aw = take_aw;
      took_w  = take_w;
      took_ar = take_ar;
      // Reads see precommit data.
      if (take_ar) begin
        expect_r = 1;
        read_stalled = 0;
        read_error = (araddr >= 32 || araddr[1:0] != 0);
        expected_read = read_error ? 0 : (araddr == 4 ? status : model[araddr[4:2]]);
        collision_pending = have_address && have_data && write_addr == araddr && !read_error;
        if (collision_pending) begin
          collisions++;
          collision_index = 6*policy(write_addr) + 2*write_order;
        end
      end
      if (have_address && have_data) begin
        have_address = 0;
        have_data = 0;
        expect_b = 1;
        write_stalled = 0;
        write_error = 0;
        slot = write_addr >> 2;
        case (write_addr)
          0, 12, 16: model[slot] = (model[slot] & ~byte_mask) | (write_data & byte_mask);
          8, 20: begin
            bit clear_bit, set_bit;
            clear_bit = write_data[0] && byte_mask[0];
            set_bit = (slot == 2) ? events[0] : errors[0];
            if (model[slot][0])
              w1c_bins[4*(slot == 5) + 2*clear_bit + set_bit] = 1;
            model[slot] &= ~(write_data & byte_mask);
          end
          default: write_error = 1;
        endcase
      end
      // Hardware sets override clears.
      model[2] |= events;
      model[5] |= errors;
      model[6] += done;
      // First handshake determines write order.
      if (!have_address && !have_data && (take_aw || take_w)) begin
        if (take_aw && take_w) write_order = 0;
        else if (take_aw) write_order = 1;
        else write_order = 2;
      end
      if (take_aw) begin
        have_address = 1;
        write_addr   = awaddr;
      end
      if (take_w) begin
        have_data  = 1;
        write_data = wdata;
        for (int i = 0; i < 4; i++) byte_mask[8*i+:8] = {8{wstrb[i]}};
      end
    end
    @(negedge clk);
  endtask
  task automatic reset_bus();
    rst_n = 0;
    awvalid = 0;
    wvalid = 0;
    arvalid = 0;
    bready = 0;
    rready = 0;
    done = 0;
    events = 0;
    errors = 0;
    status = 0;
    tick();
    if (in_reset) tick();
    rst_n = 1;
  endtask

  // Requests are raised whenever a channel is free and then held until accepted,
  // so new requests wait behind pending ones on all three channels. Resets hit
  // any state. The model in tick() checks every clock.
  task automatic saturate(input int cycles);
    blocked_aw = 0;
    blocked_w = 0;
    blocked_ar = 0;
    error_resets = 0;
    for (int i = 0; i < cycles; i++) begin
      if (!awvalid && $urandom_range(3) != 0) begin
        awvalid = 1;
        awaddr  = random_address();
      end
      if (!wvalid && $urandom_range(3) != 0) begin
        wvalid = 1;
        wdata  = $urandom;
        wstrb  = 4'($urandom);
      end
      if (!arvalid && $urandom_range(3) != 0) begin
        arvalid = 1;
        araddr  = random_address();
      end
      bready = 1'($urandom);
      rready = 1'($urandom);
      events = $urandom;
      errors = $urandom;
      status = $urandom;
      done   = 1'($urandom);
      if ($urandom_range(99) == 0) reset_bus();
      else begin
        tick();
        if (took_aw) awvalid = 0;
        if (took_w) wvalid = 0;
        if (took_ar) arvalid = 0;
      end
    end
    if (blocked_aw < 100 || blocked_w < 100 || blocked_ar < 100 || error_resets < 3)
      $fatal(1, "Weak saturation: aw=%0d w=%0d ar=%0d error_resets=%0d",
             blocked_aw, blocked_w, blocked_ar, error_resets);
    reset_bus();
  endtask
  task automatic run_bus();
    int aw_delay, w_delay, ar_delay, cycle;
    string summary;
    if (!$value$plusargs("CASE=%d", seed)) seed = 1;
    reset_bus();
    // Vary reset timing per channel.
    for (int delay = 0; delay < 4; delay++)
      for (int reset_case = 0; reset_case < 4; reset_case++) begin
        awvalid = (reset_case == 0 || reset_case == 2);
        wvalid  = (reset_case == 1 || reset_case == 2);
        arvalid = reset_case == 3;
        awaddr  = 0;
        araddr  = 0;
        wdata   = '1;
        wstrb   = 15;
        tick();
        awvalid = 0;
        wvalid  = 0;
        arvalid = 0;
        if (reset_case == 2) tick();
        repeat (delay) tick();
        case (reset_case)
          0: if (!have_address || have_data) $fatal(1, "expected AW only");
          1: if (!have_data || have_address) $fatal(1, "expected W only");
          2: if (!bvalid) $fatal(1, "expected stalled B");
          3: if (!rvalid) $fatal(1, "expected stalled R");
        endcase
        reset_bins[4*reset_case+delay] = 1;
        reset_bus();
      end
    // Cross the 16-bit carry.
    if (seed == 101) begin
      done = 1;
      repeat (65535) tick();
    end
    for (int pair = 0; pair < 1024; pair++) begin
      awaddr = random_address();
      araddr = random_address();
      wdata = $urandom;
      wstrb = 4'($urandom);
      aw_delay = $urandom_range(3);
      w_delay = $urandom_range(3);
      ar_delay = $urandom_range(5);
      if ($urandom_range(3) == 0) begin
        araddr   = awaddr;
        ar_delay = (aw_delay > w_delay ? aw_delay : w_delay) + 1;
      end
      if (seed == 101 && pair < 2) begin
        araddr = 24;
        ar_delay = 0;
      end
      cycle = 0;
      do begin
        awvalid = (cycle == aw_delay);
        wvalid = (cycle == w_delay);
        arvalid = (cycle == ar_delay);
        bready = 1'($urandom);
        rready = 1'($urandom);
        events = $urandom;
        errors = $urandom;
        status = $urandom;
        done = 1'($urandom);
        if (seed == 101 && pair < 2) done = (pair == 0 && cycle == 0);
        tick();
        cycle++;
        if (cycle > 100) $fatal(1, "timeout");
      end while (cycle <= aw_delay || cycle <= w_delay || cycle <= ar_delay || have_address ||
                 have_data || expect_b || expect_r);
      mask_bins[16*policy(awaddr)+int'(wstrb)] = 1;
    end
    awvalid = 0;
    wvalid  = 0;
    arvalid = 0;
    tick();
    if (reads != 1024 || writes != 1024 || collisions == 0 || !(&reset_bins))
      $fatal(1, "Incomplete traffic: reads=%0d writes=%0d collisions=%0d resets=%h",
             reads, writes, collisions, reset_bins);
    if (have_address || have_data || expect_b || expect_r)
      $fatal(1, "Pending at drain: AW=%b W=%b B=%b R=%b", have_address, have_data, expect_b, expect_r);
    reset_bus();
    tick();
    // The reported counts and bins describe the paired traffic above only.
    summary = $sformatf("STRESS_PASS %0d %0d %0d %0d %h %h %h %h %h %h", seed, reads, writes, collisions,
                        write_bins, read_bins, mask_bins, reset_bins, collision_bins, w1c_bins);
    saturate(6000);
    $display("SATURATION_PASS blocked aw=%0d w=%0d ar=%0d, resets on an error response=%0d",
             blocked_aw, blocked_w, blocked_ar, error_resets);
    $display("%s", summary);
  endtask
endinterface

module stress_top;
  bit clk;
  always #5 clk = ~clk;
  stress_if s (clk);
  axi_lite_peripheral dut (
      .clk(clk),
      .rst_n(s.rst_n),
      .status_i(s.status),
      .interrupt_set_i(s.events),
      .error_set_i(s.errors),
      .transfer_done_i(s.done),
      .control_o(s.control_value),
      .configuration_o(s.config_value),
      .irq_o(s.irq),
      .awaddr(s.awaddr),
      .wdata(s.wdata),
      .araddr(s.araddr),
      .wstrb(s.wstrb),
      .awvalid(s.awvalid),
      .wvalid(s.wvalid),
      .arvalid(s.arvalid),
      .bready(s.bready),
      .rready(s.rready),
      .awready(s.awready),
      .wready(s.wready),
      .arready(s.arready),
      .bvalid(s.bvalid),
      .rvalid(s.rvalid),
      .bresp(s.bresp),
      .rresp(s.rresp),
      .rdata(s.rdata)
  );
  // White-box assertions only.
  counter_step:
    assert property (@(posedge clk) disable iff (!s.rst_n)
      s.done |=> dut.performance_counter == $past(dut.performance_counter) + 1);
  counter_hold:
    assert property (@(posedge clk) disable iff (!s.rst_n)
      !s.done |=> $stable(dut.performance_counter));
  masked_irq:
    assert property (@(posedge clk) disable iff (!s.rst_n)
      s.irq == (|(dut.interrupt_status & dut.interrupt_enable)));
  set_interrupt:
    assert property (@(posedge clk) disable iff (!s.rst_n)
      (|s.events) |=> (dut.interrupt_status & $past(s.events)) == $past(s.events));
  set_error:
    assert property (@(posedge clk) disable iff (!s.rst_n)
      (|s.errors) |=> (dut.error_status & $past(s.errors)) == $past(s.errors));
  clear_interrupt:
    assert property (@(posedge clk) disable iff (!s.rst_n)
      (|dut.clear_irq) |=> (dut.interrupt_status & $past(dut.clear_irq & ~s.events)) == 0);
  clear_error:
    assert property (@(posedge clk) disable iff (!s.rst_n)
      (|dut.clear_err) |=> (dut.error_status & $past(dut.clear_err & ~s.errors)) == 0);
  snapshot_counter:
    assert property (@(posedge clk) disable iff (!s.rst_n)
      s.arvalid && s.arready && s.araddr == 24 |=> s.rdata == $past(dut.performance_counter));

`ifdef WITH_UVM
  import uvm_pkg::*;
  `include "uvm_macros.svh"
  class stress_test extends uvm_test;
    `uvm_component_utils(stress_test)
    virtual stress_if bus;
    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction
    task run_phase(uvm_phase phase);
      phase.raise_objection(this);
      if (!uvm_config_db#(virtual stress_if)::get(this, "", "vif", bus))
        `uvm_fatal("BUS", "No interface")
      bus.run_bus();
      phase.drop_objection(this);
    endtask
  endclass
  initial begin
    uvm_config_db#(virtual stress_if)::set(null, "*", "vif", s);
    run_test("stress_test");
  end
`else
  initial begin
    s.run_bus();
    $finish;
  end
`endif
endmodule
