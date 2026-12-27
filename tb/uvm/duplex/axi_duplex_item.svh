  class axi_duplex_request extends uvm_object;
    `uvm_object_utils(axi_duplex_request)
    bit write;
    bit [31:0] addr, data;
    bit [3:0] strb;
    write_order_t order;
    int unsigned delay_cycles, hold_cycles;

    function new(string name = "axi_duplex_request");
      super.new(name);
    endfunction

    function axi_duplex_request snapshot();
      axi_duplex_request copy_req = new("intent");
      copy_req.write = write;
      copy_req.addr = addr;
      copy_req.data = data;
      copy_req.strb = strb;
      copy_req.order = order;
      copy_req.delay_cycles = delay_cycles;
      copy_req.hold_cycles = hold_cycles;
      return copy_req;
    endfunction
  endclass

  class axi_duplex_batch extends uvm_sequence_item;
    `uvm_object_utils(axi_duplex_batch)
    // Separate single-beat requests.
    axi_duplex_request requests[2];
    int unsigned count = 1;
    int unsigned completed;
    bit aborted;

    function new(string name = "axi_duplex_batch");
      super.new(name);
      foreach (requests[i])
        requests[i] = new($sformatf("request_%0d", i));
    endfunction
  endclass

  class axi_duplex_sequence extends uvm_sequence #(axi_duplex_batch);
    `uvm_object_utils(axi_duplex_sequence)
    axi_duplex_batch batch;

    function new(string name = "axi_duplex_sequence");
      super.new(name);
      batch = new("batch");
    endfunction

    task body();
      start_item(batch);
      finish_item(batch);
    endtask
  endclass

  class axi_pin_sample extends uvm_object;
    `uvm_object_utils(axi_pin_sample)
    logic rst_n;
    logic awvalid, awready, wvalid, wready, bvalid, bready;
    logic arvalid, arready, rvalid, rready;
    logic [31:0] awaddr, wdata, araddr, rdata;
    logic [3:0] wstrb;
    logic [1:0] bresp, rresp;

    function new(string name = "axi_pin_sample");
      super.new(name);
    endfunction
  endclass
