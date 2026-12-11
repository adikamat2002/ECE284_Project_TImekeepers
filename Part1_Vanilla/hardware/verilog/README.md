# Part1_Vanilla/hardware/verilog

- `core.v`: simulation top (corelet + XMEM + PMEM).
- `corelet.v`: everything except the SRAMs; this is what goes on the FPGA.
- `mac*.v`: the 8x8 array.
- `l0.v`, `ofifo.v`, `fifo_*.v`: FIFOs.
- `sfp.v`: accumulation and ReLU.
- `sram_*.v`: SRAM models.
- `ififo.v`, `vusa_*.v`: only used by the alphas, off by default.
- `core_tb.v`: testbench.
