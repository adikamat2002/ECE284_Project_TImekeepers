# Part2_Diff_Processing/sim

## What goes here

- `filelist`: every design file plus `../verilog/core_tb.v`, as paths relative to this folder. Name it exactly `filelist`, with no extension, and do not use absolute paths.
- `weight_kij0.txt` to `weight_kij8.txt`: the weights W.
- Stimulus: the high and low nibbles of X0, and ΔX1, ΔX2, ΔX3.
- Expected outputs: the golden Y0 and the reconstructed Y1, Y2, Y3.
- Any other text file your testbench reads.
- The provided input frames `X0.txt` to `X3.txt` (the updated version, where every value is an unsigned 8-bit number).
- The Python notebook or script that reads the frames and your weights and writes the files above. It also computes the accuracy analysis for the report:
  - For each frame, the error of the reconstructed Yi against W × Xi computed with the full 8-bit Xi (max error, MSE or SQNR).
  - The fraction of ΔXi values that saturate at 4 bits.

Suggested names: `x0_high.txt`, `x0_low.txt`, `dx1.txt`, `dx2.txt`, `dx3.txt`, `y0.txt`, `y1.txt`, `y2.txt`, `y3.txt`. If you use other names, list them in `../README.md`.

If your RTL computes ΔXi, the testbench reads the frame files instead of `dx1.txt` to `dx3.txt`.
