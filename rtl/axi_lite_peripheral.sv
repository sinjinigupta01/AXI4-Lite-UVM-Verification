// Independent single-entry AW and W buffers. See docs/extended-registers.md.
module axi_lite_peripheral (
  input  logic clk, rst_n,
  input  logic [31:0] awaddr, wdata, araddr,
  input  logic [3:0] wstrb,
  input  logic awvalid, wvalid, arvalid, bready, rready,
  output logic awready, wready, arready, bvalid, rvalid,
  output logic [1:0] bresp, rresp,
  output logic [31:0] rdata,

  // Synchronous hardware inputs. Events are active for one cycle per occurrence.
  input  logic [31:0] status_i, interrupt_set_i, error_set_i,
  input  logic transfer_done_i,
  output logic [31:0] control_o, configuration_o,
`ifdef AXI_SPI
  output wire tx_request, rx_request,
  output wire [7:0] tx_data,
  input wire tx_full, rx_empty,
  input wire [7:0] rx_data,
`endif
  output logic irq_o
);
  localparam logic [31:0] CONTROL = 'h00, STATUS = 'h04,
    INTERRUPT_STATUS = 'h08, INTERRUPT_ENABLE = 'h0c,
    CONFIGURATION = 'h10, ERROR_STATUS = 'h14,
    PERFORMANCE_COUNTER = 'h18, DEVICE_ID = 'h1c;
  localparam logic [1:0] OKAY = 2'b00, SLVERR = 2'b10;
  logic [31:0] interrupt_status, interrupt_enable, error_status, performance_counter;
  logic [31:0] address_q, data_q;
  logic [3:0] strobe_q;
  logic have_aw, have_w;
  wire commit = have_aw && have_w;
  wire [31:0] mask = {{8{strobe_q[3]}}, {8{strobe_q[2]}},
                      {8{strobe_q[1]}}, {8{strobe_q[0]}}};
  wire [31:0] selected_data = data_q & mask;
  wire [31:0] clear_irq = (commit && address_q == INTERRUPT_STATUS) ? selected_data : 0;
  wire [31:0] clear_err = (commit && address_q == ERROR_STATUS) ? selected_data : 0;

`ifdef AXI_SPI
  assign tx_request = rst_n && commit && address_q == 32'h20 && strobe_q[0];
  assign tx_data = data_q[7:0];
  assign rx_request = arvalid && arready && araddr == 32'h24;
`endif
  assign awready = rst_n && !have_aw && !bvalid;
  assign wready  = rst_n && !have_w && !bvalid;
  assign arready = rst_n && !rvalid;
  assign irq_o = |(interrupt_status & interrupt_enable);

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      have_aw <= 0;
      have_w <= 0;
      address_q <= 0;
      data_q <= 0;
      strobe_q <= 0;
      bvalid <= 0;
      bresp <= OKAY;
      control_o <= 0;
      configuration_o <= 0;
      interrupt_status <= 0;
      interrupt_enable <= 0;
      error_status <= 0;
      performance_counter <= 0;
    end else begin
      // A concurrent event survives a software acknowledgement.
      interrupt_status <= (interrupt_status & ~clear_irq) | interrupt_set_i;
      error_status <= (error_status & ~clear_err) | error_set_i;
      if (transfer_done_i)
        performance_counter <= performance_counter + 32'd1;
      if (awvalid && awready) begin
        have_aw <= 1;
        address_q <= awaddr;
      end
      if (wvalid && wready) begin
        have_w <= 1;
        data_q <= wdata;
        strobe_q <= wstrb;
      end
      if (bvalid && bready) bvalid <= 0;
      if (commit) begin
        have_aw <= 0;
        have_w <= 0;
        bvalid <= 1;
        bresp <= OKAY;
        case (address_q)
          CONTROL: control_o <= (control_o & ~mask) | selected_data;
          CONFIGURATION: configuration_o <= (configuration_o & ~mask) | selected_data;
          INTERRUPT_ENABLE: interrupt_enable <= (interrupt_enable & ~mask) | selected_data;
          INTERRUPT_STATUS, ERROR_STATUS: ; // Updated above on every cycle.
 `ifdef AXI_SPI
          32'h20: if (strobe_q[0] && tx_full) bresp <= SLVERR;
 `endif
          default: bresp <= SLVERR;
        endcase
      end
    end
  end

  // Snapshot at the AR handshake, including during a simultaneous write commit.
  always_ff @(posedge clk) begin
    if (!rst_n) begin
      rvalid <= 0;
      rresp <= OKAY;
      rdata <= 0;
    end else if (arvalid && arready) begin
      rvalid <= 1;
      rresp <= OKAY;
      case (araddr)
        CONTROL: rdata <= control_o;
        STATUS: rdata <= status_i;
        INTERRUPT_STATUS: rdata <= interrupt_status;
        INTERRUPT_ENABLE: rdata <= interrupt_enable;
        CONFIGURATION: rdata <= configuration_o;
        ERROR_STATUS: rdata <= error_status;
        PERFORMANCE_COUNTER: rdata <= performance_counter;
        DEVICE_ID: rdata <= 32'h4158_4901;
`ifdef AXI_SPI
        32'h24: begin
          rdata <= rx_empty ? 0 : {24'b0,rx_data};
          if (rx_empty) rresp <= SLVERR;
        end
`endif
        default: begin
          rdata <= 0;
          rresp <= SLVERR;
        end
      endcase
    end else if (rvalid && rready) begin
      rvalid <= 0;
    end
  end
`ifdef FORMAL
  `include "checks.svh"
`endif
endmodule
