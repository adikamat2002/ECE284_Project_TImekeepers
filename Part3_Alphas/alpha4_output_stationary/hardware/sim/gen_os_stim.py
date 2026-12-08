"""OS stimulus for core_tb_os.v from the WS files in <stim_dir>.

Usage: python3 gen_os_stim.py <stim_dir>

  os_activation.txt  144 x 32b, line tile*72 + kij*8 + ic; lane r = x_pad[ic][nij(o, kij)],
                     o = tile*8 + 7 - r (reversed: the drain shifts the bottom row out first)
  os_weight.txt       72 x 32b, line kij*8 + ic; lane c = w[c][ic][kij]
  out_raw.txt         16 x 128b, line o: sums before ReLU
"""
import os, sys

ROW = COL = 8
H = W = 4
PAD, K = 1, 3
P = H + 2 * PAD          # 6
N_NIJ, N_KIJ = P * P, K * K
O = P - K + 1            # 4
N_ONIJ = O * O           # 16
N_TILE = N_ONIJ // ROW   # 2


def tc(v, bits):
    return format(v & ((1 << bits) - 1), f"0{bits}b")


def read_words(path):
    with open(path) as f:
        return f.read().split()[3:]          # skip the 3 header tokens


def lanes(word, n, bits, signed):
    out = []
    for i in range(n):                       # lane 0 = LSB
        v = int(word[len(word) - (i + 1) * bits: len(word) - i * bits], 2)
        if signed and v >= 1 << (bits - 1):
            v -= 1 << bits
        out.append(v)
    return out


def pack(vals, bits):
    return "".join(tc(v, bits) for v in reversed(vals))   # lane n-1 at the MSB


def write(path, header, lines):
    with open(path, "w") as f:
        f.write("\n".join(header + lines) + "\n")


def nij_of(o, kij):
    oy, ox = divmod(o, O)
    ky, kx = divmod(kij, K)
    return (oy + ky) * P + (ox + kx)


def main(d):
    act = read_words(os.path.join(d, "activation_tile0.txt"))
    x = [lanes(act[n], ROW, 4, False) for n in range(N_NIJ)]           # x[nij][ic]
    w = []                                                              # w[kij][oc][ic]
    for kij in range(N_KIJ):
        wl = read_words(os.path.join(d, f"weight_itile0_otile0_kij{kij}.txt"))
        w.append([lanes(wl[oc], ROW, 4, True) for oc in range(COL)])

    a_lines = []
    for tile in range(N_TILE):
        for kij in range(N_KIJ):
            for ic in range(ROW):
                a_lines.append(pack([x[nij_of(tile * ROW + ROW - 1 - r, kij)][ic]
                                     for r in range(ROW)], 4))
    write(os.path.join(d, "os_activation.txt"),
          ["#os_activation:line=tile*72+kij*8+ic", "#lane_r=x[ic][nij(o=tile*8+7-r,kij)]", "#....."],
          a_lines)

    write(os.path.join(d, "os_weight.txt"),
          ["#os_weight:line=kij*8+ic", "#bits:oc7[msb]...oc0[lsb],4b_signed", "#....."],
          [pack([w[kij][oc][ic] for oc in range(COL)], 4)
           for kij in range(N_KIJ) for ic in range(ROW)])

    raw = [[sum(w[kij][oc][ic] * x[nij_of(o, kij)][ic]
                for kij in range(N_KIJ) for ic in range(ROW)) for oc in range(COL)]
           for o in range(N_ONIJ)]
    write(os.path.join(d, "out_raw.txt"),
          ["#out_raw:line=o_nij(0..15),before_ReLU", "#bits:oc7[msb]...oc0[lsb],16b_signed", "#....."],
          [pack(raw[o], 16) for o in range(N_ONIJ)])
    print(f"OS stimulus written to {os.path.abspath(d)}")


if __name__ == "__main__":
    main(sys.argv[1])
