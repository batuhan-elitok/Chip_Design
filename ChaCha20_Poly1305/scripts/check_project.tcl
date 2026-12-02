# Opens a supplied XPR and verifies that all package-local sources resolve.
if {$argc != 1} { error "usage: <project.xpr>" }
set xpr [file normalize [lindex $argv 0]]
open_project $xpr
update_compile_order -fileset sources_1
update_compile_order -fileset sim_1

set missing 0
foreach f [get_files] {
  if {![file exists $f]} {
    puts "MISSING_FILE: $f"
    incr missing
  }
}
puts "PROJECT_DIRECTORY: [get_property DIRECTORY [current_project]]"
puts "PROJECT_SOURCE_COUNT: [llength [get_files]]"
puts "PROJECT_MISSING_FILES: $missing"
if {$missing != 0} { error "$missing project files are missing" }
puts "PROJECT_OPEN_CHECK: PASS"
close_project
