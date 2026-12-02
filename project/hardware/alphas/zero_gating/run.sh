#!/usr/bin/env bash
# Alpha: zero-weight gating (arch = 1): PEs with a zero weight do not toggle.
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
#   gating      core_tb            sim
#   gating-b5   core_tb_alpha      block5/pass0_64x2
# gating-b5 runs the real block-5 layer through the tiling flow (core_tb_alpha, tiling_alpha = 1).

set -e
root="$(cd "$(dirname "$0")" && pwd)"

tests=(
  "gating core_tb sim"
  "gating-b5 core_tb_alpha block5/pass0_64x2"
)

pre()  { :; }   # hooks run before / after a test's simulation (cwd = this folder)
post() { :; }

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
