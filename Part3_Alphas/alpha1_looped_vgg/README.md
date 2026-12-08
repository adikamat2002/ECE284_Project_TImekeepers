# alpha1: Looped VGG16

- **Idea**: In blocks 3, 4 and 5 of VGG16, the convs that keep their shape share one weight tensor and run 2, 2 and 3 times. Each pass keeps its own BatchNorm and activation clip.
- **Type**: software.
- **Files**: `software/VGGNet16_Looped_Mac_GPU_executed.ipynb` (looped model, also exports the block-5 stimulus used by alpha2_tiling and alpha3_requant), `software/VGGNet16_Default_Mac_GPU_executed.ipynb` (baseline), `software/VGGNet16_Single_Mac_GPU_executed.ipynb` (control: one conv per block in blocks 3-5), `software/models/` (`vgg_quant_looped.py`, `vgg_quant_single.py`).
- **How to run**: open the notebooks in `software/`.
- **Result**: 89.43% looped vs 89.51% default, with 52% fewer conv weights (7.04M vs 14.71M). The control gets 90.13% with 72% fewer weights, so the loops do not buy accuracy on CIFAR-10; sharing is free when depth is kept.
