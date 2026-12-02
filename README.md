# ECE 284 Project: VGG16 on an 8×8 Systolic Array

A 4-bit VGG16 conv layer on an 8×8 systolic array, with our alphas and Part 2. Design details: [`project/ARCHITECTURE.md`](project/ARCHITECTURE.md).

## Directories

| Path | Content |
|---|---|
| `project/hardware/baseline/` | base weight-stationary design |
| `project/hardware/alphas/tiling/` | alpha: tiling |
| `project/hardware/alphas/requant/` | alpha: requant (+ tiling), and the DV testbench |
| `project/hardware/alphas/output_stationary/` | alpha: output stationary |
| `project/hardware/alphas/zero_gating/` | alpha: zero-weight gating |
| `project/hardware/alphas/vusa/` | alpha: VUSA |
| `project/hardware/part2/` | Part 2 (differential processing of 4 frames) |
| `project/run.sh` | runs a test by name (forwards to its hardware folder), `build`, `regress` |
| `project/regress.sh` | all tests with a PASS / FAIL table (`./run.sh regress`) |
| `project/software/` | the notebooks (below) and `models/` |
| `project/fpga/` | Quartus sweep script and constraints (each configuration builds from its own hardware folder) |
| `project/poster/` | poster |
| `variants/sunkara_alphas/` | a second design line, from the `part2_verif` branch (see [Variant design](#variant-design-variantssunkara_alphas)) |

### Hardware folders

Every hardware version is a self-contained folder and builds on its own. Each one has:

| Item | Content |
|---|---|
| `verilog/` | its own copy of the RTL and its testbench(es) |
| `filelist` | the RTL files (the testbench is added by `run.sh`) |
| `sim/`, `block5/` | its stimulus and expected outputs |
| `python/` | the generator scripts it needs |
| `run.sh` | build and run (see [Running](#running)) |

In an alpha folder the parameter defaults of `core.v`, `corelet.v` and the testbench already select that alpha, so no `-P` overrides are needed, including in Quartus with `corelet` as top. Apart from those defaults the RTL is the same in every folder, so a fix to shared RTL must be made in every folder's copy.

| Folder | Parameters set by default |
|---|---|
| `baseline/` | none |
| `alphas/tiling/` | `tiling_alpha = 1` |
| `alphas/requant/` | `tiling_alpha = 1`, `requant_alpha = 1` |
| `alphas/output_stationary/` | `os_alpha = 1` |
| `alphas/zero_gating/` | `arch = 1` |
| `alphas/vusa/` | `arch = 2` |
| `part2/` | – (own `core_part2` / `corelet_part2` / `sfp_part2` + the shared array files) |

### Software

`project/software/` holds only these executed notebooks:

| Group | Notebook | Content |
|---|---|---|
| Alpha weights | `VGGNet16_DV_executed.ipynb` | design verification of the alphas: `features[24] → [27] → [29]` through the tiling + requant RTL (`hardware/alphas/requant`), array vs PyTorch |
| Software | `VGGNet16_Default_Mac_GPU_executed.ipynb` | default 4-bit VGG16 (QAT) |
| Software | `VGGNet16_Looped_Mac_GPU_executed.ipynb` | looped VGG16 (shared convs in blocks 3–5); exports the block-5 stimulus |
| Software | `VGGNet16_Single_Mac_GPU_executed.ipynb` | control: one conv per block in blocks 3–5 |

The notebooks are kept exactly as they were run, so their code still uses the hardware paths from before the folder split (for example `../hardware/python`, `../hardware/block5`); rerunning them needs those paths pointed at the folders above.

## Tests

| Test | What it checks | Folder (in `project/hardware/`) | Stimulus folder | Inputs | Expected outputs |
|---|---|---|---|---|---|
| `base` | weight stationary, Part 1 layer | `baseline` | `sim` | `activation_tile0.txt`, `weight_itile0_otile0_kij0..8.txt` | `psum.txt`, `out.txt` |
| `gating` | zero-weight gating, Part 1 layer | `alphas/zero_gating` | `sim` | same as `base` | same as `base` |
| `gating-b5` | zero-weight gating, block-5 layer | `alphas/zero_gating` | `block5/pass0_64x2` | same as `tiling` | same as `tiling` |
| `os` | output stationary, Part 1 layer | `alphas/output_stationary` | `sim` | `os_activation.txt`, `os_weight.txt` | `out_raw.txt`, `out.txt` |
| `tiling` | tiling, block-5 layer, 64 × 2 tiles | `alphas/tiling` | `block5/pass0_64x2` | `act_pass0.txt`, `weight.txt` | `sum_pass0.txt`, `out.txt` |
| `requant` | requant + tiling, block 5, 3 passes | `alphas/requant` | `block5/sampled_3pass` | `act_pass0.txt`, `weight.txt`, `rq_pass*.txt` | `sum_pass*.txt`, `rqout_pass*.txt`, `act_pass{1,2}.txt`, `out.txt` |
| `vusa` | VUSA, generated 80 %-sparse layer | `alphas/vusa` | none | generated (`W_SPARSITY`, `SEED`, `MACS`, `NO_SPLIT` env vars) | computed in the testbench |
| `part2-diff` | Part 2, differential | `part2` | `sim` | `input/X0..X3.txt`, Part 1 weights | `y_diff.txt`, `y_ref.txt` |
| `part2-conv` | Part 2, conventional | `part2` | `sim` | same | same |

`alphas/requant` also builds `core_tb_dv.v` (the DV notebook's testbench); it runs on the dump the notebook writes into `alphas/requant/dv/`.

Where the stimulus comes from:
* **Part 1 layer** (`baseline/sim`, copied into `alphas/zero_gating/sim`, `alphas/output_stationary/sim` and, weights only, `part2/sim`): the Part 1 notebook, which is no longer in `project/software` (it is in the git history: `git show 6f8c73d:project/software/Project_Part1_VGG16_Squeeze.ipynb`). The `os` files are derived with `python3 python/gen_os_stim.py sim` inside `alphas/output_stationary`.
* **Block-5 layer** (`alphas/tiling/block5`, `alphas/zero_gating/block5`, `alphas/requant/block5`): `software/VGGNet16_Looped_Mac_GPU_executed.ipynb` through `tiled_stim.py`.
* **Part 2** (`part2/sim`): `python/part2.py gen` from the provided frames `sim/input/X0..X3.txt`; `run.sh` does this when the files are missing and runs `part2.py analyze` after the simulation.

## Running

Needs Icarus Verilog (`iverilog`, `vvp`) and Python 3 (stdlib only for the scripts); GTKWave is optional.

From `project/`:

```
cd project
./run.sh <test>                # e.g. ./run.sh base
./run.sh <test> --wave         # also dump a VCD and open it in GTKWave
./run.sh <test> --stim <dir>   # run the test on another stimulus folder
./run.sh build                 # compile every hardware version, no simulation
./run.sh regress               # all tests, PASS / FAIL table (~3.5 min)
```

Or inside one hardware folder, on its own:

```
cd project/hardware/alphas/vusa
./run.sh                       # build + simulate this version's tests
./run.sh <test>                # one test
./run.sh build                 # compile only
./run.sh --help                # the folder's tests and notes
```

Each run compiles into the folder's `build/` (gitignored), runs `vvp` inside the stimulus folder, and prints the `iverilog` and `vvp` commands it uses. Every build runs `iverilog -Wall -Wno-timescale` and is warning-free.

FPGA (Quartus 19.1, Cyclone IV GX): `cd project/fpga && quartus_sh -t run_sweep.tcl [T R]` builds `corelet` for the (`tiling_alpha`, `requant_alpha`) configurations from `hardware/baseline`, `hardware/alphas/tiling` and `hardware/alphas/requant`.

## Variant design (`variants/sunkara_alphas/`)

A second, independent RTL line from the `part2_verif` branch (with `part2_differential` and `sunkara_alpha_sys_array`). Its instruction encoding differs from the main design (36-bit `inst`, 3-bit `inst_x`), so it is kept separate. It is split the same way, under `variants/sunkara_alphas/project/hardware/`:

| Folder | Version | Tests (`./run.sh <test>`) | Stimulus |
|---|---|---|---|
| `baseline/` | base WS design | `base` | `sim/` (real Part 1 layer) |
| `alphas/tiling/` | tiling (a testbench-level schedule; same RTL as the baseline) | `tiling` (2 × 2 tiles) | generated into `build/` |
| `alphas/otf_sfu/` | on-the-fly SFU accumulation (`otf_sfu_alpha = 1`) | `otf` (1 tile), `otf-tiled` (2 × 2 tiles) | generated into `build/` |
| `alphas/bitrec_2bit/` | bit reconfiguration, 2-bit mode (`bitrec_alpha = 1`, `prec_2b = 1`) | `bitrec-2b` | `sim/` (real 2-bit layer) |
| `alphas/output_stationary/` | output stationary (`os_alpha = 1`) | `os` | `sim/` (real layer), OS layout derived into `build/` |
| `combined/` | all four alphas in one RTL, any combination | `base`, `alpha` (env vars `NIT NOT TILING OTF BITREC PREC2B OSA CHUNK`), `./regress.sh` (every combination of the branch) | `sim/`, `sim_2b/`, generated |
| `part2/` | Part 2, own RTL copy | `part2-diff`, `part2-conv` | `sim/` (frames + Part 1 weights) |

Each folder has the same layout and `run.sh` as above. From `variants/sunkara_alphas/project/`, the Makefile forwards to the folders:

```
make                              # baseline
make build                        # compile every folder, no simulation
make tiling | otf | otf-tiled | bitrec | os
make alpha STIM=<dir> NIT=2 NOT=2 TILING=1 OTF=1 BITREC=1 PREC2B=0 OSA=0 CHUNK=36
make regress                      # base + every alpha combination
make part2 P2MODE=diff|conv       # also part2-gen, part2-analyze, part2-all
```

Design notes for the variant: `variants/sunkara_alphas/project/ARCHITECTURE.md`, `ALPHAS.md` and `PART2.md`. Its notebooks (2-bit QAT, Part 2 verification, Part 1) are in `variants/sunkara_alphas/software/`.

## Verification status of the folder split

The split was checked by compilation only: every folder builds `-Wall` clean, and each test's compiled netlist is identical (addresses and source paths aside) to the build from the shared RTL with the old `-P` flags; `corelet` and `core` as top match as well. The simulations have not been rerun on the new layout (`./run.sh regress`, and `make regress` for the variant).
