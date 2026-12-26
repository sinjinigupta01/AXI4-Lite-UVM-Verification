  class axi_sequence extends uvm_sequence #(axi_item);
    `uvm_object_utils(axi_sequence)
    bit extended_test;
    int expected_reads, expected_writes;

    function new(string name = "axi_sequence");
      super.new(name);
    endfunction

    task access_register(bit write, bit [31:0] addr, bit [31:0] data = 0,
                         bit [3:0] strb = 0, write_order_t order = SAME_CYCLE,
                         bit stall = 0);
      axi_item item;
      item = axi_item::type_id::create("request");
      start_item(item);
      item.write = write;
      item.addr = addr;
      item.data = data;
      item.strb = strb;
      item.order = order;
      item.stalled = stall;
      finish_item(item);
      if (write)
        expected_writes++;
      else
        expected_reads++;
    endtask

    task body();
      bit [31:0] address;
      access_register(0, 0);
      access_register(1, 0, 32'h1234_abcd, 4'hf);
      access_register(0, 0);
      if (!extended_test)
        return;

      for (int order = 0; order < 3; order++) begin
        for (int stall = 0; stall < 2; stall++) begin
          access_register(1, 4, 32'h1122_3344, 4'hf, write_order_t'(order), 1'(stall));
          access_register(0, 4, 0, 0, SAME_CYCLE, 1'(stall));
          access_register(1, 32'h10, '1, 4'hf, write_order_t'(order), 1'(stall));
          access_register(0, 32'h10, 0, 0, SAME_CYCLE, 1'(stall));
        end
      end
      access_register(1, 1, '1, 4'hf);
      access_register(0, 1);
      access_register(0, 0);
      for (int mask = 0; mask < 16; mask++) begin
        address = 4 * $urandom_range(3, 0);
        access_register(1, address, $urandom(), 4'(mask),
                        write_order_t'($urandom_range(2, 0)), 1'($urandom()));
        access_register(0, address, 0, 0, SAME_CYCLE, 1'($urandom()));
      end
      for (int iteration = 0; iteration < 60; iteration++) begin
        address = 4 * $urandom_range(4, 0);
        access_register(1, address, $urandom(), 4'($urandom()),
                        write_order_t'($urandom_range(2, 0)), 1'($urandom()));
        access_register(0, address, 0, 0, SAME_CYCLE, 1'($urandom()));
      end
      for (int index = 0; index < 4; index++)
        access_register(0, 4 * index);
    endtask
  endclass

  class axi_random_sequence extends axi_sequence;
    `uvm_object_utils(axi_random_sequence)

    function new(string name = "axi_random_sequence");
      super.new(name);
    endfunction

    task body();
      // Retain directed coverage anchors.
      super.body();
      for (int i = 0; i < 128; i++) begin
        axi_random_item item = axi_random_item::type_id::create("random_access");
        start_item(item);
        if (item.randomize() == 0)
          `uvm_fatal("RANDOMIZE", "AXI request constraints failed")
        finish_item(item);
        expected_writes++;
        // Read the requested address.
        access_register(0, item.addr, 0, 0, SAME_CYCLE, !item.stalled);
      end
      `uvm_info("RANDOM_PASS", "128 randomized write/read pairs completed", UVM_LOW)
    endtask
  endclass
