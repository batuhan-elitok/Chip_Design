# Vivado GUI: source scripts/create_project.tcl (use an absolute path if needed)
# Batch: vivado -mode batch -source scripts/create_project.tcl
# Optional -tclargs <part> <top>
set root [file normalize [file join [file dirname [info script]] ..]]
set part xc7k70tfbv676-1
set top aes_axi_stream_wrapper
if {[info exists argc] && $argc >= 1} {set part [lindex $argv 0]}
if {[info exists argc] && $argc >= 2} {set top [lindex $argv 1]}
if {$top ni {aes_axi_stream_wrapper aes_word_stream_top}} {error "Unknown top: $top"}
set out [file join $root build vivado $top]
file mkdir $out
# The project is generated and can be recreated; source files remain outside build.
create_project -force aes_accelerator $out -part $part
set_property target_language Verilog [current_project]
add_files -norecurse [glob -directory [file join $root rtl] *.v]
add_files -fileset constrs_1 -norecurse [file join $root constraints timer.xdc]
add_files -fileset sim_1 -norecurse [glob -directory [file join $root tb] *.sv]
set_property top $top [get_filesets sources_1]
set_property top aes_axi_tb [get_filesets sim_1]
set_property top_lib xil_defaultlib [get_filesets sim_1]
update_compile_order -fileset sources_1
update_compile_order -fileset sim_1
puts "Created [file join $out aes_accelerator.xpr]"
puts "For wide IP implementation use scripts/run_ooc.tcl; normal implementation requires board pins."
