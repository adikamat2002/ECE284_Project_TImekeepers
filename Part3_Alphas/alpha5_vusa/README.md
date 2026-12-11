# alpha5: VUSA

- `hardware/verilog/`: RTL (`arch = 2`, including `vusa_row.v` and `vusa_spe.v`) and `core_tb.v`.
- `hardware/sim/`: `filelist` only, because the testbench generates its own sparse weights and expected outputs.

Run from `hardware/sim/` with `iverilog -c filelist -o compiled` and `vvp compiled`.

`W_SPARSITY`, `SEED`, `MACS` and `NO_SPLIT` at the top of `core_tb.v` set the sparsity, random seed, MACs per row, and whether passes are split.
