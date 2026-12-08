# alpha4_output_stationary/hardware

The hardware part of this alpha, if it has one. Set it up like `Part1_Vanilla/hardware`:

```
hardware/
├── verilog/      every design file + core_tb.v
└── sim/
    ├── filelist
    └── *.txt     files the testbench reads
```

It must work on its own, without files from other parts. TAs will run:

```
cd Part3_Alphas/alpha4_output_stationary/hardware/sim
iveri filelist
irun
```

Delete this folder if your alpha is software only.
