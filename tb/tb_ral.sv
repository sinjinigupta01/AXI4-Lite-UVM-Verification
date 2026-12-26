module tb_ral;
  timeunit 1ns;
  timeprecision 1ps;
  import uvm_pkg::*;
  import axi_lite_pkg::*;

  import axi_ral_pkg::*;
  bit clk;
  always #5 clk = ~clk;
  axi_lite_if bus(clk);

  ral_hw_if hw(clk);
  wire [31:0] control, configuration;
  axi_lite_peripheral dut (
    .status_i(hw.status), .interrupt_set_i(hw.irq_set), .error_set_i(hw.err_set),
    .transfer_done_i(hw.done), .control_o(control), .configuration_o(configuration), .irq_o(hw.irq),
    .clk, .rst_n(bus.rst_n),
    .awaddr(bus.awaddr), .awvalid(bus.awvalid), .awready(bus.awready),
    .wdata(bus.wdata), .wstrb(bus.wstrb), .wvalid(bus.wvalid), .wready(bus.wready),
    .bresp(bus.bresp), .bvalid(bus.bvalid), .bready(bus.bready),
    .araddr(bus.araddr), .arvalid(bus.arvalid), .arready(bus.arready),
    .rdata(bus.rdata), .rresp(bus.rresp), .rvalid(bus.rvalid), .rready(bus.rready)
  );

  assign hw.sampled[0] = control;
  assign hw.sampled[1] = hw.status;
  assign hw.sampled[2] = dut.interrupt_status;
  assign hw.sampled[3] = dut.interrupt_enable;
  assign hw.sampled[4] = configuration;
  assign hw.sampled[5] = dut.error_status;
  assign hw.sampled[6] = dut.performance_counter;
  assign hw.sampled[7] = 0; // no storage behind DEVICE_ID

  // Deposit between active edges.
  // Next write replaces deposit.
  always @(negedge clk) begin
    if (hw.deposit) begin
      if (hw.deposit_counter) begin
        force dut.performance_counter = hw.deposit_data;
        #1ns;
        release dut.performance_counter;
      end else begin
        force dut.control_o = hw.deposit_data;
        #1ns;
        release dut.control_o;
      end
    end
  end

  initial begin
    bus.rst_n = 0;
    uvm_config_db#(virtual ral_hw_if)::set(null,"*","hw",hw);
    uvm_config_db#(virtual axi_lite_if)::set(null, "*", "bus", bus);
    run_test();
  end

  initial begin
    #100us;
    $fatal(1, "Simulation watchdog expired");
  end
endmodule

