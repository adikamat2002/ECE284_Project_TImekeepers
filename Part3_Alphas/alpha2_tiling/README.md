# alpha2: Tiling

- `hardware/verilog/`: RTL (`tiling_alpha = 1`) and `core_tb.v`.
- `hardware/sim/`: `filelist` and the stimulus for a real VGG16 block-5 layer. `tiled_stim.py` holds the functions that wrote these files.

Run from `hardware/sim/` with `iverilog -c filelist -o compiled` and `vvp compiled`.
