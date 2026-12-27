  class axi_lane_driver extends uvm_driver #(axi_duplex_batch);
    `uvm_component_utils(axi_lane_driver)
    virtual axi_lite_if bus;
    uvm_analysis_port #(axi_duplex_request) intended;
    bit write_lane;
    int unsigned issued;

    function new(string name, uvm_component parent);
      super.new(name, parent);
      intended = new("intended", this);
    endfunction

    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if (!uvm_config_db#(virtual axi_lite_if)::get(this, "", "bus", bus))
        `uvm_fatal("CONFIG", "Missing AXI interface")
      if (!uvm_config_db#(bit)::get(this, "", "write_lane", write_lane))
        `uvm_fatal("CONFIG", "Missing channel direction")
    endfunction

    task idle();
      // Each lane owns its pins.
      if (write_lane) begin
        bus.awvalid = 0;
        bus.wvalid = 0;
        bus.bready = 0;
        bus.awaddr = 0;
        bus.wdata = 0;
        bus.wstrb = 0;
      end else begin
        bus.arvalid = 0;
        bus.rready = 0;
        bus.araddr = 0;
      end
    endtask

    task drive_batch(axi_duplex_batch batch);
      int unsigned issue = 0, retire = 0, elapsed = 0, stalls = 0;
      bit published = 0, aw_done = 0, w_done = 0;
      axi_duplex_request item;
      if (batch.count < 1 || batch.count > 2)
        `uvm_fatal("BATCH", "Invalid request count")
      batch.completed = 0;
      batch.aborted = 0;
      while (retire < batch.count) begin
        @(negedge bus.clk);
        if (!bus.rst_n) begin
          batch.aborted = 1;
          idle();
          return;
        end
        if (issue < batch.count) begin
          item = batch.requests[issue];
          if (item.write != write_lane)
            `uvm_fatal("DIRECTION", "Request reached wrong lane")
          if (!published) begin
            intended.write(item.snapshot());
            issued++;
            $display("DUPLEX_INTENT: write=%b n=%0d addr=%08h data=%08h strb=%h order=%0d delay=%0d hold=%0d",
                     item.write, issued, item.addr, item.data, item.strb,
                     item.order, item.delay_cycles, item.hold_cycles);
            published = 1;
          end
          // Offer next independent request.
          if (write_lane) begin
            bus.awaddr = item.addr;
            bus.wdata = item.data;
            bus.wstrb = item.strb;
            bus.awvalid = !aw_done && elapsed >= item.delay_cycles +
                          (item.order == DATA_FIRST ? 3 : 0);
            bus.wvalid = !w_done && elapsed >= item.delay_cycles +
                         (item.order == ADDRESS_FIRST ? 3 : 0);
          end else begin
            bus.araddr = item.addr;
            bus.arvalid = elapsed >= item.delay_cycles;
          end
        end else if (write_lane) begin
          bus.awvalid = 0;
          bus.wvalid = 0;
        end else
          bus.arvalid = 0;

        if (write_lane)
          bus.bready = stalls >= batch.requests[retire].hold_cycles;
        else
          bus.rready = stalls >= batch.requests[retire].hold_cycles;

        @(posedge bus.clk);
        // Reset aborts unretired requests.
        if (!bus.rst_n) begin
          batch.aborted = 1;
          @(negedge bus.clk);
          idle();
          return;
        end
        if (issue < batch.count) begin
          if (write_lane) begin
            aw_done |= bus.awvalid && bus.awready;
            w_done |= bus.wvalid && bus.wready;
          end
          if ((write_lane && aw_done && w_done) ||
              (!write_lane && bus.arvalid && bus.arready)) begin
            issue++;
            published = 0;
            elapsed = 0;
            aw_done = 0;
            w_done = 0;
          end else
            elapsed++;
        end
        if ((write_lane && bus.bvalid) || (!write_lane && bus.rvalid)) begin
          if ((write_lane && bus.bready) || (!write_lane && bus.rready)) begin
            retire++;
            batch.completed = retire;
            stalls = 0;
          end else
            stalls++;
        end
        if (retire > issue)
          `uvm_fatal("RETIRE", "Response before request acceptance")
      end
      @(negedge bus.clk);
      idle();
    endtask

    task run_phase(uvm_phase phase);
      idle();
      forever begin
        seq_item_port.get_next_item(req);
        wait (bus.rst_n);
        drive_batch(req);
        seq_item_port.item_done();
      end
    endtask
  endclass
