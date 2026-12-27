  class axi_pin_monitor extends uvm_monitor;
    `uvm_component_utils(axi_pin_monitor)
    virtual axi_lite_if bus;
    uvm_analysis_port #(axi_pin_sample) observed;

    function new(string name, uvm_component parent);
      super.new(name, parent);
      observed = new("observed", this);
    endfunction

    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if (!uvm_config_db#(virtual axi_lite_if)::get(this, "", "bus", bus))
        `uvm_fatal("CONFIG", "Missing AXI interface")
    endfunction

    task run_phase(uvm_phase phase);
      axi_pin_sample pins;
      forever begin
        // Sample before registered updates.
        @(posedge bus.clk);
        pins = new("pins");
        pins.rst_n = bus.rst_n;
        pins.awvalid = bus.awvalid;
        pins.awready = bus.awready;
        pins.wvalid = bus.wvalid;
        pins.wready = bus.wready;
        pins.bvalid = bus.bvalid;
        pins.bready = bus.bready;
        pins.arvalid = bus.arvalid;
        pins.arready = bus.arready;
        pins.rvalid = bus.rvalid;
        pins.rready = bus.rready;
        pins.awaddr = bus.awaddr;
        pins.wdata = bus.wdata;
        pins.wstrb = bus.wstrb;
        pins.araddr = bus.araddr;
        pins.rdata = bus.rdata;
        pins.bresp = bus.bresp;
        pins.rresp = bus.rresp;
        observed.write(pins);
      end
    endtask
  endclass
