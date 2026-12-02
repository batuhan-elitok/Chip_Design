# Runs all package testbenches and writes individual logs plus a summary.
set script_dir  [file dirname [file normalize [info script]]]
set package_dir [file normalize [file join $script_dir ..]]
set xpr [file join $package_dir vivado_project chacha20_poly1305_final.xpr]
set opened_here 0

if {![file exists $xpr]} {
  source [file join $script_dir create_project.tcl]
}
if {[current_project -quiet] eq ""} {
  open_project $xpr
  set opened_here 1
}

set result_dir [file join $package_dir test_results]
file mkdir $result_dir
set project_dir [get_property DIRECTORY [current_project]]
set project_name [get_property NAME [current_project]]
set live_log [file join $project_dir ${project_name}.sim sim_1 behav xsim simulate.log]
set testbenches [list \
  tb_chacha_core tb_poly1305_core tb_aead_setup tb_aead_aad tb_aead_aad2 \
  tb_aead_text tb_aead_text_dec tb_aead_rfc tb_aead_verify \
  tb_aead_throughput tb_aead_uart]

set summary [open [file join $result_dir regression_status.txt] w]
set pass_count 0

foreach tb $testbenches {
  set result PASS
  set detail "completed without failure marker"
  set saved_log [file join $result_dir ${tb}.log]

  if {[catch {
    set_property top $tb [get_filesets sim_1]
    update_compile_order -fileset sim_1
    launch_simulation -simset sim_1 -mode behavioral
    if {![file exists $live_log]} { error "Simulation log not found: $live_log" }
    file copy -force $live_log $saved_log
    close_sim

    set h [open $saved_log r]
    set txt [read $h]
    close $h
    if {[regexp -nocase {(\[FAIL\]|FAIL:|ERROR:|TIMEOUT)} $txt]} {
      set result FAIL
      set detail "failure marker found in log"
    }
  } error_message]} {
    set result ERROR
    set detail $error_message
    catch {close_sim}
  }

  if {$result eq "PASS"} { incr pass_count }
  puts $summary "$tb=$result | $detail"
  flush $summary
  puts "TEST_RESULT: $tb $result"
}

puts $summary "summary=$pass_count/[llength $testbenches] PASS"
close $summary
set_property top tb_aead_verify [get_filesets sim_1]
puts "REGRESSION_DONE: $pass_count/[llength $testbenches] PASS"

if {$opened_here} { close_project }
