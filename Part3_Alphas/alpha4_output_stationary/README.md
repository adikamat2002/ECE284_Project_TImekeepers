# alpha4: Output stationary

- **Idea**: The same array also runs output stationary (`os_alpha = 1`, selected at run time by `inst[36]`). Each PE keeps one output's sum while weights stream in from a new IFIFO.
- **Type**: hardware.
- **Files**: `hardware/verilog/` (RTL including `ififo.v`, `core_tb.v`), `hardware/sim/` (Part 1 layer in OS layout: `os_activation.txt`, `os_weight.txt`, expected `out_raw.txt` (pre-ReLU) and `out.txt`; `gen_os_stim.py` derives them from the WS files also in this folder).
- **How to run**: `cd hardware/sim`, `iveri filelist`, `irun`.
- **Result**: 0 / 16 pre-ReLU and 0 / 16 output mismatches. 942 cycles vs 1,673 for WS, PMEM writes/reads 32/32 vs 340/160, MAC utilization 100% vs 44%.
