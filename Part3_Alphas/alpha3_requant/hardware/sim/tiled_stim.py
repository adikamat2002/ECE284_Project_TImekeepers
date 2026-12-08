"""Stimulus + golden files for core_tb_alpha.v (tiling_alpha / requant_alpha). Stdlib only.

One 3x3, padding-1 conv layer C_in -> C_out on an odim x odim map, cut into 8x8 tiles, optionally
run n_pass times with on-chip requantisation in between (needs C_in == C_out).

Files (3 header lines each, except meta.txt):
  meta.txt         n_itile n_otile odim n_pass acc_bw [sampled]
  act_pass0.txt    line itile*odim^2 + o (no padding): ic7..ic0, 4b unsigned
  weight.txt       line ((otile*n_itile + itile)*9 + kij)*8 + t: channel otile*8+t, ic7..ic0, 4b signed
  sum_pass{p}.txt  line otile*odim^2 + o: conv sums, oc7..oc0, acc_bw bits (wrapped)
  out.txt          ReLU of the last pass's sums
  rq_pass{p}.txt   per otile 16 words: {3'b0, s, m[23:0]} per channel, then b (32b signed)
  act_pass{p}.txt  (p >= 1) expected requantised input of pass p
  rqout_pass{p}.txt (sampled) expected requant words of the kept tiles

Requant (bit-exact with sfp.v): a = clip((sum*m + b + 2^(s-1)) >> s, 0, 15), >> = floor.
"""
import os

ROW = COL = 8
K = 3
M_BITS = 24          # signed m field
S_MAX = 31


def tc(v, bits):
    """two's complement bit string"""
    return format(v & ((1 << bits) - 1), "0{}b".format(bits))


def wrap(v, bits):
    v &= (1 << bits) - 1
    return v - (1 << bits) if v >> (bits - 1) else v


def requant(acc, m, s, b):
    v = acc * m + b + ((1 << (s - 1)) if s > 0 else 0)
    return min(max(v >> s, 0), 15)


def conv_sums(x, w, odim, acc_bw):
    """x[ic][y][x] (0..15), w[oc][ic][ky][kx] -> sums[oc][o], wrapped to acc_bw bits."""
    n_ic, n_oc = len(x), len(w)
    sums = [[0] * (odim * odim) for _ in range(n_oc)]
    for o in range(odim * odim):
        oy, ox = divmod(o, odim)
        taps = []           # (ic, ky, kx, value) of non-zero inputs in the 3x3 window
        for ky in range(K):
            for kx in range(K):
                y, xx = oy + ky - 1, ox + kx - 1
                if 0 <= y < odim and 0 <= xx < odim:
                    for ic in range(n_ic):
                        v = x[ic][y][xx]
                        if v:
                            taps.append((ic, ky, kx, v))
        for oc in range(n_oc):
            woc = w[oc]
            sums[oc][o] = wrap(sum(woc[ic][ky][kx] * v for ic, ky, kx, v in taps), acc_bw)
    return sums


def _write(path, header, lines):
    with open(path, "w") as f:
        f.write("\n".join(header + lines) + "\n")


def _act_lines(x, odim):
    n_itile = len(x) // ROW
    lines = []
    for it in range(n_itile):
        for o in range(odim * odim):
            oy, ox = divmod(o, odim)
            lines.append("".join(tc(x[it * ROW + ic][oy][ox], 4) for ic in reversed(range(ROW))))
    return lines


def _sum_lines(sums, odim, acc_bw, relu=False):
    n_otile = len(sums) // COL
    lines = []
    for ot in range(n_otile):
        for o in range(odim * odim):
            lines.append("".join(tc(max(sums[ot * COL + c][o], 0) if relu else sums[ot * COL + c][o], acc_bw)
                                 for c in reversed(range(COL))))
    return lines


def write_stim(out_dir, x, w, odim, acc_bw=20, rq=None, note=""):
    """x: [C_in][odim][odim] ints 0..15; w: [C_out][C_in][3][3] ints -8..7.
    rq: None (one pass) or a list with one entry per requant step; entry p is a list of
    (m, s, b) per output channel. n_pass = len(rq) + 1. Returns per-pass sums and activations."""
    n_ic, n_oc = len(x), len(w)
    assert n_ic % ROW == 0 and n_oc % COL == 0, "channel counts must be multiples of 8"
    rq = rq or []
    n_pass = len(rq) + 1
    assert n_pass == 1 or n_ic == n_oc, "a looped layer needs C_in == C_out"
    n_itile, n_otile = n_ic // ROW, n_oc // COL
    os.makedirs(out_dir, exist_ok=True)

    with open(os.path.join(out_dir, "meta.txt"), "w") as f:
        f.write("{} {} {} {} {}\n".format(n_itile, n_otile, odim, n_pass, acc_bw))
    hdr = lambda name: ["#{}".format(name), "#n_itile={},n_otile={},odim={},n_pass={},acc_bw={}".format(
        n_itile, n_otile, odim, n_pass, acc_bw), "#" + (note.replace(" ", "_") or ".....")]

    _write(os.path.join(out_dir, "act_pass0.txt"), hdr("act_pass0:line=itile*odim^2+o,ic7..ic0,4b_unsigned"),
           _act_lines(x, odim))
    wl = []
    for ot in range(n_otile):
        for it in range(n_itile):
            for kij in range(K * K):
                ky, kx = divmod(kij, K)
                for t in range(COL):
                    wl.append("".join(tc(w[ot * COL + t][it * ROW + ic][ky][kx], 4) for ic in reversed(range(ROW))))
    _write(os.path.join(out_dir, "weight.txt"), hdr("weight:line=((otile*n_itile+itile)*9+kij)*8+t,ic7..ic0,4b_signed"), wl)

    acts, sums_all = [x], []
    cur = x
    for p in range(n_pass):
        sums = conv_sums(cur, w, odim, acc_bw)
        sums_all.append(sums)
        _write(os.path.join(out_dir, "sum_pass{}.txt".format(p)),
               hdr("sum_pass{}:line=otile*odim^2+o,oc7..oc0,{}b_signed".format(p, acc_bw)),
               _sum_lines(sums, odim, acc_bw))
        if p == n_pass - 1:
            _write(os.path.join(out_dir, "out.txt"), hdr("out:ReLU(sum_last_pass),oc7..oc0,{}b_signed".format(acc_bw)),
                   _sum_lines(sums, odim, acc_bw, relu=True))
            break
        prm = rq[p]
        assert len(prm) == n_oc
        rl = []
        for ot in range(n_otile):
            for c in range(COL):
                m, s, b = prm[ot * COL + c]
                assert -(1 << (M_BITS - 1)) <= m < (1 << (M_BITS - 1)) and 0 <= s <= S_MAX and -(1 << 31) <= b < (1 << 31)
                rl.append("000" + tc(s, 5) + tc(m, M_BITS))
            for c in range(COL):
                rl.append(tc(prm[ot * COL + c][2], 32))
        _write(os.path.join(out_dir, "rq_pass{}.txt".format(p)), hdr("rq_pass{}:per_otile:8x{{s,m}},8x{{b}}".format(p)), rl)
        nxt = [[[requant(sums[oc][oy * odim + ox], *prm[oc]) for ox in range(odim)] for oy in range(odim)]
               for oc in range(n_oc)]
        _write(os.path.join(out_dir, "act_pass{}.txt".format(p + 1)),
               hdr("act_pass{}:expected_requant_output,line=itile*odim^2+o".format(p + 1)), _act_lines(nxt, odim))
        acts.append(nxt)
        cur = nxt
    return sums_all, acts


def sample_stim(full_dir, out_dir, otiles):
    """Cut a sampled run out of a complete looped-layer export (written by write_stim): every pass,
    all input tiles, but only the listed output tiles. Pure line selection, nothing is recomputed."""
    def body(name):
        return open(os.path.join(full_dir, name)).read().split()[3:]     # 3 header tokens
    n_itile, n_otile, odim, n_pass, acc_bw = [int(v) for v in open(os.path.join(full_dir, "meta.txt")).read().split()][:5]
    assert n_pass > 1 and n_itile == n_otile and all(0 <= t < n_otile for t in otiles)
    px, wpt = odim * odim, n_itile * K * K * COL                        # lines per output tile

    def pick(name, per_tile):
        lines = body(name)
        assert len(lines) == n_otile * per_tile, (name, len(lines))
        return [l for t in otiles for l in lines[t * per_tile:(t + 1) * per_tile]]

    os.makedirs(out_dir, exist_ok=True)
    tag = "#output_tiles=" + ",".join(str(t) for t in otiles)
    save = lambda name, lines: _write(os.path.join(out_dir, name), ["#" + name, tag, "#sampled_from_the_full_export"], lines)
    save("weight.txt", pick("weight.txt", wpt))
    for p in range(n_pass):
        save("act_pass{}.txt".format(p), body("act_pass{}.txt".format(p)))
        save("sum_pass{}.txt".format(p), pick("sum_pass{}.txt".format(p), px))
        if p < n_pass - 1:
            save("rq_pass{}.txt".format(p), pick("rq_pass{}.txt".format(p), 2 * COL))
            save("rqout_pass{}.txt".format(p), pick("act_pass{}.txt".format(p + 1), px))
    save("out.txt", pick("out.txt", px))
    with open(os.path.join(out_dir, "meta.txt"), "w") as f:
        f.write("{} {} {} {} {} 1\n".format(n_itile, len(otiles), odim, n_pass, acc_bw))
