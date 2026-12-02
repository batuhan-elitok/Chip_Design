# Rebuilds the portable Vivado project from package-local sources.
set script_dir  [file dirname [file normalize [info script]]]
set package_dir [file normalize [file join $script_dir ..]]
set project_dir [file join $package_dir vivado_project]
set project_name chacha20_poly1305_final

create_project $project_name $project_dir -part xc7a35tcpg236-1 -force

set rtl_files [concat \
  [glob -nocomplain [file join $package_dir rtl chacha20 *.v]] \
  [glob -nocomplain [file join $package_dir rtl poly1305 *.v]] \
  [glob -nocomplain [file join $package_dir rtl aead *.v]] \
  [glob -nocomplain [file join $package_dir rtl fpga *.v]]]
set sim_files [glob -nocomplain [file join $package_dir sim *.v]]

add_files -fileset sources_1 -norecurse $rtl_files
add_files -fileset constrs_1 -norecurse \
  [file join $package_dir constraints basys3_aead.xdc]
add_files -fileset sim_1 -norecurse $sim_files

set_property top aead_basys3_top [get_filesets sources_1]
set_property top tb_aead_verify [get_filesets sim_1]
set_property target_language Verilog [current_project]
set_property xsim.simulate.runtime all [get_filesets sim_1]
update_compile_order -fileset sources_1
update_compile_order -fileset sim_1

puts "PROJECT_READY: [file join $project_dir ${project_name}.xpr]"
close_project
