# Reproduces the routed core utilization and Fmax estimate.
set script_dir  [file dirname [file normalize [info script]]]
set package_dir [file normalize [file join $script_dir ..]]
set rtl_dir     [file join $package_dir rtl]
set out_dir     [file join $package_dir generated_reports core_ooc]
set part        xc7a35tcpg236-1
set period      8.000
file mkdir $out_dir

set sources [concat \
  [glob -nocomplain [file join $rtl_dir chacha20 *.v]] \
  [glob -nocomplain [file join $rtl_dir poly1305 *.v]] \
  [glob -nocomplain [file join $rtl_dir aead *.v]]]

create_project -in_memory -part $part
read_verilog $sources
synth_design -top chacha20_poly1305_aead -part $part -mode out_of_context
create_clock -period $period -name meas_clk [get_ports clk]
opt_design
place_design
phys_opt_design
route_design

set wns [get_property SLACK [get_timing_paths -delay_type max -max_paths 1]]
set whs [get_property SLACK [get_timing_paths -delay_type min -max_paths 1]]
set fmax [expr {1000.0 / ($period - $wns)}]
report_utilization -file [file join $out_dir utilization.rpt]
report_timing_summary -delay_type min_max -max_paths 20 \
  -file [file join $out_dir timing_summary.rpt]
report_route_status -file [file join $out_dir route_status.rpt]

set h [open [file join $out_dir timing_metrics.txt] w]
puts $h [format "wns_ns=%+.3f" $wns]
puts $h [format "whs_ns=%+.3f" $whs]
puts $h [format "critical_period_ns=%.3f" [expr {$period - $wns}]]
puts $h [format "fmax_mhz=%.2f" $fmax]
close $h
puts [format "CORE_OOC_DONE: Fmax %.2f MHz" $fmax]
