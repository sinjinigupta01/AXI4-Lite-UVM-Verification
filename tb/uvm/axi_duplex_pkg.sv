package axi_duplex_pkg;
  import uvm_pkg::*;
  import axi_lite_pkg::*;
  `include "uvm_macros.svh"
  `uvm_analysis_imp_decl(_duplex_intent)

  `include "tb/uvm/duplex/axi_duplex_item.svh"
  `include "tb/uvm/duplex/axi_lane_driver.svh"
  `include "tb/uvm/duplex/axi_pin_monitor.svh"
  `include "tb/uvm/duplex/axi_duplex_scoreboard.svh"
  `include "tb/uvm/duplex/axi_duplex_env.svh"
  `include "tb/uvm/duplex/axi_duplex_test.svh"
endpackage
