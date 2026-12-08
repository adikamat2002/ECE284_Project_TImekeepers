# alpha5: VUSA (virtually upscaled systolic array)

- **Idea**: Each row of 8 PEs shares 4 MACs; non-zero weights are mapped to MACs within reach, and rows with more than 4 non-zeros are split into extra passes (`arch = 2`, after Helal et al., VUSA, MOCAST 2025).
- **Type**: hardware.
- **Files**: `hardware/verilog/` (RTL including `vusa_row.v`, `vusa_spe.v`; `core_tb.v` drives `corelet` and generates its own 80%-sparse weights and expected outputs, so `sim/` has only the filelist).
- **How to run**: `cd hardware/sim`, `iveri filelist`, `irun`. Parameters `W_SPARSITY`, `SEED`, `MACS`, `NO_SPLIT` at the top of `core_tb.v`.
- **Result**: 0 / 360 psum and 0 / 16 output mismatches, 10 passes vs 9 dense at 80% sparsity. On the FPGA it came out worse than dense (+34.5% LEs, -32% Fmax), since a 4-bit MAC is too small to be worth sharing through muxes.
