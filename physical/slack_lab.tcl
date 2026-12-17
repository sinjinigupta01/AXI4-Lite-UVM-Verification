# Reuse ONE fixed route. No resynthesis or edits to the project SDC.
set base [lindex [glob /out/results/nangate45/*/base] 0]
read_liberty [lindex [glob /out/objects/binary_libs/nangate45/*typical*.blib] 0]
read_db $base/6_final.odb
read_sdc $base/6_final.sdc
set_propagated_clock [all_clocks]
if {[file exists $base/6_final.spef]} {
  read_spef $base/6_final.spef
} else {
  define_process_corner -ext_model_index 0 X
  extract_parasitics -ext_model_file platforms/nangate45/rcx_patterns.rules
  write_spef /out/reextracted.spef
  read_spef /out/reextracted.spef
}
check_setup -verbose > /out/check_setup.rpt
foreach {label setup hold} {
  clean      0.10 0.10
  setup_bug  4.10 0.10
  hold_bug   0.10 0.15
  restored   0.10 0.10
} {
  set_clock_uncertainty -setup $setup [get_clocks core]
  set_clock_uncertainty -hold $hold [get_clocks core]
  puts "LAB $label setup_uncertainty=$setup hold_uncertainty=$hold"
  foreach path {max min} {
    report_checks -path_delay $path -sort_by_slack -group_path_count 10000 \
      -endpoint_path_count 1 -digits 5 > /out/${label}_${path}.rpt
  }
  report_wns -max -digits 5
  report_tns -max -digits 5
  report_wns -min -digits 5
  report_tns -min -digits 5
}
