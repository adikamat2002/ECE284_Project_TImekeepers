# Part1_Vanilla/hardware

- `verilog/`: design files and `core_tb.v`.
- `sim/`: `filelist`, stimulus and expected files.

Run from `sim/`:

```
iveri filelist
irun
```

For zero-weight gating, set `parameter arch = 1` at the top of `core_tb.v`.
