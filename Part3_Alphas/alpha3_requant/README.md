# alpha3: On-chip requantization

- `hardware/verilog/`: RTL (`tiling_alpha = 1`, `requant_alpha = 1`) and `core_tb.v`.
- `hardware/sim/`: `filelist` and the stimulus (real block-5 layer, 3 passes).
- `software/`: `VGGNet16_DV_executed.ipynb` (+ PDF), which runs three layers through the RTL with `core_tb_dv.v` and compares the results with PyTorch; and `models/`.

Run from `hardware/sim/` with `iverilog -c filelist -o compiled` and `vvp compiled`.
