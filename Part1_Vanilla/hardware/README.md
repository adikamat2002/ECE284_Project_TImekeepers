# Part1_Vanilla/hardware

- `verilog/`: design files and `core_tb.v`.
- `sim/`: `filelist`, stimulus and expected files.

Run from `sim/`:

```
iverilog -c filelist -o compiled
vvp compiled
```

For zero-weight gating, set `parameter arch = 1` at the top of `core_tb.v`.
