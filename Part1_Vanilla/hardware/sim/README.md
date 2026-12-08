# Part1_Vanilla/hardware/sim

## What goes here

- `filelist`: every design file plus `../verilog/core_tb.v`, one per line, as paths relative to this folder. Name it exactly `filelist`, with no extension, and do not use absolute paths.
- `activation.txt`: input activations for the squeezed layer.
- `weight_kij0.txt` to `weight_kij8.txt`: weights for each of the 9 kernel positions.
- `psum.txt`: the expected output.
- Any other text file your testbench reads, such as the expected output after accumulation and ReLU.

Generate the text files in Python from your trained model in `../../software`, as in HW7.

The `filelist` and `.txt` files already in this folder are placeholders. Replace them with your own.

## File names

Keep the names above: for evaluation, TAs will replace your text files with their own files of the same names. The template `project/core_tb.v` opens `activation_tile0.txt`, `weight_itile0_otile0_kij*.txt` and `out.txt`, so change those `$fopen` calls to match.

## Example filelist

Your file names will differ:

```
../verilog/fifo_depth64.v
../verilog/fifo_depth8.v
../verilog/fifo_depth16.v
../verilog/fifo_mux_2_1.v
../verilog/fifo_mux_8_1.v
../verilog/fifo_mux_16_1.v
../verilog/l0.v
../verilog/ofifo.v
../verilog/sram_128b_w2048.v
../verilog/sram_32b_w2048.v
../verilog/mac.v
../verilog/mac_row.v
../verilog/mac_array.v
../verilog/mac_tile.v
../verilog/sfp.v
../verilog/corelet.v
../verilog/core.v
../verilog/core_tb.v
```

Check before submitting: `iveri filelist` followed by `irun`, run from this folder, must compile and print the "Data matched" messages.
