# Part1_Vanilla/hardware

Project Part 1, Steps 2 to 4.

## What goes here

- `verilog/`: all design files and your completed `core_tb.v`.
- `sim/`: `filelist`, the stimulus files and the expected-output files.

## Expected hierarchy

- `core.v` is the top level. It contains `corelet.v` and the SRAMs: the activation and weight SRAM, and the psum SRAM (one or more banks).
- `corelet.v` contains everything else: L0, the 8x8 MAC array, OFIFO and the special function processor (SFP) for accumulation and ReLU. There is no IFIFO, because weights enter from the west through L0.

Only `corelet.v` is mapped to the FPGA (see `Part4_docs`), so keep the SRAMs outside it.

## Testbench stages

Start `core_tb.v` from the template at `project/core_tb.v` in the course repository. The testbench drives the ports of `core.v` and acts as the controller. It must run these stages:

1. Load weights and activations into the L1 scratchpad (the testbench emulates DRAM).
2. Load kernel data into the PE registers through L0.
3. Load activation data into L0.
4. Execute on the PEs.
5. Move psums to the L1 scratchpad through OFIFO.
6. Accumulate in the SFP and store back to the psum SRAM.
7. Apply ReLU in the SFP and store back to the psum SRAM.

## How TAs check it

For evaluation, TAs will replace the text files in `sim/` with their own files, then run:

```
cd Part1_Vanilla/hardware/sim
iveri filelist
irun
```

The design must compile with no errors and print a "Data matched" message for the psums and for the final output feature after accumulation in the SFP.
