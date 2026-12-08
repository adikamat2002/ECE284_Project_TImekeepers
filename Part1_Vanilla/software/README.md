# Part1_Vanilla/software

Project Part 1, Step 1.

## What goes here

- `VGG16_Quantization_Aware_Training.ipynb`: your training and verification notebook.
- `VGG16_Quantization_Aware_Training.pdf`: the same notebook exported to PDF, with all cell outputs visible.
- Any other files the notebook needs, such as model or quantization files you modified (for example `models/vgg_quant.py` or `models/quant_layer.py`) and the script that writes the text files in `../hardware/sim/`.

## The PDF must show

- Test accuracy above **90%** with 4-bit weights and 4-bit activations.
- The output of `print(model)`, showing the squeezed convolution layer with **8 input and 8 output channels** and no batch normalization after it (conv → ReLU).
- The error between your `psum_recovered` (including ReLU) and the next layer's pre-hooked input, **below 1e-3**. It should be close to zero, under 1e-5.

Run every cell before exporting so these outputs appear in the PDF.
