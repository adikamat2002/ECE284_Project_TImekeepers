# alpha2: Tiling

- **Idea**: Run a layer wider than 8 channels by cutting it into 8x8 tiles. The SFP accumulates across input tiles; accumulators and PMEM lanes are widened to 20 bits (`tiling_alpha = 1`).
- **Type**: hardware.
- **Files**: `hardware/verilog/` (RTL, `core_tb.v`), `hardware/sim/` (real VGG16 block-5 layer, pass 0, 64 x 2 tiles: `act_pass0.txt`, `weight.txt`, `meta.txt`, expected `sum_pass0.txt`, `out.txt`; generator `tiled_stim.py`).
- **How to run**: `cd hardware/sim`, `iveri filelist`, `irun`.
- **Result**: 0 / 8 sum and 0 / 8 output mismatches, 139,152 cycles.
