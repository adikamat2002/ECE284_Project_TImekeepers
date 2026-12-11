# Part2_Diff_Processing

- `verilog/`: Part 2 RTL and `core_tb.v`.
- `sim/`: `filelist`, stimulus, expected files and the generator script `part2.py`.

Run from `sim/`:

```
iverilog -c filelist -o compiled
vvp compiled
```

dXi is computed by `sim/part2.py` (emulating the host), not in RTL. One simulation runs both the differential and the conventional method and prints the pass and cycle counts of each.
