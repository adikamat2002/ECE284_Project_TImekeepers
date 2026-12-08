"""Part 2 (differential frames): stimulus/golden generator and accuracy analysis.

  python3 part2.py gen     <input_dir> <out_dir> [--w <weight_dir>] [--psum]
  python3 part2.py analyze <out_dir> <y_hw_file> [--mode diff|conv]

Inputs: X0..X3.txt, 2048 unsigned 8-bit values each, [8, 16, 16] row-major. W comes from the
Part 1 weight files (default ../sim, i.e. hardware/part2/sim). Output tile t = ty*4 + tx (4x4 outputs,
6x6 input window). dXi = clip(Xi - X0, -8, 7) is computed here.

Files (3 header lines each):
  act_t{t}_{plane}.txt         36 x 32b    line nij, ic7..ic0 (plane = x0h x0l d1 d2 d3 x1h ... x3l)
  y_diff.txt                 1024 x 160b   line f*256 + g: expected differential output (f = 0: Y0)
  y_ref.txt                  1024 x 160b   exact W x Xf (expected conventional output)
  psum_t{t}_{diff|conv}.txt  (--psum)      expected PMEM[(p*9 + kij)*36 + nij] of tile t
"""
import argparse, math, os

C = 8; H = W_ = 16; PAD = 1; K = 3; P = H + 2 * PAD   # 18
T = 4; WIN = T + K - 1                               # 4x4 output tile, 6x6 input window
NT = (H // T) * (W_ // T)                            # 16 tiles
NKIJ, NNIJ, NO = K * K, WIN * WIN, T * T             # 9, 36, 16
Y_BW = 20
PLANES = {"diff": ["x0h", "x0l", "d1", "d2", "d3"],
          "conv": ["x0h", "x0l", "x1h", "x1l", "x2h", "x2l", "x3h", "x3l"]}


def tc(v, bits):
    assert -(1 << (bits - 1)) <= v < (1 << bits), (v, bits)
    return format(v & ((1 << bits) - 1), f"0{bits}b")


def write(path, header, lines):
    with open(path, "w") as f:
        f.write("\n".join(header + lines) + "\n")


def read_frames(d):
    X = []
    for i in range(4):
        v = [int(t) for t in open(os.path.join(d, f"X{i}.txt")).read().split()]
        assert len(v) == C * H * W_ and all(0 <= a <= 255 for a in v), f"X{i}.txt: expected 2048 values 0..255"
        X.append([[[v[c * H * W_ + y * W_ + x] for x in range(W_)] for y in range(H)] for c in range(C)])
    return X


def read_weights(d):
    """w[oc][ic][kij] from the WS weight files (line oc: ic7..ic0, 4-bit two's complement)."""
    w = [[[0] * NKIJ for _ in range(C)] for _ in range(C)]
    for k in range(NKIJ):
        lines = open(os.path.join(d, f"weight_itile0_otile0_kij{k}.txt")).read().split()[3:]
        for oc in range(C):
            for ic in range(C):
                b = lines[oc][(C - 1 - ic) * 4:(C - ic) * 4]
                w[oc][ic][k] = int(b, 2) - (16 if b[0] == "1" else 0)
    return w


def pad(img):
    """[C][H][W] -> zero-padded [C][P][P]"""
    out = [[[0] * P for _ in range(P)] for _ in range(C)]
    for c in range(C):
        for y in range(H):
            for x in range(W_):
                out[c][y + PAD][x + PAD] = img[c][y][x]
    return out


def conv(w, xp):
    """raw conv, padding 1: Y[oc][y][x]"""
    return [[[sum(w[oc][ic][ky * K + kx] * xp[ic][y + ky][x + kx]
                  for ic in range(C) for ky in range(K) for kx in range(K))
              for x in range(W_)] for y in range(H)] for oc in range(C)]


def planes(X):
    """padded 4-bit planes: name -> (values [C][P][P], signed?)"""
    xp = [pad(X[i]) for i in range(4)]
    pl = {}
    for i in range(4):
        pl[f"x{i}h"] = ([[[v >> 4 for v in r] for r in ch] for ch in xp[i]], False)
        pl[f"x{i}l"] = ([[[v & 15 for v in r] for r in ch] for ch in xp[i]], False)
    for i in (1, 2, 3):
        pl[f"d{i}"] = ([[[max(-8, min(7, a - b)) for a, b in zip(ra, rb)] for ra, rb in zip(ca, cb)]
                        for ca, cb in zip(xp[i], xp[0])], True)
    return pl, xp


def y_word(Y, y, x):
    return "".join(tc(Y[oc][y][x], Y_BW) for oc in reversed(range(C)))


def gen(a):
    X = read_frames(a.input_dir)
    w = read_weights(a.w)
    os.makedirs(a.out_dir, exist_ok=True)
    pl, xp = planes(X)

    for t in range(NT):
        ty, tx = divmod(t, W_ // T)
        for name in sorted(set(PLANES["diff"] + PLANES["conv"])):
            v, sgn = pl[name]
            lines = []
            for n in range(NNIJ):
                yy, xx = divmod(n, WIN)
                lines.append("".join(tc(v[ic][T * ty + yy][T * tx + xx], 4) for ic in reversed(range(C))))
            write(os.path.join(a.out_dir, f"act_t{t}_{name}.txt"),
                  [f"#act_tile{t}_{name}:line=nij(0..35),6x6_window", f"#bits:ic7[msb]...ic0[lsb],4b_{'signed' if sgn else 'unsigned'}", "#....."],
                  lines)

    # golden outputs
    ref = [conv(w, xp[i]) for i in range(4)]                       # exact W x Xi
    cv = lambda name: conv(w, pl[name][0])
    y0 = [[[16 * h + l for h, l in zip(rh, rl)] for rh, rl in zip(ch, cl)] for ch, cl in zip(cv("x0h"), cv("x0l"))]
    assert y0 == ref[0], "nibble split does not reproduce W x X0"
    ydiff = [y0] + [[[[a + b for a, b in zip(ra, rb)] for ra, rb in zip(ca, cb)] for ca, cb in zip(y0, cv(f"d{i}"))]
                    for i in (1, 2, 3)]
    hdr = lambda s: [f"#{s}:line=f*256+g(g=y*16+x)", f"#bits:oc7[msb]...oc0[lsb],{Y_BW}b_signed", "#....."]
    lines = lambda Ys: [y_word(Ys[f], y, x) for f in range(4) for y in range(H) for x in range(W_)]
    write(os.path.join(a.out_dir, "y_diff.txt"), hdr("y_diff"), lines(ydiff))
    write(os.path.join(a.out_dir, "y_ref.txt"), hdr("y_ref"), lines(ref))

    if a.psum:   # expected PMEM contents per tile
        for mode, names in PLANES.items():
            for t in range(NT):
                ty, tx = divmod(t, W_ // T)
                out = []
                for p, name in enumerate(names):
                    v = pl[name][0]
                    for k in range(NKIJ):
                        ky, kx = divmod(k, K)
                        for n in range(NNIJ):
                            yy, xx = divmod(n, WIN)
                            out.append("".join(tc(sum(w[oc][ic][k] * v[ic][T * ty + yy][T * tx + xx] for ic in range(C)), 16)
                                               for oc in reversed(range(C))))
                write(os.path.join(a.out_dir, f"psum_t{t}_{mode}.txt"),
                      ["#psum:line=(p*9+kij)*36+nij", "#bits:oc7[msb]...oc0[lsb],16b_signed", "#....."], out)

    # host-side statistics
    print(f"stimulus -> {os.path.abspath(a.out_dir)}")
    for i in (1, 2, 3):
        d = [X[i][c][y][x] - X[0][c][y][x] for c in range(C) for y in range(H) for x in range(W_)]
        sat = sum(1 for v in d if v < -8 or v > 7)
        print(f"  dX{i}: range {min(d)}..{max(d)}, saturating at 4 bits: {sat}/{len(d)} ({100 * sat / len(d):.2f}%)")
    print(f"  max |Y| = {max(abs(v) for Y in ydiff + ref for ch in Y for r in ch for v in r)} "
          f"(fits {Y_BW}-bit signed: < {1 << (Y_BW - 1)})")


def parse_y(path):
    vals = []
    for line in open(path).read().split()[3:]:
        vals.append([int(line[(C - 1 - oc) * Y_BW:(C - oc) * Y_BW], 2) - ((1 << Y_BW) if line[(C - 1 - oc) * Y_BW] == "1" else 0)
                     for oc in range(C)])
    assert len(vals) == 4 * H * W_, f"{path}: expected 1024 output words"
    return vals


def analyze(a):
    ref = parse_y(os.path.join(a.out_dir, "y_ref.txt"))
    exp = parse_y(os.path.join(a.out_dir, "y_diff.txt" if a.mode == "diff" else "y_ref.txt"))
    hw = parse_y(a.y_hw)
    n = H * W_
    exact = sum(1 for i in range(4 * n) if hw[i] != exp[i])
    print(f"hardware vs expected ({a.mode}): {exact} of {4 * n} output words differ")
    print("frame  max|err|        MSE    SQNR (dB)   (hardware Yi vs exact W x Xi, all 8 channels x 256 pixels)")
    for f in range(4):
        e = [hw[f * n + g][c] - ref[f * n + g][c] for g in range(n) for c in range(C)]
        s = [ref[f * n + g][c] for g in range(n) for c in range(C)]
        mse = sum(v * v for v in e) / len(e)
        sig = sum(v * v for v in s) / len(s)
        sqnr = "inf" if mse == 0 else f"{10 * math.log10(sig / mse):.1f}"
        print(f"  Y{f}   {max(abs(v) for v in e):8d} {mse:10.3f} {sqnr:>12}")
    return 1 if exact else 0


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    sp = ap.add_subparsers(dest="cmd", required=True)
    g = sp.add_parser("gen"); g.add_argument("input_dir"); g.add_argument("out_dir")
    here = os.path.dirname(os.path.abspath(__file__))
    g.add_argument("--w", default=os.path.join(here, "..", "sim"))
    g.add_argument("--psum", action="store_true")
    z = sp.add_parser("analyze"); z.add_argument("out_dir"); z.add_argument("y_hw")
    z.add_argument("--mode", choices=["diff", "conv"], default="diff")
    a = ap.parse_args()
    raise SystemExit(gen(a) if a.cmd == "gen" else analyze(a))
