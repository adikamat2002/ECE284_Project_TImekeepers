# ECE 284 Project: Team TIme Keepers

- `Part1_Vanilla/`: VGG16 QAT (software) and the base 8x8 systolic array RTL (hardware).
- `Part2_Diff_Processing/`: differential video-frame processing RTL.
- `Part3_Alphas/`: alphas 1 to 5.
- `Part4_docs/`: report, poster, progress report, FPGA report.

Every hardware folder is self-contained. To run one, go to its `sim/` folder and run:

```
iveri filelist
irun
```
