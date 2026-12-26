  class axi_item extends uvm_sequence_item;
    `uvm_object_utils(axi_item)
    rand bit write;
    rand bit [31:0] addr, data;
    rand bit [3:0] strb;
    bit [1:0] resp;
    rand write_order_t order;
    rand bit stalled;

    function new(string name = "axi_item");
      super.new(name);
    endfunction
  endclass

  class axi_random_item extends axi_item;
    `uvm_object_utils(axi_random_item)

    // Mix address classes.
    constraint address_mix {
      addr dist {32'h0 := 4, 32'h4 := 4, 32'h8 := 4, 32'hc := 4,
                 [32'h1:32'h3] :/ 4, [32'h10:32'h3f] :/ 4};
    }
    constraint write_request { write == 1; }
    constraint strobe_mix {
      strb dist {4'h0 := 2, 4'hf := 2, [4'h1:4'he] :/ 12};
    }

    function new(string name = "axi_random_item");
      super.new(name);
    endfunction
  endclass
