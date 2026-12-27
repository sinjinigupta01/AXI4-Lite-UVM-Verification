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
  localparam int STATUS = 'h04;
  axi_spi #(.RX_INDEXED(RX_INDEXED)) dut (.*);
  logic [7:0] previous_rx;
  bit measuring;
  int flips, checked_words;
  // Decode MOSI independently.
  int edge_bits;
  logic [7:0] decoded_byte;
  logic [1:0] expected_mode;
  // Observe settled serial pins.
  bit echo_active, slave_miso, last_cs, last_sclk;
  logic [7:0] reply, captured;
  int frames, samples, edges, coincident;
  wire miso = echo_active ? slave_miso : mosi;

  function automatic int payload(input int index);
    return (index * 37 + int'(expected_mode) * 11 + 3) & 255;
  endfunction

  // Return the preceding word.
  always @(posedge clk) begin
    if (!rst_n) begin
      reply = 8'ha5;
      slave_miso = 0;
      samples = 0;
      edges = 0;
      frames = 0;
      coincident = 0;
    end else if (echo_active) begin
      if (dut.done && dut.pop) coincident++;
      if (last_cs && !cs_n) begin
        if (sclk != expected_mode[1]) $fatal(1, "idle polarity");
        samples = 0;
        edges = 0;
        if (!expected_mode[0]) slave_miso = reply[7];
      end
      if (!cs_n && sclk != last_sclk) begin
        edges++;
        if ((sclk ^ expected_mode[1]) != expected_mode[0]) begin
          captured = {captured[6:0], mosi};
          samples++;
        end else if (samples < 8) slave_miso = reply[7-samples];
      end
      if (!last_cs && cs_n) begin
        if (edges != 16 || samples != 8 || captured !== 8'(payload(frames)))
          $fatal(1, "slave frame %0d edges=%0d data=%h", frames, edges, captured);
        reply = captured;
        frames++;
      end
    end
    last_cs = cs_n;
    last_sclk = sclk;
  end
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
                           input logic [3:0] mask = 15, input int first = 0);
    awaddr  = addr;
    wdata   = value;
    wstrb   = mask;
    awvalid = (first != 2);
    wvalid  = (first != 1);
    @(posedge clk);
    if (!awready || !wready) $fatal(1, "AW/W");
    if (first != 0) begin
      @(negedge clk);
      awvalid = 0;
      wvalid = 0;
      repeat (2) @(negedge clk);
      awvalid = (first == 2);
      wvalid = (first == 1);
      @(posedge clk);
      if (bvalid || awready != awvalid || wready != wvalid) $fatal(1, "split write");
    end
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
  task automatic check_boundary(input int mode);
    reset_bus();
    expected_mode = mode[1:0];
    echo_active = 1;
    write_reg(CONFIGURATION, mode);
    write_reg(IRQ_ENABLE, 2);
    for (int i = 0; i < 4; i++) write_reg(TX_DATA, payload(i));
    write_reg(CONTROL, 1);
    wait (frames == 4);
    repeat (8) @(negedge clk);
    check_read(STATUS, 'h40);
    check_read(IRQ_STATUS, 1);
    if (irq_o) $fatal(1, "masked completion");

    // Fill both queues.
    for (int i = 4; i < 8; i++) write_reg(TX_DATA, payload(i), 0, 1, i[0] ? 1 : 2);
    check_read(STATUS, 'h48);
    write_reg(TX_DATA, 0, 0, 14);
    write_reg(TX_DATA, 0, 1);
    if (!irq_o) $fatal(1, "overflow IRQ");
    check_read(IRQ_STATUS, 3);
    write_reg(IRQ_STATUS, 2);
    if (irq_o) $fatal(1, "IRQ mask");
    check_read(ERROR_STATUS, 1);
    write_reg(ERROR_STATUS, 1);
    repeat (90) begin
      @(negedge clk);
      if (!cs_n || frames != 4) $fatal(1, "full RX launched");
    end
    check_read(STATUS, 'h48);
    check_read(WORD_COUNT, 4);

    // Free one slot.
    check_read(RX_DATA, 'ha5);
    for (int i = 0; i < 4; i++) begin
      @(posedge cs_n);
      @(negedge clk);
      // Pop during completion.
      check_read(RX_DATA, payload(i));
    end
    repeat (8) @(negedge clk);
    if (coincident != 4 || frames != 8) $fatal(1, "missing FIFO collisions");
    check_read(STATUS, 'h30);
    for (int i = 4; i < 7; i++) check_read(RX_DATA, payload(i));
    check_read(STATUS, 1);
    check_read(WORD_COUNT, 8);
    check_read(RX_DATA, 0, 1);
    check_read(ERROR_STATUS, 2);
    check_read(IRQ_STATUS, 5);
    write_reg(IRQ_ENABLE, 4);
    if (!irq_o) $fatal(1, "underflow IRQ");
    write_reg(IRQ_STATUS, 4);
    if (irq_o) $fatal(1, "underflow clear");
    check_read(IRQ_STATUS, 1);
    echo_active = 0;
    $display("ECHO_PASS mode=%0d frames=%0d simultaneous=%0d", mode, frames, coincident);
  endtask
  // Reset while both FIFOs hold data and all four pointers are nonzero.
  task automatic check_occupied_reset();
    reset_bus();
    write_reg(CONTROL, 1);
    for (int i = 0; i < 3; i++) write_reg(TX_DATA, 'h30 + i);
    wait (dut.rx_count == 3);
    @(negedge clk);
    write_reg(CONTROL, 0);
    for (int i = 0; i < 2; i++) write_reg(TX_DATA, 'h50 + i);
    check_read(RX_DATA, 'h30);
    check_read(STATUS, 'h24);                 // two bytes waiting in each FIFO
    if (dut.tx_write_ptr == 0 || dut.tx_read_ptr == 0 || dut.rx_write_ptr == 0 || dut.rx_read_ptr == 0)
      $fatal(1, "pointers not moved");
    reset_bus();
    check_read(STATUS, 1);
    check_read(WORD_COUNT, 0);
    check_read(CONTROL, 0);
    // New bytes must come back, not old ones.
    write_reg(CONTROL, 1);
    for (int i = 0; i < 2; i++) write_reg(TX_DATA, 'h70 + i);
    wait (dut.rx_count == 2);
    repeat (8) @(negedge clk);
  endtask

  // A second read of RX_DATA waits while the first response is stalled.
  // Each accepted read pops exactly one byte.
  task automatic check_held_read();
    araddr  = RX_DATA;
    arvalid = 1;
    @(negedge clk);
    repeat (5) begin
      if (arready || !rvalid || rdata !== 'h70 || rresp !== 0) $fatal(1, "stalled read %h", rdata);
      if (dut.rx_count != 1) $fatal(1, "held request popped again");
      @(negedge clk);
    end
    rready = 1;
    @(negedge clk);
    rready = 0;
    if (rvalid || !arready) $fatal(1, "first read not retired");
    @(negedge clk);
    arvalid = 0;
    if (!rvalid || rdata !== 'h71 || rresp !== 0) $fatal(1, "second read %h", rdata);
    rready = 1;
    @(negedge clk);
    rready = 0;
    check_read(STATUS, 1);
    check_read(ERROR_STATUS, 0);
    $display("FIFO_PASS occupied reset and held read");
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
    for (int mode = 0; mode < 4; mode++) check_boundary(mode);
    check_occupied_reset();
    check_held_read();
    $display("SPI_PASS indexed=%0d words=%0d flips=%0d", RX_INDEXED, checked_words, flips);
    $finish;
  end
  initial #2000000 $fatal(1, "timeout");
endmodule
