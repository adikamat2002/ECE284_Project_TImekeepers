#!/usr/bin/env bash
# Usage (from project/):  ./run.sh <test> [--wave] [--stim <dir>]
#
# Every hardware version is a self-contained folder under hardware/ (its own RTL, testbench,
# stimulus, filelist and run.sh); this script only forwards to them.
#
#   base        weight stationary, Part 1 layer             hardware/baseline
#   os          output stationary, Part 1 layer             hardware/alphas/output_stationary
#   gating      zero-weight gating (arch=1), Part 1 layer   hardware/alphas/zero_gating
#   gating-b5   zero-weight gating, block 5                 hardware/alphas/zero_gating
#   tiling      tiling, real block-5 layer, 64x2 tiles      hardware/alphas/tiling
#   requant     requant + tiling, block 5, 3 passes         hardware/alphas/requant
#   vusa        VUSA (arch=2), generated sparse layer       hardware/alphas/vusa (W_SPARSITY SEED MACS NO_SPLIT env vars)
#   part2-diff  Part 2 differential, then accuracy analysis hardware/part2
#   part2-conv  Part 2 conventional, then accuracy analysis hardware/part2
#   build       compile every version, no simulation
#   regress     all of the tests above, with a PASS / FAIL table (~3.5 min)
#
# Each folder can also be used on its own: hardware/<folder>/run.sh [test|build] [--wave].
set -e
cd "$(dirname "$0")"

folders="baseline alphas/output_stationary alphas/zero_gating alphas/tiling alphas/requant alphas/vusa part2"

test=${1:-}; shift || true
case $test in
  base)                  dir=baseline ;;
  os)                    dir=alphas/output_stationary ;;
  gating|gating-b5)      dir=alphas/zero_gating ;;
  tiling)                dir=alphas/tiling ;;
  requant)               dir=alphas/requant ;;
  vusa)                  dir=alphas/vusa ;;
  part2-diff|part2-conv) dir=part2 ;;
  build)
    for d in $folders; do echo "==== hardware/$d"; hardware/$d/run.sh build; done
    exit 0 ;;
  regress) exec ./regress.sh ;;
  *) sed -n '2,19p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac
exec hardware/$dir/run.sh "$test" "$@"
