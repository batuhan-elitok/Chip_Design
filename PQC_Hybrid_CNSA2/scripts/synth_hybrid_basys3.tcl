# Run from PQC_Hybrid_CNSA2 root:
#   vivado -mode batch -source scripts/synth_hybrid_basys3.tcl -tclargs xc7a35tcpg236-1 30.0
# Out-of-context synthesis + place & route characterization for PQC Hybrid CNSA 2.0
# (ML-KEM-1024 mlkem_secure_wrapper + AES-256-GCM aes256_gcm_top) on Basys 3.
if {$argc != 2} {error "Usage: -tclargs <FPGA part> <period_ns>"}
set part   [lindex $argv 0]
set period [lindex $argv 1]
if {![string is double -strict $period] || $period <= 0} {error "Period must be positive"}

set root      [file normalize [file join [file dirname [info script]] ..]]
set chip_root [file normalize [file join $root ..]]
set top       pqc_cnsa2_hybrid_top
set dir       [file join $root build synth_hybrid ${part}_${period}ns]
file mkdir $dir

create_project -in_memory -part $part
read_verilog [glob -directory [file join $chip_root PolyCrypto rtl] *.v]
read_verilog [glob -directory [file join $chip_root AES-256-GCM rtl] *.v]
read_verilog [glob -directory [file join $root rtl] *.v]

set xdc_file [file join $dir ooc.xdc]
set fh [open $xdc_file w]
puts $fh "create_clock -name core_clk -period $period \[get_ports clk\]"
close $fh
read_xdc -mode out_of_context $xdc_file

synth_design -top $top -part $part -mode out_of_context -generic IMPL=1 -generic TEST_DETERMINISTIC=0
report_utilization -file [file join $dir util_synth.rpt]
report_utilization -hierarchical -hierarchical_depth 2 -file [file join $dir util_hier_synth.rpt]
report_timing_summary -file [file join $dir timing_synth.rpt]

opt_design
place_design
phys_opt_design
route_design
report_drc -file [file join $dir drc_route.rpt]
report_utilization -file [file join $dir util_route.rpt]
report_utilization -hierarchical -hierarchical_depth 2 -file [file join $dir util_hier_route.rpt]
report_timing_summary -file [file join $dir timing_route.rpt]
report_power -file [file join $dir power_estimate.rpt]
write_checkpoint -force [file join $dir routed.dcp]
close_project
puts "SYNTH_ROUTE_COMPLETE: $dir"
