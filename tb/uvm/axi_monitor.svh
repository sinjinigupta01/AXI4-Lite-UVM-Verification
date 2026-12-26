  class axi_monitor extends uvm_monitor;
    `uvm_component_utils(axi_monitor)
    virtual axi_lite_if bus;
    uvm_analysis_port #(axi_item) observed;
    axi_item pending_write, pending_read;
    bit saw_address, saw_data;

    function new(string name, uvm_component parent);
      super.new(name, parent);
      observed = new("observed", this);
    endfunction

    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if (!uvm_config_db#(virtual axi_lite_if)::get(this, "", "bus", bus))
        `uvm_fatal("CONFIG", "Monitor interface missing")
    endfunction

    task run_phase(uvm_phase phase);
      forever begin
        @(posedge bus.clk);
        if (!bus.rst_n) begin
          // Discard incomplete transfers on reset.
          pending_write = null;
          pending_read = null;
          saw_address = 0;
          saw_data = 0;
          continue;
        end

        if (bus.awvalid && bus.awready) begin
          if (pending_write == null)
            pending_write = axi_item::type_id::create("observed_write");
          pending_write.write = 1;
          pending_write.addr = bus.awaddr;
          if (saw_data)
            pending_write.order = DATA_FIRST;
          saw_address = 1;
        end
        if (bus.wvalid && bus.wready) begin
          if (pending_write == null)
            pending_write = axi_item::type_id::create("observed_write");
          pending_write.data = bus.wdata;
          pending_write.strb = bus.wstrb;
          if (saw_address && !(bus.awvalid && bus.awready))
            pending_write.order = ADDRESS_FIRST;
          saw_data = 1;
        end
        if (bus.bvalid) begin
          if (!saw_address || !saw_data)
            `uvm_fatal("PROTOCOL", "BVALID preceded accepted AW and W")
          if (bus.bready) begin
            pending_write.resp = bus.bresp;
            // Publish only accepted responses.
            observed.write(pending_write);
            pending_write = null;
            saw_address = 0;
            saw_data = 0;
          end else begin
            pending_write.stalled = 1;
          end
        end

        if (bus.arvalid && bus.arready) begin
          pending_read = axi_item::type_id::create("observed_read");
          pending_read.addr = bus.araddr;
        end
        if (bus.rvalid) begin
          if (pending_read == null)
            `uvm_fatal("PROTOCOL", "RVALID preceded accepted AR")
          if (bus.rready) begin
            pending_read.data = bus.rdata;
            pending_read.resp = bus.rresp;
            observed.write(pending_read);
            pending_read = null;
          end else begin
            pending_read.stalled = 1;
          end
        end
      end
    endtask
  endclass
