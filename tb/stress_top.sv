// The UVM and lightweight runners execute exactly the same bus cycles.
interface stress_if(input logic clk);
  logic rst_n, awvalid,wvalid,arvalid,bready,rready;
  logic awready,wready,arready,bvalid,rvalid,irq;
  logic [31:0] awaddr,wdata,araddr,rdata,ctrl,cfg,status,events,errors;
  logic [3:0] wstrb;
  logic [1:0] bresp,rresp;
  logic done;
  int unsigned model[8], addr, data, snapshot, mask, seed;
  bit a,d,b,r,be,re,bs,rs;
  int reads,writes,order_id,collisions;
  bit [11:0] wc;
  bit [3:0] rc;
  bit [47:0] mc;
  bit [15:0] resets;
  int policy;

  assert property (@(posedge clk) !rst_n |=> !rvalid && !bvalid);
  assert property (@(posedge clk) !rst_n |=> !irq && ctrl==0 && cfg==0);
  assert property (@(posedge clk) disable iff (!rst_n) bvalid && !bready |=> bvalid && $stable(bresp));
  assert property (@(posedge clk) disable iff (!rst_n) rvalid && !rready |=> rvalid && $stable({rresp,rdata}));
  assert property (@(posedge clk) disable iff (!rst_n) bvalid |-> !awready && !wready);
  assert property (@(posedge clk) disable iff (!rst_n) rvalid |-> !arready);
  assert property (@(posedge clk) disable iff (!rst_n) arvalid && arready |=> rvalid);
  assert property (@(posedge clk) disable iff (!rst_n) rvalid && rready |=> !rvalid);
  assert property (@(posedge clk) disable iff (!rst_n) bvalid && bready |=> !bvalid);
  assert property (@(posedge clk) disable iff (!rst_n) awvalid && awready |=> !awready);
  assert property (@(posedge clk) disable iff (!rst_n) wvalid && wready |=> !wready);
  assert property (@(posedge clk) disable iff (!rst_n) awvalid && awready && wvalid && wready |=> !bvalid);
  assert property (@(posedge clk) disable iff (!rst_n) bvalid |-> bresp inside {0,2});
  assert property (@(posedge clk) disable iff (!rst_n) rvalid |-> rresp inside {0,2});
  assert property (@(posedge clk) disable iff (!rst_n) rvalid && rresp==2 |-> rdata==0);
  assert property (@(posedge clk) disable iff (!rst_n) arvalid && arready && araddr==28 |=> rdata==32'h41584901);
  assert property (@(posedge clk) disable iff (!rst_n) arvalid && arready && araddr==4 |=> rdata==$past(status));
  assert property (@(posedge clk) disable iff (!rst_n) arvalid && arready && araddr==0 |=> rdata==$past(ctrl));
  assert property (@(posedge clk) disable iff (!rst_n) arvalid && arready && araddr==16 |=> rdata==$past(cfg));
  assert property (@(posedge clk) disable iff (!rst_n) arvalid && arready && (araddr>=32 || araddr[1:0]!=0) |=> rresp==2);
  assert property (@(posedge clk) disable iff (!rst_n) arvalid && arready && araddr<32 && araddr[1:0]==0 |=> rresp==0);

  function automatic int target();
    case ($urandom_range(11))
      8: return 3;
      9: return 'h20;
      10: return $urandom | 1;
      default: return $urandom_range(7)*4;
    endcase
  endfunction

  // All expected state comes from the pins, including hardware side effects.
  task automatic tick();
    bit accept_a,accept_d,accept_r;
    int slot;
    @(posedge clk);
    if (!rst_n) begin
      a=0; d=0; b=0; r=0;
      foreach(model[i]) model[i]=0;
      model[7]='h41584901;
    end else begin
      if ({rvalid,bvalid} !== {r,b} || ctrl!==model[0] || cfg!==model[4] ||
          irq!== (|(model[2]&model[3])))
        $fatal(1,"STATE seed=%0d time=%0t",seed,$time);
      if (r) begin
        if (rdata!==snapshot || rresp!==(re?2'b10:2'b00)) $fatal(1,"READ %0t",$time);
        if (rready) begin
          reads++; rc[2*re+rs]=1; r=0;
        end else rs=1;
      end
      if (b) begin
        if (bresp!==(be?2'b10:2'b00)) $fatal(1,"BRESP %0t",$time);
        if (bready) begin
          writes++; wc[4*order_id+2*be+bs]=1; b=0;
        end else bs=1;
      end
      if ((awvalid&&!awready)||(wvalid&&!wready)||(arvalid&&!arready))
        $fatal(1,"unexpected backpressure");
      accept_a=awvalid&&awready; accept_d=wvalid&&wready; accept_r=arvalid&&arready;
      if (accept_r) begin
        r=1; rs=0; re=(araddr>=32 || araddr[1:0]!=0);
        snapshot=re?0:(araddr==4?status:model[araddr[4:2]]);
        if (a&&d&&addr==araddr&&!re) collisions++;
      end
      if (a&&d) begin
        a=0; d=0; b=1; bs=0; be=0; slot=addr>>2;
        case(addr)
          0,12,16: model[slot]=(model[slot]&~mask)|(data&mask);
          8,20: model[slot]&=~(data&mask);
          default: be=1;
        endcase
      end
      model[2]|=events; model[5]|=errors; model[6]+=done;
      if (!a&&!d&&(accept_a||accept_d)) order_id=accept_a?(accept_d?0:1):2;
      if (accept_a) begin a=1; addr=awaddr; end
      if (accept_d) begin
        d=1; data=wdata;
        for(int i=0;i<4;i++) mask[8*i+:8]={8{wstrb[i]}};
      end
    end
    @(negedge clk);
  endtask
  task automatic reset_bus();
    rst_n=0; awvalid=0; wvalid=0; arvalid=0; bready=0; rready=0;
    done=0; events=0; errors=0; status=0;
    tick(); rst_n=1;
  endtask
  task automatic run_bus();
    int da,dw,dr,t;
    if (!$value$plusargs("CASE=%d",seed)) seed=1;
    reset_bus();
    // Abort each of the four pending states at each delay.
    for(int delay=0;delay<4;delay++) for(int p=0;p<4;p++) begin
      awvalid=(p==0||p==2); wvalid=(p==1||p==2); arvalid=p==3;
      awaddr=0; araddr=0; wdata='1; wstrb=15;
      tick(); awvalid=0; wvalid=0; arvalid=0;
      if(p==2) tick();
      repeat(delay) tick();
      if (!(p==0?a&&!d:p==1?d&&!a:p==2?bvalid:rvalid)) $fatal(1,"reset window");
      resets[4*p+delay]=1;
      reset_bus();
    end
    repeat(1024) begin
      awaddr=target(); araddr=target(); wdata=$urandom; wstrb=4'($urandom);
      da=$urandom_range(3); dw=$urandom_range(3); dr=$urandom_range(5);
      if ($urandom_range(3)==0) begin araddr=awaddr; dr=(da>dw?da:dw)+1; end
      t=0;
      do begin
        awvalid=(t==da); wvalid=(t==dw); arvalid=(t==dr);
        bready=1'($urandom); rready=1'($urandom);
        events=$urandom; errors=$urandom; status=$urandom; done=1'($urandom);
        tick();
        t++; if (t>100) $fatal(1,"timeout");
      end while(t<=da||t<=dw||t<=dr||a||d||b||r);
      policy=(awaddr==0||awaddr==12||awaddr==16)?0:(awaddr==8||awaddr==20)?1:2;
      mc[16*policy+int'(wstrb)]=1;
    end
    awvalid=0; wvalid=0; arvalid=0; tick();
    if(reads!=1024||writes!=1024||collisions==0||!(&resets)||a||d||b||r) $fatal(1,"drain");
    reset_bus(); tick();
    $display("STRESS_PASS %0d %0d %0d %0d %h %h %h %h",seed,reads,writes,collisions,wc,rc,mc,resets);
  endtask
endinterface

module stress_top;
  bit clk;
  always #5 clk=~clk;
  stress_if s(clk);
  axi_lite_peripheral dut(.clk(clk),.rst_n(s.rst_n),
    .status_i(s.status),.interrupt_set_i(s.events),.error_set_i(s.errors),
    .transfer_done_i(s.done),.control_o(s.ctrl),.configuration_o(s.cfg),.irq_o(s.irq),
    .awaddr(s.awaddr),
    .wdata(s.wdata),
    .araddr(s.araddr),
    .wstrb(s.wstrb),
    .awvalid(s.awvalid),
    .wvalid(s.wvalid),
    .arvalid(s.arvalid),
    .bready(s.bready),
    .rready(s.rready),
    .awready(s.awready),
    .wready(s.wready),
    .arready(s.arready),
    .bvalid(s.bvalid),
    .rvalid(s.rvalid),
    .bresp(s.bresp),
    .rresp(s.rresp),
    .rdata(s.rdata));
`ifdef WITH_UVM
  import uvm_pkg::*;
  `include "uvm_macros.svh"
  class stress_test extends uvm_test;
    `uvm_component_utils(stress_test)
    virtual stress_if bus;
    function new(string name,uvm_component parent);
      super.new(name,parent);
    endfunction
    task run_phase(uvm_phase phase);
      phase.raise_objection(this);
      if(!uvm_config_db#(virtual stress_if)::get(this,"","vif",bus))
        `uvm_fatal("BUS","No interface")
      bus.run_bus();
      phase.drop_objection(this);
    endtask
  endclass
  initial begin
    uvm_config_db#(virtual stress_if)::set(null,"*","vif",s);
    run_test("stress_test");
  end
`else
  initial begin s.run_bus(); $finish; end
`endif
endmodule
