# Quartus sweep of (tiling_alpha, requant_alpha) on corelet. Run from project/fpga:
#   quartus_sh -t run_sweep.tcl                 ;# all 4 builds
#   quartus_sh -t run_sweep.tcl 1 1             ;# one build
#   quartus_sh -t run_sweep.tcl 1 1 virtual     ;# data buses as virtual pins
# Compile, slow 1200mV 100C Fmax and power at 20% toggle; reports go to results/, numbers to
# results/summary.txt. corelet has 464 I/O pins (560 with tiling_alpha = 1).
load_package flow

set family  "Cyclone IV GX"
set device  "EP4CGX150DF31I7AD"
# each configuration builds from its own self-contained hardware folder
proc rtl_dir {T R} {
  if {$R} { return "../hardware/alphas/requant/verilog" }
  if {$T} { return "../hardware/alphas/tiling/verilog" }
  return "../hardware/baseline/verilog"
}
set rtl {mac.v mac_tile.v mac_row.v vusa_spe.v vusa_row.v mac_array.v fifo_mux_2_1.v fifo_mux_8_1.v fifo_mux_16_1.v
         fifo_depth64.v fifo_depth16.v l0.v ififo.v ofifo.v sfp.v corelet.v}

set configs {{0 0} {1 0} {0 1} {1 1}}
set virtual 0
if {$argc >= 2} { set configs [list [list [lindex $argv 0] [lindex $argv 1]]] }
if {$argc >= 3 && [lindex $argv 2] eq "virtual"} { set virtual 1 }

file mkdir results
set summary [open results/summary.txt a]

foreach cfg $configs {
  lassign $cfg T R
  set name "corelet_t${T}_r${R}"
  project_new $name -overwrite
  set_global_assignment -name FAMILY $family
  set_global_assignment -name DEVICE $device
  set_global_assignment -name TOP_LEVEL_ENTITY corelet
  foreach f $rtl { set_global_assignment -name VERILOG_FILE "[rtl_dir $T $R]/$f" }
  set_global_assignment -name SDC_FILE corelet.sdc
  set_parameter -name tiling_alpha $T
  set_parameter -name requant_alpha $R
  set_parameter -name acc_bw 20
  # vectorless power, 20% toggle (assignment names not yet confirmed in 19.1)
  set_global_assignment -name POWER_DEFAULT_TOGGLE_RATE "20%"
  set_global_assignment -name POWER_DEFAULT_INPUT_IO_TOGGLE_RATE "20%"
  set_global_assignment -name POWER_USE_INPUT_FILES OFF
  if {$virtual} {
    foreach bus {xmem_q pmem_q pmem_d sfp_out rq_out} {
      set_instance_assignment -name VIRTUAL_PIN ON -to "${bus}\[*\]"
    }
  }
  export_assignments

  if {[catch {execute_flow -compile} err]} {
    puts $summary "$name: compile FAILED ($err)"
    project_close
    continue
  }
  if {[catch {execute_module -tool pow} err]} { puts $summary "$name: power FAILED ($err)" }
  project_close

  set out "results/t${T}_r${R}"
  file mkdir $out
  foreach rpt [glob -nocomplain output_files/${name}.*.summary output_files/${name}.sta.rpt output_files/${name}.pow.rpt output_files/${name}.fit.rpt] {
    file copy -force $rpt $out
  }
  puts $summary "==== $name (tiling_alpha=$T requant_alpha=$R virtual_pins=$virtual) ===="
  foreach s [glob -nocomplain output_files/${name}.fit.summary output_files/${name}.pow.summary] {
    set fh [open $s]; puts $summary [read $fh]; close $fh
  }
  # Fmax of the slow 1200mV 100C model
  if {[file exists output_files/${name}.sta.rpt]} {
    set fh [open output_files/${name}.sta.rpt]; set txt [read $fh]; close $fh
    set i [string first "Slow 1200mV 100C Model Fmax Summary" $txt]
    if {$i >= 0} { puts $summary [string range $txt $i [expr {$i + 700}]] }
  }
  flush $summary
}
close $summary
puts "done: see results/summary.txt"
