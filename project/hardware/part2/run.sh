#!/usr/bin/env bash
# Part 2: differential processing of 4 consecutive frames (own core/corelet/SFP, shared array RTL).
#
# Self-contained: the RTL in verilog/ (listed in filelist), the testbench(es) and the stimulus
# all live in this folder, and the parameter defaults in verilog/ already select this version.
#
# Usage (from any directory):
#   ./run.sh                     build and simulate every test below
#   ./run.sh <test>              one test
#   ./run.sh build               compile every test only (iverilog -Wall), no simulation
#   ./run.sh <test> --wave       also dump a VCD and open it in GTKWave
#   ./run.sh <test> --stim <dir> run the test on another stimulus folder
#
# Tests (name | testbench | stimulus folder | extra iverilog parameters):
#   part2-diff  core_tb_part2      sim                        -P core_tb_part2.conv_mode=0
#   part2-conv  core_tb_part2      sim                        -P core_tb_part2.conv_mode=1
# sim/input/X0..X3.txt are the provided frames; sim/weight_itile0_otile0_kij*.txt are the
# Part 1 weights (copied from baseline/sim). python/part2.py gen writes the rest of sim/.

set -e
root="$(cd "$(dirname "$0")" && pwd)"

tests=(
  "part2-diff core_tb_part2 sim -P core_tb_part2.conv_mode=0"
  "part2-conv core_tb_part2 sim -P core_tb_part2.conv_mode=1"
)

pre()  { :; }   # hooks run before / after a test's simulation (cwd = this folder)
post() { :; }
pre() {   # stimulus and per-tile psum goldens from the provided frames
  [ -f sim/psum_t0_diff.txt ] || python3 python/part2.py gen sim/input sim --psum
}
post() {  # accuracy analysis of the hardware outputs
  mode=${1#part2-}
  python3 python/part2.py analyze sim sim/y_hw_$mode.txt --mode $mode
}

wave=0; build_only=0; stim=""; sel=()
while [ $# -gt 0 ]; do
  case $1 in
    --wave) wave=1 ;;
    --stim) [ -d "${2:-}" ] || { echo "--stim: no folder ${2:-}"; exit 1; }; stim="$(cd "$2" && pwd)"; shift ;;
    build)  build_only=1 ;;
    -h|--help) sed -n '2,/^set -e/p' "$root/run.sh" | sed '$d' | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) sel+=("$1") ;;
  esac
  shift
done
cd "$root"

mkdir -p build
found=0
for entry in "${tests[@]}"; do
  read -r name top dir params <<<"$entry"
  if [ ${#sel[@]} -gt 0 ] && [[ " ${sel[*]} " != *" $name "* ]]; then continue; fi
  found=1
  params=$(eval echo "$params")
  echo "+ iverilog -Wall -Wno-timescale -s $top $params -o build/$name \$(cat filelist) verilog/$top.v"
  iverilog -Wall -Wno-timescale -s $top $params -o build/$name $(cat filelist) verilog/$top.v
  [ $build_only -eq 1 ] && continue
  if [ "$dir" = "-" ] && [ -z "$stim" ]; then echo "  ($name is built only: )"; continue; fi
  if [ -n "$stim" ]; then dir=$stim; else pre "$name"; fi
  mkdir -p "$dir"
  dump=""; [ $wave -eq 1 ] && dump=+dump
  echo "+ (cd $dir && vvp $root/build/$name $dump)"
  (cd "$dir" && vvp "$root/build/$name" $dump)
  [ -n "$stim" ] || post "$name"
  if [ $wave -eq 1 ]; then
    save=""; [ -f "-" ] && save=$root/-
    gtkwave "$dir/$top.vcd" $save >/dev/null 2>&1 &
  fi
done
[ $found -eq 1 ] || { echo "unknown test: ${sel[*]} (see ./run.sh --help)"; exit 1; }
