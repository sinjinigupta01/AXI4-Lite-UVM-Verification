  class axi_driver extends uvm_driver #(axi_item);
    `uvm_component_utils(axi_driver)
    virtual axi_lite_if bus;
    uvm_analysis_port #(axi_item) intended;
    bit inject_fault, injected;
    int unsigned issued;

    function new(string name, uvm_component parent);
      super.new(name, parent);
      intended = new("intended", this);
    endfunction

    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if (!uvm_config_db#(virtual axi_lite_if)::get(this, "", "bus", bus))
        `uvm_fatal("CONFIG", "Driver interface missing")
      void'(uvm_config_db#(bit)::get(this, "", "inject_fault", inject_fault));
    endfunction

    function void publish_intent(axi_item request);
      axi_item snapshot = new("intent");
      // Preserve the original request.
      snapshot.write = request.write;
      snapshot.addr = request.addr;
      snapshot.data = request.data;
      snapshot.strb = request.strb;
      snapshot.order = request.order;
      snapshot.stalled = request.stalled;
      issued++;
      intended.write(snapshot);
      $display("STIMULUS: %0d write=%b addr=%08h data=%08h strb=%h order=%0d stall=%b",
               issued, snapshot.write, snapshot.addr, snapshot.data,
               snapshot.strb, snapshot.order, snapshot.stalled);
    endfunction

    task send_address(bit [31:0] address, int delay_cycles);
      repeat (delay_cycles) @(negedge bus.clk);
      bus.awaddr = address;
      bus.awvalid = 1;
      do @(posedge bus.clk); while (!bus.awready);
      @(negedge bus.clk);
      bus.awvalid = 0;
    endtask

    task send_data(bit [31:0] data, bit [3:0] strb, int delay_cycles);
      repeat (delay_cycles) @(negedge bus.clk);
      bus.wdata = data;
      bus.wstrb = strb;
      bus.wvalid = 1;
      do @(posedge bus.clk); while (!bus.wready);
      @(negedge bus.clk);
      bus.wvalid = 0;
    endtask

    task run_phase(uvm_phase phase);
      bit [31:0] driven_data;
      bus.awvalid = 0;
      bus.wvalid = 0;
      bus.arvalid = 0;
      bus.bready = 0;
      bus.rready = 0;
      wait (bus.rst_n);
      forever begin
        seq_item_port.get_next_item(req);
        publish_intent(req);
        @(negedge bus.clk);
        if (req.write) begin
          driven_data = req.data;
          // Corrupt one physical write.
          if (inject_fault && !injected) begin
            driven_data ^= 32'h0000_0001;
            injected = 1;
            $display("INJECTED: write data bit 0");
          end
          // Drive AW and W independently.
          fork
            send_address(req.addr, req.order == DATA_FIRST ? 3 : 0);
            send_data(driven_data, req.strb, req.order == ADDRESS_FIRST ? 3 : 0);
          join
          if (req.stalled) begin
            do @(posedge bus.clk); while (!bus.bvalid);
            repeat (2) @(negedge bus.clk);
          end
          bus.bready = 1;
          do @(posedge bus.clk); while (!bus.bvalid);
          req.resp = bus.bresp;
          @(negedge bus.clk);
          bus.bready = 0;
        end else begin
          bus.araddr = req.addr;
          bus.arvalid = 1;
          bus.rready = !req.stalled;
          do @(posedge bus.clk); while (!bus.arready);
          @(negedge bus.clk);
          bus.arvalid = 0;
          if (req.stalled) begin
            repeat (2) @(negedge bus.clk);
            bus.rready = 1;
          end
          do @(posedge bus.clk); while (!bus.rvalid);
          req.data = bus.rdata;
          req.resp = bus.rresp;
          @(negedge bus.clk);
          bus.rready = 0;
        end
        seq_item_port.item_done();
      end
    endtask
  endclass
