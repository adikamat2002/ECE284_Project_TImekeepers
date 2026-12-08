# alpha3: On-chip requantization (with tiling)

- **Idea**: The SFP turns each finished sum into the next pass's 4-bit input (BN folded into a multiply, shift and clip) and writes it back to XMEM, so the looped block 5 (alpha1_looped_vgg) runs pass after pass without the host touching activations (`tiling_alpha = 1`, `requant_alpha = 1`).
- **Type**: both.
- **Files**: `hardware/verilog/` (RTL, `core_tb.v`), `hardware/sim/` (real block 5, 3 passes, 2 of 64 output tiles: `act_pass*.txt`, `weight.txt`, `rq_pass*.txt`, `meta.txt`, expected `sum_pass*.txt`, `rqout_pass*.txt`, `out.txt`; generator `tiled_stim.py`). `software/VGGNet16_DV_executed.ipynb` runs `features[24] -> [27] -> [29]` through this RTL with `software/core_tb_dv.v` and compares the array with PyTorch.
- **How to run**: `cd hardware/sim`, `iveri filelist`, `irun`.
- **Result**: 0 / 24 sum, 0 / 8 output and 0 requant mismatches, 417,554 cycles. In the notebook the array matches PyTorch on images 0-3.
