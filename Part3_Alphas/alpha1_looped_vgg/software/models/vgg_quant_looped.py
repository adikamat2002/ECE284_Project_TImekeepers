import torch
import torch.nn as nn
import torch.nn.functional as F
from models.quant_layer import QuantConv2d, act_quantization

# Looped 4-bit VGG16: in blocks 3-5 the C -> C convs share one weight tensor.
#   block 3: 128->256, shared 256->256 x2
#   block 4: 256->512, shared 512->512 x2
#   block 5: shared 512->512 x3
# Each pass has its own act_alpha and BatchNorm; only the conv weight is shared.

cfg_looped = {
    'VGG16_quant_looped': [64, 64, 'M', 128, 128, 'M',
                           256, ('L', 256, 2), 'M',
                           512, ('L', 512, 2), 'M',
                           ('L', 512, 3), 'M'],
}


class LoopedQuantConv2d(QuantConv2d):
    """One 4-bit C -> C 3x3 conv applied n_pass times: pass p = ReLU(BN_p(conv(q_p(x))))."""

    def __init__(self, channels, n_pass, kernel_size=3, padding=1):
        super(LoopedQuantConv2d, self).__init__(channels, channels, kernel_size, padding=padding)
        self.layer_type = 'LoopedQuantConv2d'
        self.n_pass = n_pass
        del self.act_alpha                      # one clip per pass instead
        self.act_alphas = nn.ParameterList([nn.Parameter(torch.tensor(8.0)) for _ in range(n_pass)])
        self.bns = nn.ModuleList([nn.BatchNorm2d(channels) for _ in range(n_pass)])
        self.loops = n_pass                     # passes run by forward()
        self.record = False                     # keep each pass's input in pass_inputs
        self.pass_inputs = []

    def stage(self, p):
        """Per-pass parameters used by pass p (passes beyond n_pass reuse the last set)."""
        q = min(p, self.n_pass - 1)
        return self.act_alphas[q], self.bns[q]

    def forward(self, x):
        weight_q = self.weight_quant(self.weight)
        self.weight_q = torch.nn.Parameter(weight_q)
        if self.record:
            self.pass_inputs = []
        for p in range(self.loops):
            alpha, bn = self.stage(p)
            if self.record:
                self.pass_inputs.append(x.detach())
            xq = self.act_alq(x, alpha)
            x = F.relu(bn(F.conv2d(xq, weight_q, self.bias, self.stride, self.padding)))
        return x

    def show_params(self):
        wgt_alpha = round(self.weight_quant.wgt_alpha.data.item(), 3)
        acts = ', '.join('{:.3f}'.format(a.data.item()) for a in self.act_alphas)
        print('looped x{}: clipping threshold weight alpha: {:3f}, activation alphas: {}'.format(
            self.n_pass, wgt_alpha, acts))


class VGG_quant_looped(nn.Module):
    def __init__(self, vgg_name='VGG16_quant_looped'):
        super(VGG_quant_looped, self).__init__()
        self.features = self._make_layers(cfg_looped[vgg_name])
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
            elif isinstance(x, tuple):          # ('L', channels, passes)
                _, ch, n = x
                assert ch == in_channels, 'a looped conv must keep the channel count'
                layers += [LoopedQuantConv2d(ch, n)]
            else:
                layers += [QuantConv2d(in_channels, x, kernel_size=3, padding=1),
                           nn.BatchNorm2d(x),
                           nn.ReLU(inplace=True)]
                in_channels = x
        layers += [nn.AvgPool2d(kernel_size=1, stride=1)]
        return nn.Sequential(*layers)

    def looped_layers(self):
        return [m for m in self.features if isinstance(m, LoopedQuantConv2d)]

    def show_params(self):
        for m in self.modules():
            if isinstance(m, QuantConv2d):
                m.show_params()


def VGG16_quant_looped(**kwargs):
    return VGG_quant_looped(vgg_name='VGG16_quant_looped', **kwargs)


def conv_param_count(model):
    """Weights of all 3x3 convs (shared weights counted once)."""
    return sum(m.weight.numel() for m in model.modules() if isinstance(m, nn.Conv2d))
