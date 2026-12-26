package axi_lite_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"

  typedef enum int {SAME_CYCLE, ADDRESS_FIRST, DATA_FIRST} write_order_t;
  `uvm_analysis_imp_decl(_intent)

  `include "tb/uvm/axi_item.svh"
  `include "tb/uvm/axi_driver.svh"
  `include "tb/uvm/axi_monitor.svh"
  `include "tb/uvm/axi_agent.svh"
  `include "tb/uvm/axi_scoreboard.svh"
  `include "tb/uvm/axi_coverage.svh"
  `include "tb/uvm/axi_env.svh"
  `include "tb/uvm/axi_sequence.svh"
  `include "tb/uvm/axi_test.svh"
endpackage
