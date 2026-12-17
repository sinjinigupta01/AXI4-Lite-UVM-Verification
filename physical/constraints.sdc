current_design axi_lite_peripheral
create_clock -name core -period 5.0 [get_ports clk]
# Budget both interface directions.
set_input_delay 0.5 -clock core [all_inputs -no_clock]
set_output_delay 0.5 -clock core [all_outputs]
set_clock_uncertainty 0.1 [get_clocks core]
