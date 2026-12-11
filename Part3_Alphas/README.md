# Part3_Alphas

- `alpha1_looped_vgg/`: looped VGG16 (software).
- `alpha2_tiling/`: tiling for wide layers (hardware).
- `alpha3_requant/`: on-chip requantization (hardware + software).
- `alpha4_output_stationary/`: output-stationary dataflow (hardware).
- `alpha5_vusa/`: VUSA sparse array (hardware).

Zero-weight gating has no folder: set `parameter arch = 1` in the `core_tb.v` of `Part1_Vanilla/hardware` or `alpha2_tiling/hardware`.

Run any hardware alpha from its `hardware/sim/` folder with `iverilog -c filelist -o compiled` and `vvp compiled`.
