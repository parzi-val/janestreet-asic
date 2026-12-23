read_liberty $::env(EVAL_LIBERTY)
read_verilog $::env(EVAL_NETLIST)
link_design edge_sampler

create_clock -name core_clk -period 16.6666667 [get_ports clk]
set_false_path -from [get_ports {pins* rst_n}]
set_output_delay -clock core_clk 0 [all_outputs]
set_load 0.006 [all_outputs]
report_worst_slack -digits 3
report_checks -path_delay max -fields {slew capacitance net}
