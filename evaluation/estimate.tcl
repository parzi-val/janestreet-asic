read_liberty $::env(EVAL_LIBERTY)
read_verilog $::env(EVAL_NETLIST)
link_design tt_um_js_protocol_emulator

# Compare clocked logic with ideal clocks and without extracted interconnect.
# The first stages of the async host, input, and reset synchronizers receive no
# external timing budget in this comparison.
create_clock -name core_clk -period 16.6666667 [get_ports clk]
set_false_path -from [get_ports {ui_in* uio_in* rst_n ena}]
set_output_delay -clock core_clk 0 [all_outputs]
set_load 0.006 [all_outputs]
report_worst_slack -digits 3
report_checks -path_delay max -fields {slew capacitance net}
