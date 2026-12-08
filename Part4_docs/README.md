# Part4: Reports and poster

## What goes here

Put these four PDFs in this folder, with your team name in place of `<Teamname>`:

```
Part4_docs/
├── ECE284_Team_<Teamname>_Report.pdf
├── ECE284_Team_<Teamname>_Poster.pdf
├── ECE284_Team_<Teamname>_Progress_Report.pdf
└── ECE284_Team_<Teamname>_FPGA_Report.pdf
```

For example, team "Systolic" submits `ECE284_Team_Systolic_Report.pdf`.

## FPGA report

Project Part 1, Step 5.

### Flow

1. Map `corelet.v` (not `core.v`) onto the Cyclone IV GX **EP4CGX150DF31I7AD** with **Quartus Prime 19.1**.
2. Run synthesis and place and route.
3. Read Fmax at the slow corner.
4. Measure power with a **20%** input toggle rate.

This is not a frequency competition. The goal is to go through the whole flow.

### Required table

Your FPGA report must have a table with these parameters:

![Example table: Cyclone IV FPGA mapping of the vanilla version](fpga_report_table_example.png)

The numbers above are for a heavily optimized design. Yours may be much higher or lower, so do not treat them as targets. The example shows which parameters to report and how to calculate them:

- **Total operations**: 8 × 8 MACs, 2 operations each = 128 per cycle.
- **GOPs/s**: total operations × Fmax. In the example, 128 × 132.29 MHz = 16.93 GOPs/s.
- **TOPs/W**: GOPs/s ÷ thermal dynamic power in mW. In the example, 16.93 ÷ 15.69 mW = 1.079 TOPs/W.
