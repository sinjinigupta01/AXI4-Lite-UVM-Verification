// Same clock domain. Reserve one RX slot before starting each word.
module axi_spi #(parameter RX_INDEXED=0) (
  input logic clk,rst_n,
  input logic [31:0] awaddr,wdata,araddr,
  input logic [3:0] wstrb,
  input logic awvalid,wvalid,arvalid,bready,rready,
  output logic awready,wready,arready,bvalid,rvalid,
  output logic [1:0] bresp,rresp,
  output logic [31:0] rdata,
  output logic irq_o,sclk,mosi,cs_n,
  input logic miso
);
  wire [31:0] control,config_bits;
  wire tx_request,rx_request,busy,done;
  wire [7:0] tx_data,received;
  logic [7:0] tx[4],rx[4];
  logic [1:0] tw,tr,rw,rr;
  logic [2:0] nt,nr;
  wire tx_full=nt==4, rx_empty=nr==0;
  wire overflow=tx_request && tx_full;
  wire underflow=rx_request && rx_empty;
  wire push=tx_request && !tx_full;
  wire pop=rx_request && !rx_empty;
  wire launch=control[0] && !busy && nt!=0 && nr<4;
  wire [31:0] status={24'b0,busy,nr,nt,rx_empty};
  axi_lite_peripheral regs(.control_o(control),.configuration_o(config_bits),
    .status_i(status),.transfer_done_i(done),.rx_data(rx[rr]),
    .interrupt_set_i({29'b0,underflow,overflow,done}),
    .error_set_i({30'b0,underflow,overflow}),.*);
  spi_master #(.RX_INDEXED(RX_INDEXED)) master(
    .clk,.rst_n,.start(launch),.cpol(config_bits[1]),.cpha(config_bits[0]),
    .tx_data(tx[tr]),.rx_data(received),.busy,.done,.sclk,.mosi,.miso,.cs_n);
  always_ff @(posedge clk) begin
    if (!rst_n) begin
      tw<=0; tr<=0; rw<=0; rr<=0; nt<=0; nr<=0;
    end else begin
      if (push) begin tx[tw]<=tx_data; tw<=tw+1'b1; end
      if (launch) tr<=tr+1'b1;
      if (done) begin rx[rw]<=received; rw<=rw+1'b1; end
      if (pop) rr<=rr+1'b1;
      nt<=nt+3'(push)-3'(launch);
      nr<=nr+3'(done)-3'(pop);
    end
  end
endmodule
