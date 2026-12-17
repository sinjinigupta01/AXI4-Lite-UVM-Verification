module spi_loop #(parameter RX_INDEXED=0);
  bit clk,rst_n,awvalid,wvalid,arvalid,bready,rready;
  always #5 clk=~clk;
  logic [31:0] awaddr,wdata,araddr,rdata;
  logic [3:0] wstrb;
  wire awready,wready,arready,bvalid,rvalid,irq_o,sclk,mosi,cs_n;
  wire [1:0] bresp,rresp;
  wire miso=mosi;
  axi_spi #(.RX_INDEXED(RX_INDEXED)) dut(.*);
  logic [7:0] previous;
  bit measuring;
  int flips,checked_words;
  // Decode MOSI on the specified sample edges, independently of RX.
  int edge_bits;
  logic [7:0] on_wire;
  logic [1:0] expected_mode;
  always @(sclk) if (!cs_n && rst_n && measuring) begin
    if ((sclk ^ expected_mode[1]) != expected_mode[0]) begin
      on_wire={on_wire[6:0],mosi};
      edge_bits++;
    end
  end
  int serial_words;
  always @(posedge cs_n) if (measuring && rst_n) begin
    if (edge_bits!=8 || on_wire!==8'(serial_words*73+int'(expected_mode)*11))
      $fatal(1,"serial ordering");
    edge_bits=0;
    serial_words++;
  end
  always @(posedge clk) begin
    if(dut.nt>4 || dut.nr>4) $fatal(1,"FIFO count");
    if(measuring && rst_n) flips+=$countones(previous^dut.master.rx_shift);
    previous=dut.master.rx_shift;
  end
  task automatic reset_bus();
    rst_n=0;
    repeat(4) @(negedge clk);
    rst_n=1;
    repeat(4) @(negedge clk);
  endtask
  task automatic wr(input int addr,value,input bit err=0,input logic[3:0] mask=15);
    awaddr=addr; wdata=value; wstrb=mask; awvalid=1; wvalid=1;
    @(posedge clk);
    if(!awready||!wready) $fatal(1,"AW/W");
    @(negedge clk); awvalid=0; wvalid=0;
    repeat(3) begin
      @(negedge clk);
      if(!bvalid||bresp!==(err?2:0)) $fatal(1,"write %h",addr);
    end
    bready=1; @(negedge clk); bready=0;
  endtask
  task automatic rd(input int addr,value,input bit err=0);
    araddr=addr; arvalid=1;
    @(posedge clk); if(!arready) $fatal(1,"AR");
    @(negedge clk); arvalid=0;
    repeat(3) begin
      if(!rvalid||rdata!==value||rresp!==(err?2:0))
        $fatal(1,"addr=%h expected=%h actual=%h",addr,value,rdata);
      @(negedge clk);
    end
    rready=1; @(negedge clk); rready=0;
  endtask
  initial begin
    if ($test$plusargs("trace")) begin $dumpfile("spi.vcd"); $dumpvars(0,spi_loop); end
    for(int mode=0;mode<4;mode++) begin
      reset_bus();
      wr(16,mode); wr(0,1); wr(32,85);
      wait(!cs_n); repeat(12) @(negedge clk);
      reset_bus();
      rd(24,0); rd(36,0,1); rd(20,2);
      wr(16,mode); wr(12,7);
      if(!irq_o) $fatal(1,"pending underflow");
      wr(8,7); wr(20,3);
      if(irq_o) $fatal(1,"clear");
      expected_mode=mode[1:0]; measuring=1;
      wr(32,255,0,14);
      for(int block_id=0;block_id<64;block_id++) begin
        wr(0,0);
        for(int i=0;i<4;i++) wr(32,((4*block_id+i)*73+mode*11)&255);
        wr(32,99,1); rd(20,1); wr(20,1); wr(8,7);
        wr(0,1);
        wait(dut.nr==4); @(negedge clk);
        if(!irq_o||dut.nt!=0) $fatal(1,"completion");
        rd(24,4*(block_id+1));
        for(int i=0;i<4;i++) begin
          rd(36,((4*block_id+i)*73+mode*11)&255);
          checked_words++;
        end
        if(!dut.rx_empty) $fatal(1,"drain");
      end
      measuring=0;
      if(serial_words!=checked_words) $fatal(1,"serial count");
      $display("MODE_PASS mode=%0d checked=256",mode);
    end
    $display("SPI_PASS indexed=%0d words=%0d flips=%0d",RX_INDEXED,checked_words,flips);
    $finish;
  end
  initial #2000000 $fatal(1,"timeout");
endmodule
