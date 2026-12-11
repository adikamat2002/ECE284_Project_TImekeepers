# Part1_Vanilla/software

- `Project_Part1_VGG16_Squeeze_Mac_GPU_executed.ipynb` (+ PDF): trains the squeezed 4-bit VGG16 and writes the hardware stimulus.
- `models/`: model code; `vgg_quant_squeeze.py` is the Part 1 model.

The notebook writes `activation_tile0.txt` and `weight_itile0_otile0_kij*.txt`; in `../hardware/sim/` they are named `activation.txt` and `weight_kij*.txt`.
