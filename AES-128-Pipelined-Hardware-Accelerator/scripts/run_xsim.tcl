# Run both self-checking testbenches in Vivado batch mode.
# vivado -mode batch -source scripts/run_xsim.tcl
set argc 0
set argv {}
source [file join [file dirname [info script]] create_project.tcl]
foreach top {aes_axi_tb aes_word_stream_tb} {
    set_property top $top [get_filesets sim_1]
    update_compile_order -fileset sim_1
    set_property xsim.simulate.runtime 0ns [get_filesets sim_1]
    launch_simulation -simset sim_1 -mode behavioral
    run all
    close_sim
}
puts "Review both testbench PASS summaries; a simulator error or missing PASS is a failure."
