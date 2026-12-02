# Architecture: VGG16 layer on an 8×8 systolic array, with alphas

The RTL runs one convolution layer of a squeezed 4-bit VGG16 on an 8×8 weight-stationary (WS) systolic array: `features[27]`, 8 → 8 channels, 3×3 kernel, 4×4 map, padding 1. The testbench writes the activations and weights into an SRAM (XMEM). For each of the 9 kernel positions it loads an 8×8 weight block into the array, streams the 36 padded input pixels through it, and stores the 36 partial sums (psums) in a second SRAM (PMEM). The SFP then adds the 9 psums of each of the 16 output pixels, applies ReLU, and writes the outputs back to PMEM.

On top of the base, branch `base_complete_with_alpha` carries four alphas, each behind its own parameter (default 0 = the base design). Each is verified on its own with the others at 0; combinations are not required to work.

**Layout.** Every hardware version is a self-contained folder under `project/hardware/`, with its own copy of the RTL (`verilog/`, listed in `filelist`), its testbench(es), its stimulus and a `run.sh` (`./run.sh`, `./run.sh <test>`, `./run.sh build`, `--wave`). In each alpha folder the parameter defaults of `core.v`, `corelet.v` and the testbench already select that alpha, so the folder builds (iverilog, or Quartus with `corelet` as top) without parameter overrides. The RTL is the same in every folder apart from those defaults.

| Folder | Version | Parameters set by default |
|---|---|---|
| `hardware/baseline/` | base WS design, Part 1 layer | none |
| `hardware/alphas/tiling/` | H1 tiling | `tiling_alpha = 1` |
| `hardware/alphas/requant/` | H2 requant (+ tiling), and the DV testbench | `tiling_alpha = 1`, `requant_alpha = 1` |
| `hardware/alphas/output_stationary/` | output stationary | `os_alpha = 1` |
| `hardware/alphas/zero_gating/` | zero-weight gating | `arch = 1` |
| `hardware/alphas/vusa/` | VUSA | `arch = 2` |
| `hardware/part2/` | Part 2 (own core / corelet / SFP + the shared array files) | – |

| Parameter | Alpha | Section |
|---|---|---|
| (software) | S1: looped VGG16 (shared convs in blocks 3–5) | §8 |
| `tiling_alpha`, `acc_bw` | H1: layers wider than 8×8 channels, 20-bit accumulator | §9 |
| `requant_alpha` | H2: on-chip BN-folded requantisation, multi-layer | §9 |
| `os_alpha` | output-stationary dataflow, selected at run time | §10 |
| `arch` (+ `macs`) | sparsity: 1 = zero-weight gating, 2 = VUSA | §11 |

Part 2 of the project (differential processing of four video frames, §12) reuses the same array, FIFOs and SRAMs, with its own SFP, corelet and core (`*_part2.v`).

Contents: §1 the math · §2 block diagram · §3 the WS flow, step by step · §4 reference (formats, instruction word, memory maps, files) · §5 testbenches and build · §6 verification · §7 FPGA · §8–§11 the alphas · §12 Part 2 · §13 sparsity change log · §14 open items · §15 glossary.

Default parameters: `bw` = 4 (activation/weight width), `psum_bw` = 16, `row` = 8 (input channels), `col` = 8 (output channels).

---

## 1. From convolution to matrix-vector products

For every output channel `oc` and output pixel `(oy, ox)`:

```
out[oc, oy, ox] = ReLU( Σ_ic Σ_ky Σ_kx  w[oc, ic, ky, kx] · x_pad[ic, oy+ky, ox+kx] )
```

`x_pad` is the 4×4 input with a ring of zeros, so 6×6. Every 2-D position is flattened into one index:

| Index | Range | Meaning | Formula |
|---|---|---|---|
| `ic` / `oc` | 0..7 | input / output channel | one per array row / column |
| `nij` | 0..35 | pixel of the padded 6×6 input | `y*6 + x` |
| `kij` | 0..8 | kernel position | `ky*3 + kx` |
| `o_nij` | 0..15 | pixel of the 4×4 output | `oy*4 + ox` |

Fix one `kij`: `W_kij[oc, ic]` is a plain 8×8 matrix and each input pixel `x[:, nij]` an 8-vector, so `psum_kij[:, nij] = W_kij · x[:, nij]` is one pass of the array. Doing this for all 36 `nij` and 9 `kij` gives 324 psum vectors. An output pixel adds the 9 psums under its kernel window:

```
out[:, o_nij] = ReLU( Σ_kij psum_kij[:, nij] ),   nij = (oy+ky)*6 + (ox+kx),   PMEM address = kij*36 + nij
```

Example: `o_nij = 5` = (1, 1). For the centre tap `kij = 4` it reads `nij = 14` at PMEM 158; for `kij = 0`, `nij = 7` at 7; for `kij = 8`, `nij = 21` at 309.

Only 144 of the 324 psums are used; the rest belong to windows that fall off the map. Streaming the same 36 pixels for every `kij` keeps the control simple but wastes about 56 % of the MACs (OS, §10, does not).

---

## 2. System overview

```
                         core.v
 ┌──────────────────────────────────────────────────────────────────────────┐
 │  D_xmem[31:0] ──► XMEM  sram_32b_w2048  (activations + weights)          │
 │                     │ Q[31:0]                                            │
 │   ┌─────────────────┼──────────────── corelet.v ───────────────────────┐ │
 │   │                 ▼                                                  │ │
 │   │   L0 (8 row FIFOs, 4b × 64)  ── skewed rows ──►  in_w[31:0]        │ │
 │   │                       inst_w[1:0] = {execute, load} │              │ │
 │   │                                                     ▼              │ │
 │   │   IFIFO (OS only) ─── in_n ──────►  ┌──── mac_array ─────────────┐ │ │
 │   │                                     │  8 × mac_row (8 × mac_tile)│ │ │
 │   │   activations flow west → east      │  weights stay in the PEs   │ │ │
 │   │   psums flow north → south          └────────────┬───────────────┘ │ │
 │   │                                    out_s[127:0], valid[7:0]        │ │
 │   │                                                  ▼                 │ │
 │   │                         OFIFO (8 column FIFOs, 16b × 16)           │ │
 │   │   SFP (8 accumulators + ReLU) ◄── pmem_q         │ ofifo_out       │ │
 │   │        │ sfp_out[127:0]                          │                 │ │
 │   │        └────────────► mux (pmem_wsel) ◄──────────┘                 │ │
 │   └────────────────────────────┼───────────────────────────────────────┘ │
 │                                ▼ pmem_d[127:0]                           │
 │                PMEM  sram_128b_w2048  (psums + outputs) ──► Q back to SFP│
 └──────────────────────────────────────────────────────────────────────────┘
```

| Block | Role |
|---|---|
| XMEM (32b × 2048) | 36 activation words and the 8 weight words of the current `kij`; the testbench plays DRAM |
| L0 (8 row FIFOs) | feeds the west edge, row i one cycle after row i−1: the diagonal skew a systolic array needs (§3.3) |
| MAC array (8×8 PEs) | 64 multiply-accumulates per cycle; PE(r, c) holds `w[oc=c, ic=r]` |
| OFIFO (8 column FIFOs) | collects the column-skewed psums and lines them back up into one 128b word |
| PMEM (128b × 2048) | the 324 psums, then the 16 outputs |
| SFP (8 accumulators) | adds the 9 psums of a pixel, applies ReLU |
| PMEM write mux | `pmem_wsel`: 0 = OFIFO (raw psums), 1 = SFP (outputs) |
| IFIFO (8 column FIFOs, OS only) | feeds weights into the north edge (§10); absent when `os_alpha = 0` |

`core.v` (corelet + SRAMs) is the simulation top; `corelet.v` is the FPGA top.

---

## 3. The weight-stationary flow

### 3.1 Control flow

The core has no state machine; the testbench drives the instruction word every cycle: a `kij` loop that makes psums, then an `o_nij` loop that turns them into outputs.

```mermaid
flowchart TD
    start(["Start"]) --> rst0["Reset"] --> s1a["1a: 36 activation words → XMEM[0..35]"] --> krst
    subgraph KLOOP ["for kij = 0..8"]
        krst["Reset (re-arms the PE weight capture, empties L0 and OFIFO)"] --> s1b["1b: 8 weight words → XMEM[1024..1031]"]
        s1b --> s2a["2a: weights XMEM → L0"] --> s2b["2b: load = 1 for 16 cycles, each PE captures its weight"]
        s2b --> s3["3: 36 activations XMEM → L0"] --> s4["4 + 5: execute 36 cycles, popping the OFIFO into PMEM[kij*36 + nij]"]
    end
    s4 --> chk5["Check PMEM[0..323] against psum.txt"] --> orst
    subgraph OLOOP ["for o_nij = 0..15"]
        orst["Reset (clears the SFP)"] --> s6["6: acc the 9 psums of the pixel"] --> s7["7: relu, store sfp_out → PMEM[512 + o_nij], compare with out.txt"]
    end
    s7 --> rb["Read PMEM[512..527] back, compare with out.txt"] --> fin(["Summary"])
```

| # | Stage | Cycles | Signals |
|---|---|---|---|
| 1a | activations → XMEM[0..35] (once) | 36 | `CEN/WEN_xmem = 0`, `D_xmem` |
| 1b | weights → XMEM[1024..1031] (per kij) | 8 | `CEN/WEN_xmem = 0` |
| 2a | weights XMEM → L0 | 9 | XMEM read, `l0_wr` one cycle later |
| 2b | L0 → PE weight registers | 16 + 11 idle | `l0_rd = load = 1` |
| 3 | activations XMEM → L0 | 37 | XMEM read, `l0_wr` one cycle later |
| 4 + 5 | execute, OFIFO → PMEM overlapped | 54 | `l0_rd = execute = 1`; from the first `ofifo_valid`: `ofifo_rd`, PMEM write, `pmem_wsel = 0` |
| 6 | accumulate 9 psums (per `o_nij`) | 10 | PMEM read, `acc` one cycle later |
| 7 | ReLU, store to PMEM[512 + o_nij] | 2 | `relu`, then PMEM write with `pmem_wsel = 1` |

Every control is registered once in the testbench (`*_q`) and the SRAM's Q comes one cycle after the address, so `l0_wr` and `acc` trail their reads by one cycle. The core is reset before each `kij` because only reset re-arms a PE's weight capture (`load_ready_q`); the reset also empties L0 and the OFIFO, which is safe because stage 5 has already moved the psums to PMEM.

### 3.2 Loading the weights (stage 2b)

XMEM word `1024 + t` holds the weights of output channel `t`; its slice `i` goes to row i's L0 FIFO, so row i holds `w[0..7, i]` in column order. Every PE of a row sees that stream pass by, and PE j has to keep the j-th value:

* the stream moves **one PE per cycle** (`a_q` updates while `load` is high);
* `load` moves **one PE every two cycles**: a PE forwards `load` only after it has captured its own weight (the bubble).

So PE j captures `w_j` at edge `2j`, and a row of 8 needs 15 cycles of `load` (16 are given, then 11 idle). Rows load independently, so the row skew does not matter here.

### 3.3 Execution and the systolic skew (stage 4)

Column c's psum for pixel `nij` is built top to bottom, so it must leave row r−1 in the cycle `x[r, nij]` reaches row r. Two delays line this up:

* **Row skew:** `mac_array` delays the instruction one register per row, and L0 (read mode "version 2") starts row i one cycle after row i−1.
* **Column skew:** the activation and instruction move east one PE per cycle.

PE(r, c) therefore works on pixel `t − r − c` at cycle `t`, a diagonal wavefront. If `execute` starts at cycle T, element k leaves the bottom of column c at T + 8 + k + c; the columns finish one cycle apart, which is why the OFIFO has a write enable per column.

### 3.4 OFIFO → PMEM (stage 5)

Each column writes its own OFIFO queue on `valid[c]`; popping all 8 together lines the columns of one pixel back up into a 128b word, and `o_valid` is high once every queue has an entry. The testbench pops one row per cycle from the first `o_valid` (18 cycles after the first execute) while execution pushes one per cycle. Measured maximum fill is 9 rows, so 16 entries are enough.

### 3.5 Accumulation and ReLU (stages 6, 7)

Per output pixel: reset clears the SFP; the testbench reads the 9 PMEM addresses `kij*36 + nij(o, kij)` and `acc` adds each word into the 8 accumulators (one per 16-bit slice); `relu` clears the negative ones; `pmem_wsel = 1` writes `sfp_out` to `PMEM[512 + o_nij]`. Finally the 16 outputs are read back through the SRAM port and compared again.

---

## 4. Reference

### 4.1 Number formats

| Quantity | Width | Encoding | Range |
|---|---|---|---|
| activation `x_int` | 4b | unsigned (zero-extended to 5b inside `mac.v`) | 0..15 |
| weight `w_int` | 4b | two's complement | −7..7 (QAT keeps it symmetric) |
| PE product | 9b | signed | ±105 |
| psum, one `kij` | 16b | signed | ±840 |
| output, 9 `kij` | 16b | signed | ±7,560 < 2¹⁵ (also the OS bound: 72 × 105) |

Bit order: channel 0 is the LSB slice. 32b XMEM word: `[4i+3:4i]` = input channel i. 128b PMEM / OFIFO / SFP word: `[16c+15:16c]` = output channel c.

### 4.2 Instruction word `inst[37:0]`

The course template defines bits 33..0; 34–35 were added for stage 7 and 36–37 for OS.

| Bits | Signal | Use |
|---|---|---|
| 37 | `drain` | OS: shift the PE sums south into the OFIFO |
| 36 | `os_mode` | 0 = WS, 1 = OS (needs `os_alpha = 1`) |
| 35 | `pmem_wsel` | PMEM write data: 0 = OFIFO, 1 = SFP |
| 34 | `relu` | SFP ReLU |
| 33 | `acc` | SFP accumulate PMEM Q |
| 32, 31, 30:20 | `CEN_pmem`, `WEN_pmem`, `A_pmem` | PMEM (enables active low) |
| 19, 18, 17:7 | `CEN_xmem`, `WEN_xmem`, `A_xmem` | XMEM |
| 6 | `ofifo_rd` | pop all OFIFO columns |
| 5, 4 | `ififo_wr`, `ififo_rd` | IFIFO (OS only) |
| 3, 2 | `l0_rd`, `l0_wr` | L0 (read is row-skewed) |
| 1, 0 | `execute`, `load` | array instruction `inst_w` |

`core` also has `inst_x[1:0]` = `{rq_ld, xmem_wsel}` for the requant alpha (§9); every other testbench ties it to 0.

### 4.3 Memory maps

| Mode | XMEM (2048 × 32b) | PMEM (2048 × 128b, or 160b with `tiling_alpha`) |
|---|---|---|
| base WS | 0..35 activations (`nij`); 1024..1031 weights of the current `kij` | 0..323 psums (`kij*36 + nij`); 512..527 outputs |
| OS | 0..143 reordered activations (`tile*72 + kij*8 + ic`); 1024..1095 weights (`1024 + kij*8 + ic`) | 0..15 sums before ReLU; 512..527 outputs |
| tiling / requant | activation buffer b at `b * n_itile * odim²` (pixels only); zero word 1023 (every padding position reads it); weights 1024..1031; requant words 1032..1047 | psums of the current input tile `kij*len_nij + nij`; partial sums 512 + o; outputs 1024 + `otile*odim² + o` |

### 4.4 Files

**Array**

| File | What it is |
|---|---|
| `mac.v` | combinational `a × b + c` (b signed, 16b c); a is unsigned, or signed when `act_signed` = 1 (Part 2 only; tied to 0 everywhere else) |
| `mac_tile.v` | one PE: registers `a_q` (activation, moves east), `b_q` (weight), `c_q` (psum in WS, accumulator in OS), `inst_q`, `load_ready_q`. WS: `c_q ← in_n` every cycle, `out_s = a_q·b_q + c_q`, first `load` while ready captures `b_q`, `load` is forwarded only after the capture (§3.2). OS and zero-gating behaviour in §10 and §11 |
| `mac_row.v` | 8 tiles west → east; `valid[c]` = execute bit leaving tile c |
| `mac_array.v` | 8 rows north → south; `inst_w` delayed one register per row; `valid` = last row's bits (OS: `{8{drain}}`); `arch` picks `mac_row` or `vusa_row` |
| `vusa_spe.v`, `vusa_row.v` | VUSA row: 8 register-only PEs sharing `macs` MACs (§11) |

**FIFOs**

| File | What it is |
|---|---|
| `fifo_depth64.v`, `fifo_depth16.v` | synchronous FIFOs (64 / 16 entries, pointer with a wrap bit); `out` shows the head combinationally, `rd` advances |
| `fifo_mux_{2,8,16}_1.v` | the read-mux tree (from the course) |
| `l0.v` | 8 × `fifo_depth64` (bw 4), one per row; `wr` pushes one XMEM word into all rows; read "version 2": `rd_en <= {rd_en[6:0], rd}`, row i starts i+1 cycles after `rd` |
| `ofifo.v` | 8 × `fifo_depth16` (bw 16), one per column, written on `valid[c]`, popped together; `o_valid` = no column empty |
| `ififo.v` | OS: like `l0` with one `fifo_depth16` per column; holds one `kij` of weights (max fill 8) |

**SFP, SRAMs, tops**

| File | What it is |
|---|---|
| `sfp.v` | per column a signed accumulator (16b, or `acc_bw` with tiling); priority reset > acc > relu; ReLU clears on the sign bit. With `requant_alpha`: the requant unit and its parameter registers (§9) |
| `sram_32b_w2048.v`, `sram_128b_w2048.v`, `sram_param.v` | behavioural single-port SRAMs (Q one cycle after the read); `sram_param` has width and depth parameters: the 160b PMEM with tiling, and Part 2's PMEM and YMEM |
| `corelet.v` | L0, IFIFO, array, OFIFO, SFP, PMEM write mux; the FPGA top. `in_n` = IFIFO weights when `os_mode & ~drain`, else 0 |
| `core.v` | corelet + XMEM + PMEM; decodes `inst` and `inst_x` |
| `sfp_part2.v`, `corelet_part2.v`, `core_part2.v` | Part 2's own SFP, corelet and core (§12.2), built from `hardware/part2/filelist` with the shared files above |

`corelet` I/O: 464 pins in every configuration (427 base + `os_mode`, `drain`, `ififo_wr`, `ififo_rd` + `rq_ld` + `rq_out[31:0]`), 560 with `tiling_alpha = 1` (the PMEM and SFP buses widen to 160b). Unused alpha ports are ignored when their parameter is 0.

**Storage (base):** PE registers 64 × 27 = 1,728 FFs; L0 2,048 bits; OFIFO 2,048 bits; IFIFO 512 bits (OS); SFP 128 FFs; instruction skew 32 FFs; 64 multipliers in LEs (no embedded multipliers are used). XMEM 64 Kbit and PMEM 256 Kbit live in `core` only, not on the FPGA.

---

## 5. Testbenches, stimulus and build

All testbenches set the controls on the falling edge, register them once, and end with `mismatches : x / n` lines and "No error detected" (or PASS).

| Testbench | Runs | Checks |
|---|---|---|
| `core_tb.v` | the base WS flow of §3 (`arch` selectable) on `sim/` (baseline, zero_gating) | PMEM psums vs `psum.txt`; `sfp_out` vs `out.txt`; PMEM read-back; OFIFO: no pop without a full row, never full, empty after each `kij`. Prints cycles and SRAM accesses |
| `core_tb_os.v` | the OS flow (§10.4), `os_alpha = 1` | PMEM sums vs `out_raw.txt`; outputs vs `out.txt`; read-back; OFIFO and IFIFO checkers |
| `core_tb_alpha.v` | tiled / looped layers from a `tiled_stim.py` folder (`meta.txt` sets the shape at run time); `tiling_alpha`, `requant_alpha`, `arch` | every final sum, the requant word of every pixel, the requantised XMEM buffer after each pass, ReLU outputs, stored PMEM outputs; refuses shapes the enabled alphas or maps cannot hold |
| `core_tb_dv.v` | the chain of layers exported by the DV notebook | none itself: writes `array_outputs.txt`, the notebook compares with PyTorch |
| `corelet_sparse_tb.v` | `corelet` directly, data generated from `SEED` (`W_SPARSITY` % zero weights), VUSA split-pass controller | psums per pass vs a masked-weight model, outputs vs a conv with the full weights, `vusa_overflow` low, OFIFO empty per pass |
| `core_tb_part2.v` | Part 2 (§12) on `hardware/part2/sim`, `conv_mode` 0 = differential, 1 = conventional | all 1,024 output words, per-tile psums (when `part2.py gen --psum` wrote them), OFIFO, YMEM read-back |

**Stimulus.** `hardware/baseline/sim/` was written by the Part 1 notebook (`Project_Part1_VGG16_Squeeze.ipynb`, no longer in `project/software`; it is in the git history (`git show 6f8c73d:project/software/Project_Part1_VGG16_Squeeze.ipynb`)), and the same files are copied in `alphas/zero_gating/sim/`, `alphas/output_stationary/sim/` and (weights) `part2/sim/`; each file starts with 3 single-token comment lines.

| File | Lines × width | Content |
|---|---|---|
| `activation_tile0.txt` | 36 × 32b | line `nij`: ic7..ic0, 4b unsigned |
| `weight_itile0_otile0_kij{0..8}.txt` | 8 × 32b | line t = output channel t: ic7..ic0, 4b signed |
| `psum.txt` | 324 × 128b | expected PMEM[`kij*36 + nij`] |
| `out.txt` | 16 × 128b | expected ReLU output per `o_nij` |
| `os_activation.txt`, `os_weight.txt`, `out_raw.txt` | 144 / 72 / 16 lines | OS layout and pre-ReLU sums, derived by `python/gen_os_stim.py sim` in `hardware/alphas/output_stationary/` |

The real block-5 layer is exported by the looped notebook through `tiled_stim.py` (in `python/` of the tiling and requant folders; formats and golden model in its header): `alphas/tiling/block5/pass0_64x2` (pass 0, 64 input × 2 output tiles; also copied to `alphas/zero_gating/block5/`) and `alphas/requant/block5/sampled_3pass` (all 3 passes, output tiles 5 and 42).

**Running a test:** `hardware/<folder>/run.sh [<test>] [--wave] [--stim <dir>]`, or from `project/` `./run.sh <test> [--wave] [--stim <dir>]`, which forwards to the folder. It compiles with iverilog into the folder's `build/<test>`, runs vvp inside the stimulus folder, and with `--wave` writes `<tb>.vcd` there and opens it in GTKWave (`baseline/sim/core_tb.gtkw` is the layout for `core_tb`). `./run.sh build` compiles every folder; `./run.sh regress` runs all nine tests (§6). By hand, for example:

```
cd project/hardware/baseline
iverilog -Wall -Wno-timescale -s core_tb -o build/base $(cat filelist) verilog/core_tb.v
cd sim && vvp ../build/base +dump && gtkwave core_tb.vcd core_tb.gtkw
```

| Test | Testbench and parameters | Stimulus folder | Inputs (activations / weights) | Expected outputs | Written by |
|---|---|---|---|---|---|
| `base` | `core_tb` | `baseline/sim` | `activation_tile0.txt` / `weight_itile0_otile0_kij0..8.txt` | `psum.txt`, `out.txt` | Part 1 notebook |
| `gating` | `core_tb`, `arch=1` | `alphas/zero_gating/sim` | same | same | Part 1 notebook |
| `os` | `core_tb_os` | `alphas/output_stationary/sim` | `os_activation.txt` / `os_weight.txt` | `out_raw.txt`, `out.txt` | `gen_os_stim.py sim` |
| `tiling` | `core_tb_alpha`, `tiling_alpha=1` | `alphas/tiling/block5/pass0_64x2` | `act_pass0.txt` / `weight.txt` (+ `meta.txt`) | `sum_pass0.txt`, `out.txt` | Looped notebook, `tiled_stim.py` |
| `gating-b5` | `core_tb_alpha`, `tiling_alpha=1`, `arch=1` | `alphas/zero_gating/block5/pass0_64x2` | same | same | same |
| `requant` | `core_tb_alpha`, `tiling_alpha=1`, `requant_alpha=1` | `alphas/requant/block5/sampled_3pass` | `act_pass0.txt` / `weight.txt`, `rq_pass{0,1}.txt` (+ `meta.txt`) | `sum_pass{0..2}.txt`, `rqout_pass{0,1}.txt`, `act_pass{1,2}.txt`, `out.txt` | Looped notebook, `tiled_stim.py` |
| `vusa` | `corelet_sparse_tb`, `arch=2` | none (`alphas/vusa/build`) | generated from `SEED` | computed in the testbench | – |
| `part2-diff` / `part2-conv` | `core_tb_part2`, `conv_mode=0/1` | `part2/sim` | `act_t*_*.txt` (from `input/X0..X3.txt`) / Part 1 weight files (copied into `part2/sim`) | `y_diff.txt`, `y_ref.txt`, `psum_t*_*.txt` | `part2.py gen` (automatic if missing) |

`vusa` takes `W_SPARSITY`, `SEED`, `MACS`, `NO_SPLIT` as environment variables. Part 2 runs `part2.py analyze` after the simulation.

Every build runs `iverilog -Wall -Wno-timescale` and must stay warning-free. Without iverilog (Windows), Questa, inside a hardware folder: `vlib work; vlog <filelist files> verilog/<tb>.v; vsim -c <tb> -do "run -all; quit"` from the stimulus folder.

---

## 6. Verification

A notebook exports the layer's integer weights, activations and outputs; the testbench runs them through the RTL and compares bit-exactly. Rules:

1. **The golden is PyTorch's own layer output**, not recomputed from the dumped files, so a dump bug cannot hide in both. The integers are tied to the float network by the `psum_recovered` check (Part 1: max error 6.75e-6 < 1e-5).
2. **A PASS needs a non-empty comparison:** `x = 0` and `n > 0` in every `mismatches : x / n` line.
3. **Logic that real data never reaches gets forced stimulus** (VUSA split passes). The in-flight FIFO checkers stay on in every run.

**`./run.sh regress`** (9 tests, about 3.5 min):

| Design | Testbench | Data | What it shows |
|---|---|---|---|
| base | `core_tb` | Part 1 layer | WS core = PyTorch: 324 psums, 16 outputs |
| `tiling_alpha` | `core_tb_alpha` | real block-5 layer, 64 × 2 tiles | cross-tile accumulation on real data |
| `requant_alpha` | `core_tb_alpha` (tiling on: 512 channels) | real block-5 layer, 3 passes, output tiles 5 + 42 | requant, XMEM write-back and the next pass on the model's real activations |
| `os_alpha` | `core_tb_os` | Part 1 layer | OS core = PyTorch |
| `arch = 1` | `core_tb` | Part 1 layer | bit-exact (this layer has no zero weights, so nothing is gated) |
| `arch = 1` | `core_tb_alpha` (tiling on) | real block-5 layer: 18 % zero weights, 21,675 zero/non-zero changes | the gating itself on real data |
| `arch = 2` | `corelet_sparse_tb` | generated, 80 % sparse | split passes (10 instead of 9) give the right result |
| Part 2, differential | `core_tb_part2` | the provided frames X0..X3 | Y0 and Y1–Y3 exact (1,024 words), psums of all 16 tiles |
| Part 2, conventional | `core_tb_part2` | the provided frames X0..X3 | the 8-pass baseline, exact |

**Run by hand:** the DV notebook (`project/software/VGGNet16_DV_executed.ipynb`, needs the Part 1 checkpoint) runs `features[24] → [27] → [29]` (256 → 8 → 8 → 512: tiling on the first and last, requant and chaining between) on test images 0–3: 0 of 8,704 values mismatch per image, same class as PyTorch (max logit difference 2.4e-6), 159,499 cycles per image. It builds from `hardware/alphas/requant/` (`verilog/core_tb_dv.v`); its dump in `hardware/alphas/requant/dv/` is gitignored.

**Not covered:**
* **Accumulator widths.** Real data peaks at |psum| 1,337 (squeezed layer) and 4,200 (block 5). The 20-bit claim for 512 channels (±483,840 = 512·9·15·7) rests on arithmetic and a one-off worst-case run (2026-11-23, 0 errors).
* **Requant with tiling off**, and **VUSA on real data** (no pruned model has been trained).
* **Weight values on the Part 1 layer.** All 576 weights of `features[27]` are ±7 (the QAT clipped the whole layer), so the base, OS and `arch = 1` tests on it exercise two weight values. WS is covered for −7..7 by the block-5 tests; OS is not.
* **Gate level.** RTL simulation only.

---

## 7. FPGA

Quartus Prime, Cyclone IV GX EP4CGX150DF31I7AD, `corelet` as top (no SRAMs), `fpga/corelet.sdc` (`create_clock -period 10`), Fmax from the slow 1200 mV 100 °C model, vectorless power at a 20 % toggle rate. Quartus needs genvar loops wrapped in `generate … endgenerate` (error 10170 otherwise); all RTL does this. A design is selected with `set_parameter -name <param> <value>` in the `.qsf`. `fpga/run_sweep.tcl` builds and reports every (`tiling_alpha`, `requant_alpha`) pair; its PowerPlay toggle-rate assignment names are unconfirmed, and it does not yet cover `os_alpha` or `arch`.

Measured so far (on the source branches, before the merge, so without the other alphas' ports):

| Design | LEs | Registers | Fmax | Total power | Core dynamic |
|---|---|---|---|---|---|
| dense base (`taha_sparse_alpha`) | 9,532 (6 %) | 5,921 | 119.72 MHz | 461.50 mW | 141.46 mW |
| WS/OS (`taha_OS_alpha`) | 13,218 (9 %) | 6,760 | 110.72 MHz | 506.40 mW | 184.61 mW |
| VUSA, A = 4 (`taha_sparse_alpha`) | 12,817 (9 %) | 6,249 | 81.59 MHz | 805.39 mW | 484.06 mW |

I/O power is about 200 mW (≈ 40 %) in every build, static about 120 mW. Still to run on this branch: the merged `corelet` for base, `os_alpha`, `arch = 1/2`, `tiling_alpha`/`requant_alpha`, and the pin count (464 / 560) against the device (`run_sweep.tcl`'s `virtual` option makes the data buses virtual pins if it does not fit).

---

## 8. S1: looped VGG16 (software)

`VGG16_quant_looped` (`software/models/vgg_quant_looped.py`): in blocks 3, 4 and 5 the convs that keep their shape share one weight tensor, run 2, 2 and 3 times. Each pass keeps its own BatchNorm and activation clip (`LoopedQuantConv2d`): `x = ReLU(BN_p(conv(act_q(x, α_p), w_q)))`. Compute and depth are unchanged.

Training: the course recipe (`[HW_Code5]`): SGD lr 0.04, momentum 0.9, weight decay 1e-4, batch 128, ×0.1 at epochs 20 and 40, 60 epochs, seed 0, same for every model. Notebooks `software/VGGNet16_{Default,Looped,Single}_Mac_GPU_executed.ipynb` (CUDA, then MPS, then CPU; they hold the runs and plots).

| Model | Best (epoch) | Final | Mean last 5 | Conv weights | Convs run | MACs/image |
|---|---|---|---|---|---|---|
| `VGG16_quant` | 89.51 % (52) | 89.28 % | 89.31 % | 14,710,464 | 13 | 313.2M |
| `VGG16_quant_looped` | 89.43 % (50) | 89.03 % | 89.12 % | 7,042,752 (−52 %) | 13 (9 distinct) | 313.2M |
| `VGG16_quant_single` (control) | 90.13 % (46) | 89.88 % | 89.83 % | 4,093,632 (−72 %) | 7 | 143.3M (−54 %) |

* Sharing loses no measurable accuracy: the curves stay within 0.64 points after epoch 20 (one seed each).
* **Limitation (goes in the report):** the control, with one conv in each of blocks 3–5, is at least as accurate with fewer weights and less compute, so on CIFAR-10 the repeated convs buy no accuracy, shared or not. S1 shows that sharing is free when the depth is kept, and it gives H2 a multi-pass workload. The control also removes depth, so it does not isolate looping.
* Loop count at test time (block 5 run K times): K = 1/2/3/4 → 8.33 / 12.75 / **89.43** / 5.88 %. Each pass's BN and clip are tied to its position.
* Block 5 integers: `w_int` −7..7, `x_int` up to 15; integer psums match the float conv to float32 rounding; max |sum| per pass 4,195 / 1,981 / 2,957 (image 0).
* BN fold + requant (H2's arithmetic) vs float: 1 of 262,144 activations differs by 1 LSB at 24-bit m. Accuracy with block 5 run as integers: 89.36 % (4-bit m) to 89.43 % (16/24-bit m, = float); 8 bits already match, so the RTL's 24-bit m is generous.

---

## 9. H1 tiling and H2 requantisation (`tiling_alpha`, `requant_alpha`)

**H1, tiling.** A layer wider than 8 channels is cut into 8×8 tiles; the array, L0 and OFIFO are unchanged. One tile's psum fits 16 bits, but the sum over 512 input channels does not, so with `tiling_alpha = 1` the SFP accumulators and PMEM lanes are `acc_bw` = 20 bits (PMEM = `sram_param`, 160b) and the OFIFO psums are sign-extended on the way to PMEM. Cross-tile accumulation needs no new hardware: per input tile and output pixel the SFP reads the 9 psums plus the previous partial sum (one extra `acc`) and stores the new partial sum; ReLU (or requant) only after the last input tile.

**H2, requantisation.** The SFP turns each finished sum into the next pass's 4-bit input and writes it back to XMEM, so a looped block runs on chip without the host touching activations:

```
a = clip((acc · m + b + 2^(s−1)) >>> s, 0, 15)      (BN folded into m, b; the clip at 0 is the ReLU)
```

48-bit datapath per column; parameters per output tile = 16 XMEM words: word c = `{3'b0, s[4:0], m[23:0]}`, word 8+c = `b` (32b), shifted into the SFP by `rq_ld` (`inst_x[1]`). `xmem_wsel` (`inst_x[0]`) makes XMEM's write data the packed 8 × 4b requant word instead of `D_xmem`. Passes ping-pong between two XMEM activation buffers. Cost: 512 parameter FFs, a 48-bit multiply per column.

**Results** (cycles / XMEM host and on-chip writes / PMEM writes and reads, from `core_tb_alpha`):

| Run | Cycles | XMEM host / chip | PMEM w / r |
|---|---|---|---|
| 1×1 tile, 4×4 map | 1,681 | 89 / 0 | 340 / 144 |
| real block 5, pass 0, 64 × 2 tiles | 139,152 | 9,473 / 0 | 18,944 / 5,112 |
| real block 5, 3 passes, 2 of 64 output tiles | 417,554 | 28,481 / 16 | 56,816 / 15,336 |
| worst case, 64 × 2 tiles, 3×3 map (sums ±483,840) | 171,088 | 9,793 / 0 | 29,952 / 11,502 |
| full real block 5, 64 × 64 tiles, 3 passes (one-off, 39 min) | 13,336,724 | 887,041 / 512 | 1,818,112 / 490,752 |

The full run matched everywhere (768 sum vectors, 512 requant words, 256 outputs). 99.7 % of the host writes are weights (the shared weights do not fit XMEM and are re-sent every pass). On-chip requant removes 512 activation writes but adds 2,048 parameter writes, so **it does not save host traffic**; it saves the host arithmetic and the read-back of the sums. Execute cycles are 13 % of the total, and on a 2×2 map only 16 of the 144 execute cycles per tile reach a real output; weight load and settle is about 41 % of each `kij`.

---

## 10. Output stationary (`os_alpha`)

With `os_alpha = 1` the same array also runs output stationary, selected at run time by `inst[36]`. With `os_alpha = 0` the IFIFO is not built and the OS controls are tied to 0.

### 10.1 Mapping

| | WS | OS |
|---|---|---|
| PE(r, c) keeps | weight `w[c, r, kij]` | output `out[o = tile*8 + 7 − r][oc = c]` |
| west (L0) | row r = input channel r | row r = output pixel o_r |
| north | 0 | weights from the IFIFO, column c = output channel c |
| time axis | 36 `nij` per `kij` | 72 reduction steps (`kij`, `ic`) |
| `kij` summed in | SFP, from PMEM | the PE's `c_q` |
| array output | 324 psum vectors | 16 output vectors (2 tiles of 8) |

At step (`kij`, `ic`), row r gets `x_pad[ic][nij(o_r, kij)]` and column c gets `w[c][ic][kij]`. Rows run in reverse (`o = tile*8 + 7 − r`) because the drain pushes the bottom row out first, so the OFIFO delivers `o = tile*8 + 0..7` in order.

### 10.2 Data layout

L0 writes the same word into all rows, but in OS each row needs a different pixel, so the activations are reordered ahead of time (im2col style): one word per (`tile`, `kij`, `ic`) holding the 8 pixels of the tile, 144 words instead of 36. The weights are transposed to one word per (`kij`, `ic`) holding the 8 output channels, 72 words shared by both tiles. `gen_os_stim.py` derives both from the WS files.

### 10.3 PE behaviour

With `os_mode = 1`, `mac_tile`:
* **execute:** `a_q ← in_w` (east), `b_q ← in_n[3:0]` (south: `out_s = {12'b0, b_q}`);
* **accumulate:** `c_q ← a_q·b_q + c_q` only when the registered `inst_q[1]` is set, so idle cycles leave the sum alone;
* **drain:** `out_s = c_q`, `c_q ← in_n`: each column becomes a shift register, zeros enter at the top, and after 8 cycles the sums are in the OFIFO.

The existing skew fits unchanged: step s reaches PE(r, c) at `T + s + r + c` along the activation path (L0 row skew + east), the weight path (IFIFO column skew + south) and the instruction path. `drain` is broadcast, not skewed (a skewed drain would overwrite a sum before the row below took it); the controller waits `row + col + 4 = 20` cycles after the last execute, then drains for 8. In OS, `valid = {8{drain}}`.

### 10.4 Control flow (`core_tb_os.v`)

| # | Stage | Cycles |
|---|---|---|
| 1 | reordered activations → XMEM[0..143], weights → XMEM[1024..1095] (once) | 216 |
| | per tile (× 2): reset | 12 |
| 2 | per `kij` (× 9): 8 weight words → IFIFO, 8 activation words → L0, then 8 execute cycles | 18 + 9 |
| | wait for the wavefront | 20 |
| 3 | drain | 8 |
| 4 | OFIFO → PMEM[tile*8 + t] | 8 |
| 5 | per `o_nij`: read PMEM[o], `acc` once, `relu`, store to PMEM[512 + o] | 7 |

No reset between `kij` (it would clear the sums); one `kij` chunk is 8 steps, so L0 and the IFIFO never hold more than 8 entries.

### 10.5 WS vs OS

Counters in both testbenches, real stimulus:

| Metric | WS | OS | |
|---|---|---|---|
| total cycles | 1,673 | **942** | 1.78× fewer |
| compute phase (array + OFIFO → PMEM) | 1,377 | 594 | 2.3× fewer |
| post-processing (SFP) | 240 | 112 | 2.1× fewer |
| execute / kernel-load cycles | 324 / 144 | 144 / 0 | |
| MAC utilisation (9,216 useful MACs) | 44 % | **100 %** | |
| PMEM writes / reads | 340 / 160 | **32 / 32** | 10.6× / 5× fewer |
| XMEM reads | 396 | 288 | |
| XMEM writes (DRAM → L1) | 108 | 216 | 2× more |

* **Gains:** no psum round trip through PMEM, no kernel load or per-`kij` reset, and no wasted MACs.
* **Costs:** 2× XMEM writes and 4.9× XMEM footprint for the reordered activations (an on-chip address generator could remove this); the 512-bit IFIFO and 2:1 muxes on `out_s`, `b_q`, `c_q` in every PE; full utilisation only when the output count is a multiple of 8.
* One synthesized design runs both modes, so Fmax and power (§7) are per design, not per mode; at 110.72 MHz the layer takes about 15.1 µs in WS and 8.5 µs in OS. Per-mode energy would need VCD-based power. WS pays 9 resets of 12 cycles, OS 2.

---

## 11. Sparsity (`arch`)

An 80 % unstructured-pruned 4-bit VGG16 (89.54 % after fine-tuning, vs 90.08 % dense) has most stationary weights at 0, yet in the dense array a PE with w = 0 still toggles its multiplier. Two designs exploit this (reference: Helal et al., *VUSA*, MOCAST 2025, arXiv:2506.01166). Both are weight-stationary only and keep the `corelet` ports.

```
corelet #(.arch(N)) → mac_array #(.arch(N), .macs(4))
    arch 0: mac_row (zero_gate = 0) → 8 × mac_tile               dense
    arch 1: mac_row (zero_gate = 1) → 8 × mac_tile               zero-weight gating
    arch 2: vusa_row (macs = 4)     → 8 × vusa_spe + 4 × mac     VUSA
```

### 11.1 Zero-weight gating (`arch = 1`)

```
 in_w ──┬──────────────────────────────► a_q ──► out_e   (east, unchanged)
        └─[EN = (load|execute) & (w != 0)]─► a_mul_q ──► MAC.a
```

A second 4-bit register `a_mul_q` feeds the multiplier and loads only when the PE's weight is non-zero, so with w = 0 the multiplier inputs freeze; the result is unchanged (`0·a + c = c`), so it is bit-exact. The enable is the LE clock-enable pin, the FPGA-safe form of clock gating. Cost 256 FFs. Its benefit is activity-based, so a vectorless power estimate cannot show it (the gate-level VCD route was dropped); it is reported for its LE and Fmax cost and argued qualitatively.

### 11.2 VUSA (`arch = 2`)

```
 in_w → [SPE0] → [SPE1] → [SPE2] → [SPE3] → [SPE4] → [SPE5] → [SPE6] → [SPE7]   registers only
        MAC0 reaches SPE0..4 · MAC1 SPE1..5 · MAC2 SPE2..6 · MAC3 SPE3..7          4 MACs per row
```

* **SPE** (`vusa_spe.v`): the registers and load protocol of `mac_tile`, without the MAC. An SPE with no MAC attached (w = 0) passes `c` through, which is what a dense PE computes with w = 0, so a VUSA row is cycle-exact with a dense row.
* **Mapping** (`vusa_row.v`): the i-th non-zero, at column p_i, goes to MAC `k_i = max(i, p_i − 4)`. This always lands within reach (`k_i ≤ p_i ≤ k_i + 4`) and never shares a MAC, so **any row with at most 4 non-zeros maps**. It is computed from the stationary weights and registered after the load, outside the MAC path; nothing new in the instruction word. Example: weights `[0, 3, 0, 0, 0, 0, −2, 5]` → MAC0 → SPE1, MAC2 → SPE6, MAC3 → SPE7.
* **Rows with more than 4 non-zeros** raise `overflow` (OR-ed into `mac_array.vusa_overflow`, read by the testbench). The controller (the testbench here, a compiler in real use) splits that `kij` block over the widest column windows in which every row fits, one pass per window with the other weights zeroed; the SFP adds the extra passes like extra `kij`s.
* **Why A = 4:** with non-zero probability 0.2, a row fits A = 4 with P ≈ 0.99 and a block with P ≈ 0.92. Measured on the pruned model's real 8×8 blocks (greedy window packing, weighted by run time): A = 3 → 1.22× cycles, **A = 4 → 1.07×**, A = 5 → 1.02×. A = 4 halves the MACs for about 7 % more cycles. `features.3` and `features.40` fit worst (non-zeros cluster on a few input channels; permuting input channels would help). Quantisation turned pruned zeros into ±1 through the weight normalisation, so `QuantConv2d` now masks `weight_q` with `weight != 0`.

### 11.3 Results

Simulation (`corelet_sparse_tb`): 80 % sparse, seed 284: 9 / 9 / 10 passes for arch 0 / 1 / 2 (1,242 / 1,242 / 1,380 array cycles). Over seeds 1–6, VUSA needs 9–11 passes at 80 % (≈ 1.1×, matching the 1.07× estimate), 9 at 90 %, 14–18 at 60 %, and 18 (2×) on dense weights. The real squeezed layer has no zero weights, so VUSA only pays off with a pruned model; real pruned stimulus is still to do.

FPGA (§7): VUSA came out worse than dense on every metric:
1. **LEs +34.5 %.** 32 removed MACs (≈ 40 LEs each) save about 1.3k LEs, but each row adds four 24-bit 5:1 input muxes and eight 16-bit output muxes (≈ 540 LEs), about +4.3k. A 4-bit MAC is too small to share through 16-bit muxes in 4-input LUTs.
2. **Fmax −32 %** (81.59 MHz, below the 100 MHz target): the psum path became mux → adder → mux, with selects decoded from the mapping registers, which timing analysis treats as changing.
3. **Core dynamic power 3.4×**, mostly from the vectorless estimate: the 20 % default toggle rate also toggles the mapping registers and stationary weights, which are static during execution.

Options: assign 0 % toggle to the static registers (fair power numbers, no RTL change); register one-hot selects and add a `set_false_path` from the mapping registers (recover Fmax); share only the multiplier, keeping an adder per SPE; or report it as a negative result: VUSA pays off when a MAC is much larger than a mux (the paper's 16 nm ASIC), not for 4-bit MACs in LUTs. Zero-gating's Quartus numbers are still to be taken.

---

## 12. Part 2: differential processing of consecutive frames

Four consecutive 8-bit frames X0..X3 (8 channels × 16 × 16, unsigned) go through the same convolution W, the squeezed layer's 4-bit weights (Part 1's, copied into `hardware/part2/sim`). The **conventional** method processes every frame at 8 bits; the **differential** method processes X0 at 8 bits once, stores Y0, and then sends only the 4-bit change of each later frame:

```
Y0 = 16 · (W × X0_high) + (W × X0_low)            2 passes on the array
Yi = Y0 + W × ΔXi,   ΔXi = clip(Xi − X0, −8, 7)    1 pass each (i = 1, 2, 3)
```

The outputs are the raw convolution results (no ReLU): 4 frames × 256 pixels × 8 channels = 1,024 words. Part 2 is built from `hardware/part2/filelist`: the shared array, FIFOs, L0, OFIFO and SRAMs, plus its own `sfp_part2.v`, `corelet_part2.v` and `core_part2.v`. The alpha parameters stay at 0 there.

### 12.1 How the work is organised

* **Spatial tiles.** A padded 16×16 frame is 324 pixels, too many for L0 and PMEM, so the output is cut into 16 tiles of 4×4. Each reads a 6×6 window of the padded input: the Part 1 geometry (36 `nij`, 16 `o_nij`), with a 2-pixel overlap between neighbours.
* **Passes.** A pass streams one 36-pixel plane of one tile through the array for one `kij`. Conventional: 8 planes per tile (X0..X3, high and low nibble, unsigned). Differential: 5 (X0 high, X0 low, then ΔX1..ΔX3 signed).
* **W stays loaded.** For each tile and `kij`, W_kij is loaded into the PEs once and every pass of that tile runs with it, with no reload or reset in between (`b_q` stays until reset). Both methods load W 144 times (16 tiles × 9 `kij`); only the number of passes differs.
* **ΔX is computed on the host** (`hardware/part2/python/part2.py`, standing in for host/DRAM) and sent as 4-bit planes, copied into XMEM like any other activation.

Per (tile, `kij`): reset, W_kij → XMEM[1024..] → L0 → PEs, then for each pass p: set `act_signed` (1 only for ΔX), plane p XMEM → L0, execute and pop the psums into PMEM[`(p*9 + kij)*36 + nij`]. After the 9 `kij` the SFP builds each output pixel of the tile: Y0 = Σ(X0_high psums) << 4 + Σ(X0_low psums), stored to YMEM; Yi = YMEM[Y0] + Σ(ΔXi psums), stored to YMEM.

### 12.2 RTL

| File | Part 2 |
|---|---|
| `mac.v` (shared) | input `act_signed`: the 4-bit activation is zero-extended (X0 nibbles) or sign-extended (ΔX) to 5 bits before the signed multiply; products ±105 or ±56 fit the 9-bit product. Part 1 and the alphas tie it to 0 |
| `mac_tile.v`, `mac_row.v`, `mac_array.v` (shared) | `act_signed` broadcast to every PE (a static level, set before a pass); Part 2 ties `os_mode` and `drain` to 0 |
| `sfp_part2.v` | 20-bit accumulators (`y_bw`); `acc` with `sh4` adds the psum shifted left by 4 (high-nibble passes); `acc_ld` loads a stored Y0 from YMEM. Priority reset > acc_ld > acc > relu |
| `corelet_part2.v` | passes `act_signed`, `sh4`, `acc_ld`; YMEM read data into the SFP, SFP output to YMEM. PMEM now holds only psums, so the `pmem_wsel` mux is gone |
| `core_part2.v` | 52-bit `inst`; PMEM 4096 deep and YMEM, both `sram_param` |
| `core_tb_part2.v` | controller and checker for both methods; W comes straight from the Part 1 weight files in `hardware/part2/sim` |

New instruction bits: `[51]` `A_pmem[11]`, `[50:41]` `A_ymem`, `[40]` `WEN_ymem`, `[39]` `CEN_ymem`, `[38]` `acc_ld`, `[37]` `sh4`, `[36]` `act_signed`; bits 35..0 as in Part 1 (35 unused).

| SRAM | Size | Content |
|---|---|---|
| XMEM | 32b × 2048 | plane p of the current tile at `p*36 + nij` (≤ 288 words); W_kij at 1024..1031 |
| PMEM | 128b × 4096 | psums of the current tile at `(p*9 + kij)*36 + nij` (1,620 words differential, 2,592 conventional) |
| YMEM | 160b × 1024 | frame f, pixel g at `f*256 + g`; f = 0 is Y0, reused by all three delta frames |

**Accumulator width.** One pass's psum is at most ±840 (unsigned nibbles) or ±448 (signed ΔX), so 16-bit psums fit. An 8-bit output can reach 72 × 7 × 255 = 128,520, and a reconstructed one 72 × 7 × 262 = 132,048 < 2¹⁸: 19 bits signed, so the SFP and YMEM use 20. On the real frames the largest |Y| is 16,898.

### 12.3 Verification and results

`part2.py gen` builds the planes, W and the expected outputs from the provided frames (`hardware/part2/sim/input/X0..X3.txt`; `--psum` adds the per-tile PMEM goldens) and asserts that 16 · (W × X0_high) + (W × X0_low) = W × X0. Both methods are in `make regress`. Both give all 1,024 output words exactly, the psums of all 16 tiles match, and the OFIFO and YMEM read-back checks are clean. With `act_signed = 0` all 768 Y1–Y3 words come out wrong (Y0 still right), so the signed mode is needed.

| | Conventional | Differential | Change |
|---|---|---|---|
| passes (36-pixel streams) | 1,152 | **720** | **−37.5 %** |
| execute cycles | 41,472 | 25,920 | −37.5 % |
| total cycles | 159,438 | **112,062** | **−29.7 %** |
| weight loads | 144 | 144 | same |
| XMEM writes (host) | 5,760 | 4,032 | −30 % |
| PMEM writes / reads | 41,472 / 18,432 | 25,920 / 11,520 | −37.5 % |
| YMEM writes / reads (without read-back) | 1,024 / 0 | 1,024 / 768 | the 768 reads are the Y0 reuse |

Per tile and `kij`, a frame costs 2 passes conventionally and 1 differentially after the first, so 4 frames go from 8 to 5 passes. Total cycles drop less, because weight loads, resets and the per-pixel SFP work do not shrink.

**Accuracy** (`part2.py analyze`, hardware Yi vs the exact W × Xi from the full 8-bit Xi): every ΔX lies in −7..7, so 0 % saturate at 4 bits, and Y0..Y3 have max error 0, MSE 0, SQNR ∞. As a check that the analysis catches clipping, synthetic frames with larger changes (X0 plus ±6 / ±12 / ±24 noise) give 0 / 33 / 67 % saturation and SQNR ∞ / 33.6 / 20.6 dB (max error 0 / 378 / 1,694).

**Cost of ΔX on the host:** 2,048 subtract-and-clamps per delta frame (6,144 in all). A delta frame is sent as one 4-bit plane instead of two nibble planes (36 instead of 72 XMEM words per tile): 2,880 activation words instead of 4,608 for the batch. An RTL version would need X0 and Xi both in XMEM at 8 bits and 8 subtract-and-clamp units in front of L0. Y0 costs 40 Kbit of YMEM and 768 reads.

---

## 13. Sparsity change log

Every architecture, RTL and testbench change for the sparsity alpha (Taha's request).

| Date | File | Change |
|---|---|---|
| 2026-11-30 | `mac_array`, `mac_row`, `l0`, `ofifo`, `sfp`, `fifo_mux_2_1` | genvar loops wrapped in `generate … endgenerate` (Quartus error 10170); no behaviour change |
| 2026-11-30 | `mac_tile.v`, `mac_row.v` | `zero_gate` parameter and the `a_mul_q` operand register |
| 2026-11-30 | `vusa_spe.v`, `vusa_row.v` (new) | SPE without MAC; row with `macs` MACs, mapping rule, config registers, I/O muxes, `overflow` |
| 2026-11-30 | `mac_array.v`, `corelet.v`, `core.v` | `arch` and `macs` parameters, internal `vusa_overflow`; ports unchanged |
| 2026-11-30 | `core_tb.v`, `Makefile`, `filelist` | `arch` parameter (`make ARCH=1`); VUSA files in the filelist |
| 2026-11-30 | `corelet_sparse_tb.v` | renamed from `corelet_power_tb.v`; OFIFO popped during execution; VUSA split-pass controller; psum, output and overflow checks; `NO_SPLIT` negative test |
| 2026-11-30 | (merge into `base_complete_with_alpha`) | `corelet_sparse_tb` ties the other alphas' ports to 0 and runs in iverilog (`make sparse`); `core_tb_alpha` gets `arch` so zero-gating runs on real block-5 weights; `gen_random_stim.py` removed |

---

## 14. Open items

* **Quartus on the merged `corelet`:** base, `os_alpha = 1`, `arch = 1`, `arch = 2`, `tiling_alpha` / `requant_alpha`. Extend `fpga/run_sweep.tcl` to the OS and sparsity builds and confirm its two PowerPlay toggle-rate assignment names in Quartus 19.1.
* **Pins:** check 464 (560 with `tiling_alpha`) against the EP4CGX150DF31's user I/O; then confirm `acc_bw` = 20.
* **VUSA on real data:** an 8 × 8 tile of the 80 %-pruned `features[27]` for all 9 `kij`, with real activations.
* **Part 1 checkpoint** (106.6 MB, over GitHub's limit) is shared outside git with whoever runs the DV notebook.
* **Report:** at most 4 pages (5 if mostly figures); S1 must include the limitation of §8.
* Optional: more training seeds per S1 model; random-K training for a variable-depth block 5.

---

## 15. Glossary

| Term | Meaning |
|---|---|
| PE | processing element: one `mac_tile`, one multiply-add per cycle |
| psum | partial sum: here the sum over 8 input channels for one `kij` |
| WS / OS | weight stationary (weights stay in the PEs) / output stationary (each PE keeps one output) |
| skew | the one-cycle-per-row (and per-column) offset that lines activations up with psums |
| bubble | the cycle a PE waits before forwarding `load`, so each PE picks a different weight |
| drain | OS: shifting the finished sums down each column into the OFIFO |
| tile | 8 channels of a layer (tiling) / 8 output pixels (OS) |
| L0 / IFIFO / OFIFO | FIFO banks at the array's west / north / south edge |
| SFP | special function processor: accumulators, ReLU, requant |
| XMEM / PMEM | activation-and-weight SRAM / psum-and-output SRAM |
| SPE | VUSA's register-only PE |
| ΔX | Part 2: the 4-bit signed difference of a frame from X0 |
| QAT | quantisation-aware training, which produced the 4-bit integers |
