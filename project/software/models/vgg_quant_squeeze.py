import torch
import torch.nn as nn
from models.quant_layer import *


# VGG16_quant with one 8 -> 8 layer ('S8': conv + ReLU, no BN) for the 8x8 array.
#   features[24] conv 256->8, BN, ReLU
#   features[27] conv 8->8, ReLU   <- squeezed layer, 4x4 map
#   features[29] conv 8->512, BN, ReLU
cfg_squeeze = {
    'VGG16_quant_squeeze': [64, 64, 'M', 128, 128, 'M', 256, 256, 256, 'M',
                            8, 'S8', 512, 'M', 512, 512, 512, 'M'],
}

SQUEEZE_IDX = 27  # index of the squeezed QuantConv2d in model.features


class VGG_quant_squeeze(nn.Module):
    def __init__(self, vgg_name='VGG16_quant_squeeze'):
        super(VGG_quant_squeeze, self).__init__()
        self.features = self._make_layers(cfg_squeeze[vgg_name])
        self.classifier = nn.Linear(512, 10)

    def forward(self, x):
        out = self.features(x)
        out = out.view(out.size(0), -1)
        out = self.classifier(out)
        return out

    def _make_layers(self, cfg):
        layers = []
        in_channels = 3
        for x in cfg:
            if x == 'M':
                layers += [nn.MaxPool2d(kernel_size=2, stride=2)]
            elif x == 'S8':
                layers += [QuantConv2d(in_channels, 8, kernel_size=3, padding=1),
                           nn.ReLU(inplace=True)]
                in_channels = 8
            else:
                layers += [QuantConv2d(in_channels, x, kernel_size=3, padding=1),
                           nn.BatchNorm2d(x),
                           nn.ReLU(inplace=True)]
                in_channels = x
        layers += [nn.AvgPool2d(kernel_size=1, stride=1)]
        return nn.Sequential(*layers)

    def show_params(self):
        for m in self.modules():
            if isinstance(m, QuantConv2d):
                m.show_params()


def VGG16_quant_squeeze(**kwargs):
    return VGG_quant_squeeze(vgg_name='VGG16_quant_squeeze', **kwargs)
