# Synthesizes the complete Basys 3 project and writes a utilization report.
set script_dir  [file dirname [file normalize [info script]]]
set package_dir [file normalize [file join $script_dir ..]]
set xpr [file join $package_dir vivado_project chacha20_poly1305_final.xpr]

if {![file exists $xpr]} {
  source [file join $script_dir create_project.tcl]
}
open_project $xpr
reset_run synth_1
launch_runs synth_1 -jobs 2
wait_on_run synth_1

set status [get_property STATUS [get_runs synth_1]]
puts "SYNTHESIS_STATUS: $status"
if {![string match "*Complete*" $status]} {
  error "Synthesis did not complete successfully: $status"
}

open_run synth_1
set out_dir [file join $package_dir generated_reports project_synthesis]
file mkdir $out_dir
report_utilization -file [file join $out_dir utilization_synth.rpt]
report_timing_summary -file [file join $out_dir timing_synth.rpt]
puts "PROJECT_SYNTHESIS_DONE"
close_project
