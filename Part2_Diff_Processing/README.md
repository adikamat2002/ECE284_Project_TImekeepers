# Part2_Diff_Processing

Project Part 2: differential input processing for video frames.

## What goes here

- `verilog/`: the full design, extended from `Part1_Vanilla/hardware`, and a new `core_tb.v` for this part.
- `sim/`: `filelist`, the stimulus and expected-output files, and the Python code that generates them.

## What the design computes

All passes use the same weights W, loaded into the PEs once and never reloaded.

1. **Y0 = W × X0** at 8-bit precision, on the systolic array, in two passes: Y0 = 16 × (W × X0_high) + (W × X0_low).
2. **ΔXi = Xi − X0** for i = 1, 2, 3, one pass each.
3. **Yi = Y0 + W × ΔXi**: the raw convolution outputs (psums), with no ReLU.

The conventional method needs 2 passes per 8-bit frame. The differential method needs 2 passes for X0 and 1 per delta frame.

## Expected RTL changes

- **PE/MAC**: a mode signal so the 4-bit PE handles both unsigned activations (X0 nibbles) and signed activations (ΔX).
- **SFP**: shift-and-add of the two nibble passes for Y0, and addition of Y0 to W × ΔXi.
- **Memory**: storage for X0, ΔXi and the stored Y0 (for example, a dedicated psum SRAM bank). Check that the accumulator is wide enough.
- **Control**: sequence 2 passes for X0, then 1 per delta frame, with W kept loaded.

## How TAs check it

```
cd Part2_Diff_Processing/sim
iveri filelist
irun
```

The design must compile with no errors. The hardware Y0 and Y1 to Y3 must match the expected files exactly, and the testbench must print the number of passes (or cycles) for the conventional and the differential method.

## Add to this README before you submit

- Whether ΔXi is computed by the testbench (emulating the host or DRAM) or in RTL.
- The pass or cycle counts from your simulation.

Put the accuracy analysis (see `sim/README.md`) in your report in `Part4_docs`.

## Our notes

- ΔXi is computed in Python (`sim/part2.py gen`, emulating the host), not in RTL. The testbench reads the precomputed nibble and delta files.
- Passes / cycles: differential 720 passes, 112,062 cycles; conventional 1,152 passes, 159,438 cycles. One simulation runs both methods on the same hardware (differential first, then conventional) and prints both summaries and the comparison.
- File names: `act_t<tile>_x<i>h.txt` / `act_t<tile>_x<i>l.txt` (high/low nibbles), `act_t<tile>_d<i>.txt` (ΔXi), `y_diff.txt` (expected Y, differential), `y_ref.txt` (expected Y, conventional), `psum_t<tile>_diff.txt` / `psum_t<tile>_conv.txt` (expected PMEM psums of each tile, checked for both methods; written by `part2.py gen --psum`), `input/X0.txt` to `input/X3.txt` (frames), `weight_itile0_otile0_kij*.txt` (W).
