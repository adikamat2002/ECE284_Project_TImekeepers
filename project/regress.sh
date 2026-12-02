#!/usr/bin/env bash
# ./run.sh regress (or ./regress.sh): runs every test of run.sh, each in its own hardware folder,
# and prints a PASS / FAIL table.
# A test passes when it builds without warnings, the testbench says so, and every
# "mismatches : x / n" line has x = 0 and n > 0.
set -u
cd "$(dirname "$0")"

[ -f hardware/alphas/tiling/block5/pass0_64x2/meta.txt ] && [ -f hardware/alphas/requant/block5/sampled_3pass/meta.txt ] ||
  { echo "block-5 stimulus missing in hardware/alphas/{tiling,requant}/block5: run software/VGGNet16_Looped_Mac_GPU_executed.ipynb"; exit 1; }

tests=(
  "base        WS, Part 1 layer"
  "os          output stationary, Part 1 layer"
  "tiling      tiling, real block-5 layer, 64x2 tiles"
  "requant     requant, real block-5 layer, 3 passes"
  "gating      arch=1, Part 1 layer"
  "gating-b5   arch=1, real block-5 layer, 64x2 tiles"
  "vusa        arch=2, generated 80 %-sparse layer"
  "part2-diff  Part 2 differential, provided frames"
  "part2-conv  Part 2 conventional, provided frames"
)

results=()
fails=0
for entry in "${tests[@]}"; do
  t=${entry%% *}
  echo "---- $t"
  ok=1
  out=$(./run.sh $t 2>&1) || ok=0
  echo "$out" | grep -qi 'warning:' && ok=0                     # build warnings count as failures
  echo "$out" | grep -qE "No error detected|^  PASS$"          || ok=0
  echo "$out" | grep -i mismatch | grep -qE '/ 0([^0-9]|$)'    && ok=0
  echo "$out" | grep -i mismatch | grep -qE '[0-9]+ / [1-9]'   || ok=0
  cyc=$(echo "$out" | sed -n 's/.*total cycles[^:]*: \([0-9]*\).*/\1/p; s/^  cycles[^:]*: \([0-9]*\).*/\1/p; s/.*array cycles \([0-9]*\).*/\1/p' | head -1)
  if [ $ok -eq 1 ]; then results+=("PASS  $entry  ($cyc cycles)")
  else results+=("FAIL  $entry"); fails=$((fails+1)); echo "$out" | tail -15; fi
done

echo "================ regression ================"
printf '%s\n' "${results[@]}"
if [ $fails -eq 0 ]; then echo "ALL PASS (${#results[@]} tests)"; else echo "$fails FAILURE(S)"; exit 1; fi
