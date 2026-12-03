# Out-of-context synthesis (and optional place/route) avoids physical I/O pads.
# vivado -mode batch -source scripts/run_ooc.tcl -tclargs xc7k70tfbv676-1 aes_axi_stream_wrapper route
set root [file normalize [file join [file dirname [info script]] ..]]
set part xc7k70tfbv676-1
set top aes_axi_stream_wrapper
set action synth
if {$argc >= 1} {set part [lindex $argv 0]}
if {$argc >= 2} {set top [lindex $argv 1]}
if {$argc >= 3} {set action [lindex $argv 2]}
if {$top ni {aes_axi_stream_wrapper aes_word_stream_top}} {error "Unknown top: $top"}
if {$action ni {synth route}} {error "Expected synth or route"}
set out [file join $root build ooc $part $top]
file mkdir $out
read_verilog [glob -directory [file join $root rtl] *.v]
read_xdc [file join $root constraints timer.xdc]
synth_design -top $top -part $part -mode out_of_context
report_utilization -file [file join $out utilization_synth.rpt]
report_timing_summary -file [file join $out timing_synth.rpt]
write_checkpoint -force [file join $out synth.dcp]
if {$action eq "route"} {
    opt_design
    place_design
    route_design
    report_drc -file [file join $out drc_route.rpt]
    report_utilization -file [file join $out utilization_route.rpt]
    report_timing_summary -file [file join $out timing_route.rpt]
    write_checkpoint -force [file join $out route.dcp]
}
