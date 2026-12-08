# ECE 284 Final Project: Submission Structure

Use this structure for your final project. Copy this folder into your team's GitHub repository, named `ECE284_Team_<Teamname>` with your team name, and put your files in each part. You submit by pushing a git tag to that repository (see [Submission](#submission)).

Submissions that do not follow this structure may lose up to **15%**.

## Folder layout

```
ECE284_Team_<Teamname>/
├── Part1_Vanilla/
│   ├── software/            VGG16 quantization-aware training
│   └── hardware/            RTL core, testbench and verification
│       ├── verilog/         design files + core_tb.v
│       └── sim/             filelist, activation.txt, weight_kij0-8.txt, psum.txt
├── Part2_Diff_Processing/   Differential video-frame processing
│   ├── verilog/             design files + core_tb.v
│   └── sim/                 filelist, stimulus and expected-output files
├── Part3_Alphas/            +alpha
│   ├── alpha1/
│   │   ├── software/
│   │   └── hardware/
│   └── alpha2/
│       ├── software/
│       └── hardware/
└── Part4_docs/              Report, poster, progress report, FPGA report
```

Each folder has a README.md that says what goes in it. You can keep these README files in your repository or replace them with your own notes.

## Which folder holds which part of the project

| Folder | Project description |
|--------|---------------------|
| `Part1_Vanilla/software` | Part 1, Step 1: train VGG16 with quantization-aware training |
| `Part1_Vanilla/hardware` | Part 1, Steps 2 to 4: RTL core, testbench and verification |
| `Part4_docs` (FPGA report) | Part 1, Step 5: FPGA mapping |
| `Part3_Alphas` | Part 1, Step 6: +alpha |
| `Part2_Diff_Processing` | Part 2: differential input processing for video frames |
| `Part4_docs` | Part 3: report and poster |

## Rules for hardware folders

These apply to `Part1_Vanilla/hardware`, `Part2_Diff_Processing` and every alpha `hardware` folder.

- Each folder must work on its own. Its `verilog/` folder holds every design file it needs, including unchanged ones such as the SRAM models. Do not reference files in another part.
- `sim/filelist` is named exactly `filelist`, with no `.txt` or other extension. It lists one file per line, as a path relative to `sim/` (for example `../verilog/core.v`). Do not use absolute paths.
- TAs compile and run from inside `sim/`, for example:
  ```
  cd Part1_Vanilla/hardware/sim
  iveri filelist
  irun
  ```
- Because the simulation runs from `sim/`, the testbench should open text files by name only, for example `$fopen("activation.txt", "r")`.

## Submission

You submit by pushing a git tag to your team's GitHub repository. TAs grade the commit that the tag points to. The course staff must be able to open your repository; see the assignment page for how to give them access.

| Submission | Tag | Deadline | What it is for |
|------------|-----|----------|----------------|
| Initial | `initial` | None | Proof of progress: your project as it was on the day of your poster presentation (passing functionality, alpha implementation and so on). |
| Final | `final` | **December 12, 2026, 11:59 PM** (Pacific time) | Grading. Anything added after your poster session, including new alphas, must be explicitly mentioned in the report. |

To create and push a tag, commit all your files first, then run:

```
git tag final
git push origin final
```

- A tag counts only once it is on GitHub. `git tag` on its own creates it only on your computer, so check that it appears under **Tags** on your repository's GitHub page.
- The `initial` tag must point to a commit from the day of your poster presentation. If you create it later, give it that commit's hash: `git tag initial <commit-hash>`.
- The time the `final` tag reaches GitHub is your submission time. Pushing it after the deadline, including moving or re-pushing it, gets the same late penalty as the homeworks.
- To change your final submission before the deadline, move the tag to your latest commit:
  ```
  git tag -f final
  git push -f origin final
  ```
