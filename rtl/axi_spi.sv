// All blocks share one clock.
module axi_spi #(parameter RX_INDEXED=0) (
  input  logic clk, rst_n,
  input  logic [31:0] awaddr, wdata, araddr,
  input  logic [3:0] wstrb,
  input  logic awvalid, wvalid, arvalid, bready, rready,
  output logic awready, wready, arready, bvalid, rvalid,
  output logic [1:0] bresp, rresp,
  output logic [31:0] rdata,
  output logic irq_o, sclk, mosi, cs_n,
  input  logic miso
);
  wire [31:0] control, config_bits;
  wire tx_request, rx_request, busy, done;
  wire [7:0] tx_data, received;
  logic [7:0] tx_fifo[4], rx_fifo[4];
  logic [1:0] tx_write_ptr, tx_read_ptr, rx_write_ptr, rx_read_ptr;
  logic [2:0] tx_count, rx_count;
  wire tx_full = tx_count == 4, rx_empty = rx_count == 0;
  wire overflow = tx_request && tx_full;
  wire underflow = rx_request && rx_empty;
  wire push = tx_request && !tx_full;
  // Pop once at AR acceptance.
  wire pop = rx_request && !rx_empty;
  // Reserve one RX slot.
  wire launch = control[0] && !busy && tx_count != 0 && rx_count < 4;
  wire [31:0] status = {24'b0, busy, rx_count, tx_count, rx_empty};
  axi_lite_peripheral regs (
      .control_o(control),
      .configuration_o(config_bits),
      .status_i(status),
      .transfer_done_i(done),
      .rx_data(rx_fifo[rx_read_ptr]),
      .interrupt_set_i({29'b0, underflow, overflow, done}),
      .error_set_i({30'b0, underflow, overflow}),
      .*
  );
  spi_master #(
      .RX_INDEXED(RX_INDEXED)
  ) master (
      .clk,
      .rst_n,
      .start(launch),
      .cpol(config_bits[1]),
      .cpha(config_bits[0]),
      .tx_data(tx_fifo[tx_read_ptr]),
      .rx_data(received),
      .busy,
      .done,
      .sclk,
      .mosi,
      .miso,
      .cs_n
  );
  always_ff @(posedge clk) begin
    if (!rst_n) begin
      tx_write_ptr <= 0;
      tx_read_ptr <= 0;
      rx_write_ptr <= 0;
      rx_read_ptr <= 0;
      tx_count <= 0;
      rx_count <= 0;
    end else begin
      if (push) begin
        tx_fifo[tx_write_ptr] <= tx_data;
        tx_write_ptr <= tx_write_ptr + 1'b1;
      end
      if (launch) tx_read_ptr <= tx_read_ptr + 1'b1;
      if (done) begin
        rx_fifo[rx_write_ptr] <= received;
        rx_write_ptr <= rx_write_ptr + 1'b1;
      end
      if (pop) rx_read_ptr <= rx_read_ptr + 1'b1;
      // Simultaneous transfers preserve occupancy.
      tx_count <= tx_count + 3'(push) - 3'(launch);
      rx_count <= rx_count + 3'(done) - 3'(pop);
    end
  end
endmodule
