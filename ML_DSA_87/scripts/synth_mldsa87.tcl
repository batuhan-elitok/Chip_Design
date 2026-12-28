# Run from ML_DSA_87 root:
#   vivado -mode batch -source scripts/synth_mldsa87.tcl -tclargs xc7a35tcpg236-1 10.0
# Out-of-context synthesis + place & route characterization for ML-DSA-87 production secure wrapper.
if {$argc != 2} {error "Usage: -tclargs <FPGA part> <period_ns>"}
set part   [lindex $argv 0]
set period [lindex $argv 1]
if {![string is double -strict $period] || $period <= 0} {error "Period must be positive"}

set top mldsa87_secure_wrapper
set dir build/synth_mldsa87/${part}_${period}ns
file mkdir $dir

create_project -in_memory -part $part
read_verilog [glob rtl/*.v]

set xdc_file $dir/ooc.xdc
set fh [open $xdc_file w]
puts $fh "create_clock -name core_clk -period $period \[get_ports clk\]"
close $fh
read_xdc -mode out_of_context $xdc_file

synth_design -top $top -part $part -mode out_of_context -generic TEST_DETERMINISTIC=0
report_utilization -file $dir/util_synth.rpt
report_timing_summary -file $dir/timing_synth.rpt

opt_design
place_design
phys_opt_design
route_design
report_utilization -file $dir/util_route.rpt
report_timing_summary -file $dir/timing_route.rpt
report_power -file $dir/power_estimate.rpt
write_checkpoint -force $dir/routed.dcp
close_project
puts "SYNTH_ROUTE_COMPLETE: $dir"
