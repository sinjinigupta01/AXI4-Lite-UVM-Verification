// Drive at falling edges. Inspect registered outputs after the next rising edge.
// This bench checks the timing contract of axi_lite_regs, not every AXI slave.
module axi_corner_tb;
  bit clk, rst_n, awvalid, wvalid, arvalid, bready, rready;
  bit [31:0] awaddr, wdata, araddr;
  bit [3:0] wstrb;
  wire awready, wready, arready, bvalid, rvalid;
  wire [1:0] bresp, rresp;
  wire [31:0] rdata;
  axi_lite_regs dut (.*);
  always #5 clk = !clk;

  task automatic tick;
    @(negedge clk);
  endtask

  task automatic check(input logic ok, input string tag);
    if (ok !== 1'b1)
      $fatal(1, "CHECK[%s] t=%0t B=%b/%b R=%b/%b data=%08h",
             tag, $time, bvalid, bresp, rvalid, rresp, rdata);
  endtask

  task automatic send_pair(input bit [31:0] addr, data, input bit [3:0] mask);
    check(awready && wready, "PAIR_READY");
    awaddr = addr; wdata = data; wstrb = mask;
    awvalid = 1; wvalid = 1; tick();
    awvalid = 0; wvalid = 0;
  endtask

  task automatic response(input bit [1:0] expected);
    check(bvalid && bresp == expected, "BRESP");
    repeat (3) begin
      tick();
      check(bvalid && bresp == expected, "B_STALL");
    end
    bready = 1; tick(); bready = 0;
    check(!bvalid, "B_RETIRE");
  endtask

  task automatic read_reg(input bit [31:0] addr, expected, input string tag);
    check(arready, "AR_READY");
    araddr = addr; arvalid = 1; tick(); arvalid = 0;
    check(rvalid && rresp == 0 && rdata == expected, tag);
    repeat (3) begin
      tick();
      check(rvalid && rresp == 0 && rdata == expected, "R_STALL");
    end
    rready = 1; tick(); rready = 0;
    check(!rvalid, "R_RETIRE");
  endtask

  initial begin
    tick(); rst_n = 1; tick();
    // Accept W first, then change the inactive bus before AW arrives.
    check(wready, "W_READY");
    wdata = 'h11223344; wstrb = 'hf; wvalid = 1; tick();
    wvalid = 0; wdata = 'hdeadbeef; wstrb = 0;
    repeat (3) begin
      tick();
      check(!bvalid && awready && !wready, "W_FIRST");
    end
    awaddr = 4; awvalid = 1; tick(); awvalid = 0; awaddr = 8;
    tick(); response(0);
    read_reg(4, 'h11223344, "BUFFERED_DATA");

    send_pair(4, 'haabbccdd, 'b0101); tick(); response(0);
    read_reg(4, 'h11bb33dd, "BYTE_MASK");
    send_pair(4, '1, 0); tick(); response(0);
    read_reg(4, 'h11bb33dd, "ZERO_MASK");

    // Both bad addresses alias REG1 if only bits [3:2] are decoded.
    send_pair('h14, '1, 'hf); tick(); response(2);
    read_reg(4, 'h11bb33dd, "RANGE_SIDE_EFFECT");
    send_pair(5, '1, 'hf); tick();
    check(bvalid && bresp == 2, "ALIGN_ERROR"); response(2);
    read_reg(4, 'h11bb33dd, "ALIGN_SIDE_EFFECT");

    // AR handshake coincides with commit, one edge after AW and W.
    send_pair(4, 'h55667788, 'hf);
    check(arready, "COLLISION_READY");
    araddr = 4; arvalid = 1; tick(); arvalid = 0;
    check(rvalid && rresp == 0 && rdata == 'h11bb33dd, "OLD_DATA");
    response(0);
    check(rvalid && rresp == 0 && rdata == 'h11bb33dd, "SNAPSHOT");
    rready = 1; tick(); rready = 0;
    read_reg(4, 'h55667788, "NEW_DATA");

    // A pre-reset address must never pair with post-reset data.
    check(awready, "AW_READY");
    awaddr = 8; awvalid = 1; tick(); awvalid = 0;
    tick(); check(!awready && wready && !bvalid, "AW_FIRST");
    rst_n = 0; tick(); rst_n = 1; tick();
    check(awready && wready && !bvalid && !rvalid, "FLUSH_AW");
    read_reg(4, 0, "RESET_VALUE");
    $display("CORNERS_PASS");
    $finish;
  end
endmodule
