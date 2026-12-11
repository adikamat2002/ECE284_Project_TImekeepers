# ECE 284 Project for The TIme Keepers

Team: Aditya Kamat, Aditya Sunkara, Arvindaksha Guru Prasath, Nachiket Laul, Rajeev Rajagopal, Taha Raja.

- `Part1_Vanilla/`: VGG16 QAT (software) and the base 8x8 systolic array RTL (hardware).
- `Part2_Diff_Processing/`: differential video-frame processing RTL.
- `Part3_Alphas/`: alphas 1 to 5.
- `Part4_docs/`: report, poster, progress report, FPGA report.

Every hardware folder is self-contained. To run one, go to its `sim/` folder and run:

```
iverilog -c filelist -o compiled
vvp compiled
```

## Folder breakdown

- `Part1_Vanilla/`
  - `software/`: QAT notebook for the squeezed 4-bit VGG16 (92.92% on CIFAR-10); it also writes the hardware stimulus.
  - `hardware/verilog/`: `core.v` (simulation top), `corelet.v` (FPGA top), the array, FIFOs, SFP, SRAMs and `core_tb.v`.
  - `hardware/sim/`: `filelist`, activations, weights and expected psums/outputs.
- `Part2_Diff_Processing/`
  - `verilog/`: Part 2 core, corelet and SFP (signed activations, nibble shift, Y0 reuse via YMEM) and `core_tb.v`.
  - `sim/`: the provided frames `input/X0-X3.txt`, nibble and dXi stimulus, expected outputs, and `part2.py`, which generates them.
- `Part3_Alphas/`
  - `alpha1_looped_vgg/`: looped VGG16 with shared weights (software).
  - `alpha2_tiling/`: tiling for wide layers with a 20-bit accumulator (hardware).
  - `alpha3_requant/`: on-chip requantization and multi-layer execution (hardware + software).
  - `alpha4_output_stationary/`: WS/OS dataflow, reconfigurable at run time (hardware).
  - `alpha5_vusa/`: VUSA sparse array (hardware).
- `Part4_docs/`: final report, poster, progress report and the FPGA results table.
