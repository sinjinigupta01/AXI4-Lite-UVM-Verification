module axi_spi #(
    parameter RX_INDEXED=0          // indexed RX writes
) (
    input  logic        clk,       // system clock
    input  logic        rst_n,     // active low reset

    input  logic [31:0] awaddr,    // write address
    input  logic [31:0] wdata,     // write data
    input  logic [31:0] araddr,    // read address
    input  logic [3:0]  wstrb,     // byte enables
    input  logic        awvalid, wvalid, arvalid,
    input  logic        bready, rready,
    output logic        awready, wready, arready,
    output logic        bvalid, rvalid,
    output logic [1:0]  bresp, rresp,
    output logic [31:0] rdata,
    output logic        irq_o,     // masked interrupt

    output logic        sclk,      // serial clock
    output logic        mosi,      // serial data out
    output logic        cs_n,      // chip select
    input  logic        miso       // serial data in
);

  localparam int DEPTH = 4;
  localparam int PTR_BITS = $clog2(DEPTH);

  logic [31:0] control, config_bits, status;
  logic [7:0]  tx_data, received;
  logic        tx_request, rx_request, busy, done;
  logic        tx_full, rx_empty, overflow, underflow;
  logic        push, pop, launch;

  logic [7:0] tx_fifo[0:DEPTH-1];
  logic [7:0] rx_fifo[0:DEPTH-1];
  logic [PTR_BITS-1:0] tx_write_ptr, tx_read_ptr;
  logic [PTR_BITS-1:0] rx_write_ptr, rx_read_ptr;
  logic [PTR_BITS:0]   tx_count, rx_count;

  // FIFO status
  assign tx_full   = (tx_count == 3'(DEPTH));
  assign rx_empty  = (rx_count == 0);
  assign overflow  = tx_request && tx_full;
  assign underflow = rx_request && rx_empty;

  assign push = tx_request && !tx_full;   // write commit
  assign pop  = rx_request && !rx_empty;  // read address accepted

  // reserve one RX slot
  assign launch = control[0] && !busy && (tx_count != 0) && (rx_count < 3'(DEPTH));
  assign status = {24'b0, busy, rx_count, tx_count, rx_empty};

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

  // update FIFO pointers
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
