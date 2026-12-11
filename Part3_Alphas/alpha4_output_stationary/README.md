# alpha4: Output stationary

- `hardware/verilog/`: RTL (`os_alpha = 1`, including `ififo.v`) and `core_tb.v`.
- `hardware/sim/`: `filelist`, the OS stimulus (`os_*.txt`, `out_raw.txt`, `out.txt`), and `gen_os_stim.py`, which builds the OS files from the WS files in the same folder (`python3 gen_os_stim.py .`).

Run from `hardware/sim/` with `iverilog -c filelist -o compiled` and `vvp compiled`.

OS or WS mode is selected at run time by `inst[36]`.
