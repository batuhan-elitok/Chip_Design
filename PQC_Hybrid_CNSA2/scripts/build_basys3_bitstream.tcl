# Run from PQC_Hybrid_CNSA2 root:
#   vivado -mode batch -source scripts/build_basys3_bitstream.tcl -tclargs route
#   vivado -mode batch -source scripts/build_basys3_bitstream.tcl -tclargs bitstream
# Full-system Basys 3 (xc7a35tcpg236-1) 100 MHz implementation & bitstream build
# for pqc_hybrid_basys3_top (ML-KEM-1024 + AES-256-GCM + USB-UART).
set mode "bitstream"
if {$argc >= 1} { set mode [lindex $argv 0] }

set part      xc7a35tcpg236-1
set top       pqc_hybrid_basys3_top
set root      [file normalize [file join [file dirname [info script]] ..]]
set chip_root [file normalize [file join $root ..]]
set dir       [file join $root build basys3_uart_top]
file mkdir $dir

create_project -in_memory -part $part
read_verilog [glob -directory [file join $chip_root PolyCrypto rtl] *.v]
read_verilog [glob -directory [file join $chip_root AES-256-GCM rtl] *.v]
read_verilog [glob -directory [file join $root rtl] *.v]
read_verilog [glob -directory [file join $root rtl fpga] *.v]
read_xdc [file join $root constraints basys3_pqc_hybrid.xdc]

synth_design -top $top -part $part -generic IMPL=1
report_utilization -file [file join $dir util_synth.rpt]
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

if {$mode eq "bitstream"} {
    write_bitstream -force [file join $dir pqc_hybrid_basys3.bit]
    puts "BITSTREAM_COMPLETE: [file join $dir pqc_hybrid_basys3.bit]"
} else {
    puts "ROUTE_COMPLETE: $dir"
}
close_project
