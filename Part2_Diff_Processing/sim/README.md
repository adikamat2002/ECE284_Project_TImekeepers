# Part2_Diff_Processing/sim

- `filelist`: design files and `../verilog/core_tb.v`.
- `input/X0.txt` to `X3.txt`: the provided frames.
- `weight_itile0_otile0_kij*.txt`: weights W.
- `act_t<tile>_x<i>h.txt`, `act_t<tile>_x<i>l.txt`: high and low nibbles of frame i.
- `act_t<tile>_d<i>.txt`: dXi.
- `y_diff.txt`, `y_ref.txt`: expected outputs (differential, conventional).
- `psum_t<tile>_diff.txt`, `psum_t<tile>_conv.txt`: expected psums.
- `part2.py`: generates the files above.

To regenerate the files: `python3 part2.py gen input . --w . --psum`
