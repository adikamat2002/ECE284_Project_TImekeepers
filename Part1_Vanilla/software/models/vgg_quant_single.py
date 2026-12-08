import torch.nn as nn
from models.vgg_quant import VGG_quant

# Control for the looped model: blocks 3, 4 and 5 keep only one conv each
# (128->256, 256->512, 512->512). Blocks 1-2 and the head are as in VGG16_quant.

cfg_single = {
    'VGG16_quant_single': [64, 64, 'M', 128, 128, 'M', 256, 'M', 512, 'M', 512, 'M'],
}


class VGG_quant_single(VGG_quant):
    def __init__(self, vgg_name='VGG16_quant_single'):
        nn.Module.__init__(self)   # skip VGG_quant.__init__, it only knows its own cfg
        self.features = self._make_layers(cfg_single[vgg_name])
        self.classifier = nn.Linear(512, 10)


def VGG16_quant_single(**kwargs):
    return VGG_quant_single(vgg_name='VGG16_quant_single', **kwargs)
