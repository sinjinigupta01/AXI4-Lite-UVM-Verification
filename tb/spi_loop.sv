module spi_loop #(
    parameter RX_INDEXED = 0
);
  localparam int CONTROL = 'h00;
  localparam int IRQ_STATUS = 'h08;
  localparam int IRQ_ENABLE = 'h0c;
  localparam int CONFIGURATION = 'h10;
  localparam int ERROR_STATUS = 'h14;
  localparam int WORD_COUNT = 'h18;
  localparam int TX_DATA = 'h20;
  localparam int RX_DATA = 'h24;

  bit clk, rst_n, awvalid, wvalid, arvalid, bready, rready;
  always #5 clk = ~clk;
  logic [31:0] awaddr, wdata, araddr, rdata;
  logic [3:0] wstrb;
  wire awready, wready, arready, bvalid, rvalid, irq_o, sclk, mosi, cs_n;
  wire [1:0] bresp, rresp;
  wire miso = mosi;
  axi_spi #(.RX_INDEXED(RX_INDEXED)) dut (.*);
  logic [7:0] previous_rx;
  bit measuring;
  int flips, checked_words;
  // Decode MOSI independently.
  int edge_bits;
  logic [7:0] decoded_byte;
  logic [1:0] expected_mode;
  always @(sclk)
    if (!cs_n && rst_n && measuring) begin
      if ((sclk ^ expected_mode[1]) != expected_mode[0]) begin
        decoded_byte = {decoded_byte[6:0], mosi};
        edge_bits++;
      end
    end
  int serial_words;
  always @(posedge cs_n)
    if (measuring && rst_n) begin
      if (edge_bits != 8 || decoded_byte !== 8'(serial_words * 73 + int'(expected_mode) * 11))
        $fatal(1, "serial ordering");
      edge_bits = 0;
      serial_words++;
    end
  always @(posedge clk) begin
    if (dut.tx_count > 4 || dut.rx_count > 4) $fatal(1, "FIFO count");
    if (measuring && rst_n) flips += $countones(previous_rx ^ dut.master.rx_shift);
    previous_rx = dut.master.rx_shift;
  end
  task automatic reset_bus();
    rst_n = 0;
    repeat (4) @(negedge clk);
    rst_n = 1;
    repeat (4) @(negedge clk);
  endtask
  task automatic write_reg(input int addr, value, input bit expect_error = 0,
                           input logic [3:0] mask = 15);
    awaddr  = addr;
    wdata   = value;
    wstrb   = mask;
    awvalid = 1;
    wvalid  = 1;
    @(posedge clk);
    if (!awready || !wready) $fatal(1, "AW/W");
    @(negedge clk);
    awvalid = 0;
    wvalid  = 0;
    repeat (3) begin
      @(negedge clk);
      if (!bvalid || bresp !== (expect_error ? 2 : 0)) $fatal(1, "write %h", addr);
    end
    bready = 1;
    @(negedge clk);
    bready = 0;
  endtask
  task automatic check_read(input int addr, value, input bit expect_error = 0);
    araddr  = addr;
    arvalid = 1;
    @(posedge clk);
    if (!arready) $fatal(1, "AR");
    @(negedge clk);
    arvalid = 0;
    repeat (3) begin
      if (!rvalid || rdata !== value || rresp !== (expect_error ? 2 : 0))
        $fatal(1, "addr=%h expected=%h actual=%h", addr, value, rdata);
      @(negedge clk);
    end
    rready = 1;
    @(negedge clk);
    rready = 0;
  endtask
  initial begin
    if ($test$plusargs("trace")) begin
      $dumpfile("spi.vcd");
      $dumpvars(0, spi_loop);
    end
    for (int mode = 0; mode < 4; mode++) begin
      reset_bus();
      // Abort the first transfer.
      write_reg(CONFIGURATION, mode);
      write_reg(CONTROL, 1);
      write_reg(TX_DATA, 85);
      wait (!cs_n);
      repeat (12) @(negedge clk);
      reset_bus();
      check_read(WORD_COUNT, 0);
      check_read(RX_DATA, 0, 1);
      check_read(ERROR_STATUS, 2);
      write_reg(CONFIGURATION, mode);
      write_reg(IRQ_ENABLE, 7);
      if (!irq_o) $fatal(1, "pending underflow");
      write_reg(IRQ_STATUS, 7);
      write_reg(ERROR_STATUS, 3);
      if (irq_o) $fatal(1, "clear");
      expected_mode = mode[1:0];
      measuring = 1;
      // Masked writes consume no slots.
      write_reg(TX_DATA, 255, 0, 4'b1110);
      for (int block_id = 0; block_id < 64; block_id++) begin
        write_reg(CONTROL, 0);
        for (int i = 0; i < 4; i++) write_reg(TX_DATA, ((4 * block_id + i) * 73 + mode * 11) & 255);
        // Reject the fifth byte.
        write_reg(TX_DATA, 99, 1);
        check_read(ERROR_STATUS, 1);
        write_reg(ERROR_STATUS, 1);
        write_reg(IRQ_STATUS, 7);
        write_reg(CONTROL, 1);
        wait (dut.rx_count == 4);
        @(negedge clk);
        if (!irq_o || dut.tx_count != 0) $fatal(1, "completion");
        check_read(WORD_COUNT, 4 * (block_id + 1));
        for (int i = 0; i < 4; i++) begin
          check_read(RX_DATA, ((4 * block_id + i) * 73 + mode * 11) & 255);
          checked_words++;
        end
        if (!dut.rx_empty) $fatal(1, "drain");
      end
      measuring = 0;
      if (serial_words != checked_words) $fatal(1, "serial count");
      $display("MODE_PASS mode=%0d checked=256", mode);
    end
    $display("SPI_PASS indexed=%0d words=%0d flips=%0d", RX_INDEXED, checked_words, flips);
    $finish;
  end
  initial #2000000 $fatal(1, "timeout");
endmodule
