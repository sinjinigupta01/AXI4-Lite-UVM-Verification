module axi_peripheral_tb;
  bit clk, rst_n, awvalid, wvalid, arvalid, bready, rready, transfer_done_i;
  bit [31:0] awaddr, wdata, araddr, status_i, interrupt_set_i, error_set_i;
  bit [3:0] wstrb;
  wire awready, wready, arready, bvalid, rvalid, irq_o;
  wire [31:0] control_o, configuration_o, rdata;
  wire [1:0] bresp, rresp;
  int reads, writes;
  axi_lite_peripheral dut (.*);
  always #5 clk = !clk;
  initial #100000 $fatal(1, "watchdog");

  task automatic tick;
    @(negedge clk);
  endtask

  task automatic check(input logic ok, input string tag);
    if (ok !== 1'b1)
      $fatal(1, "%s t=%0t ar=%h read=%h/%b aw=%h b=%b", tag, $time, araddr, rdata, rresp, awaddr, bresp);
  endtask

  task automatic reset_dut;
    rst_n = 0;
    tick();
    check(!rvalid && !bvalid && !awready && !wready && !arready && !irq_o, "reset");
    rst_n = 1;
    tick();
    check(awready && wready && arready && !rvalid && !bvalid, "restart");
  endtask

  task automatic rd(input bit [31:0] addr, expected, input bit [1:0] resp = 0);
    check(arready, "AR ready");
    araddr  = addr;
    arvalid = 1;
    tick();
    arvalid = 0;
    araddr  = '1;
    repeat (3) begin
      check(rvalid && !arready && rresp == resp && rdata == expected, "read snapshot");
      tick();
    end
    rready = 1;
    tick();
    rready = 0;
    check(!rvalid, "read retired");
    reads++;
  endtask

  task automatic wr(input bit [31:0] addr, data, input bit [3:0] strb = 15, input bit [1:0] resp = 0,
                    input bit [31:0] set_irq = 0, set_err = 0);
    check(awready && wready, "write ready");
    awaddr  = addr;
    wdata   = data;
    wstrb   = strb;
    // Exercise all three write orders.
    awvalid = writes % 3 != 1;
    wvalid  = writes % 3 != 2;
    tick();
    if (!(awvalid && wvalid)) begin
      check(!bvalid && awready == !awvalid && wready == !wvalid, "split");
      if (awvalid) awaddr = '1;
      else begin
        wdata = 0;
        wstrb = 0;
      end
      awvalid = !awvalid;
      wvalid  = !wvalid;
      tick();
    end
    awvalid = 0;
    wvalid = 0;
    awaddr = '1;
    wdata = 0;
    wstrb = 0;
    interrupt_set_i = set_irq;
    error_set_i = set_err;
    tick();
    interrupt_set_i = 0;
    error_set_i = 0;
    repeat (3) begin
      check(bvalid && !awready && !wready && bresp == resp, "write response");
      tick();
    end
    bready = 1;
    tick();
    bready = 0;
    check(!bvalid, "write retired");
    writes++;
  endtask

  task automatic defaults;
    for (int i = 0; i < 7; i++) rd(4 * i, 0);
    rd(28, 32'h41584901);
    check(control_o == 0 && configuration_o == 0 && !irq_o, "outputs");
  endtask

  initial begin
    logic [31:0] expected, pattern;
    reset_dut();
    defaults();
    pattern = 32'ha596_3c78;
    for (int mask = 0; mask < 16; mask++) begin
      expected = ~pattern;
      for (int lane = 0; lane < 4; lane++) if (mask[lane]) expected[8*lane+:8] = pattern[8*lane+:8];
      wr(0, ~pattern);
      wr(0, pattern, mask[3:0]);
      rd(0, expected);
      wr(12, ~pattern);
      wr(12, pattern, mask[3:0]);
      rd(12, expected);
      wr(16, ~pattern);
      wr(16, pattern, mask[3:0]);
      rd(16, expected);
      check(control_o == expected && configuration_o == expected, "RW outputs");
      interrupt_set_i = '1;
      error_set_i = '1;
      tick();
      interrupt_set_i = 0;
      error_set_i = 0;
      expected = '1;
      for (int lane = 0; lane < 4; lane++) if (mask[lane]) expected[8*lane+:8] = ~pattern[8*lane+:8];
      wr(8, pattern, mask[3:0]);
      rd(8, expected);
      wr(20, pattern, mask[3:0]);
      rd(20, expected);
    end
    reset_dut();
    defaults();
    interrupt_set_i = 3;
    error_set_i = 7;
    tick();
    interrupt_set_i = 0;
    error_set_i = 0;
    check(!irq_o, "masked event");
    wr(12, 2);
    check(irq_o, "enable pending");
    wr(8, 3, 1, 0, 2, 0);
    rd(8, 2);
    check(irq_o, "set beats clear");
    wr(20, 7, 1, 0, 0, 4);
    rd(20, 4);
    wr(8, 2);
    check(!irq_o, "acknowledge");
    wr(20, 4);
    rd(20, 0);

    status_i = 'h55;
    transfer_done_i = 1;
    repeat (3) tick();
    transfer_done_i = 0;
    wr(4, '1, 15, 2);
    rd(4, 'h55);
    wr(24, '1, 15, 2);
    rd(24, 3);
    wr(28, '1, 0, 2);
    rd(28, 'h41584901);
    wr(0, 123);
    wr(1, '1, 15, 2);
    wr(32, '1, 15, 2);
    wr('h80000000, '1, 15, 2);
    rd(1, 0, 2);
    rd(32, 0, 2);
    rd('h80000000, 0, 2);
    rd(0, 123);

    // Stall both after collision.
    awvalid = 1;
    wvalid  = 1;
    awaddr  = 0;
    wdata   = 456;
    wstrb   = 15;
    tick();
    awvalid = 0;
    wvalid  = 0;
    araddr  = 0;
    arvalid = 1;
    tick();
    arvalid = 0;
    repeat (3) begin
      check(bvalid && rvalid && bresp == 0 && rresp == 0 && rdata == 123 && control_o == 456,
            "collision");
      tick();
    end
    status_i = 0;
    reset_dut();
    wvalid = 1;
    tick();
    wvalid = 0;
    check(!wready && awready && !bvalid, "partial W");
    reset_dut();
    defaults();
    $display("PERIPHERAL_PASS reads=%0d writes=%0d plus stalled collision and reset", reads, writes);
    $finish;
  end
endmodule
