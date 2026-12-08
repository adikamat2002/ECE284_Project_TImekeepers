// core (Part 2, differential processing): corelet + XMEM + PMEM + YMEM.
//
// inst[51:0]; bits 35..0 as in Part 1 except where noted.
//   [51] A_pmem[11]  (PMEM is 4096 deep)
//   [50:41] A_ymem   [40] WEN_ymem  [39] CEN_ymem
//   [38] acc_ld (SFP: acc <= YMEM Q)  [37] sh4 (SFP: add psum << 4)  [36] act_signed (PEs)
//   [35] unused (Part 1 pmem_wsel: the SFP now writes to YMEM)  [34] relu  [33] acc
//   [32] CEN_pmem    [31] WEN_pmem  [30:20] A_pmem[10:0]
//   [19] CEN_xmem    [18] WEN_xmem  [17:7]  A_xmem
//   [6] ofifo_rd  [5] ififo_wr (unused)  [4] ififo_rd (unused)
//   [3] l0_rd     [2] l0_wr  [1] execute  [0] load
//
// Memory map (per 4x4 output tile):
//   XMEM (32b x 2048): pass p activation words at p*36 + nij, weights of the current kij at 1024..1031
//   PMEM (128b x 4096): raw psums at (p*9 + kij)*36 + nij
//   YMEM (8*y_bw x 1024): frame f output of global pixel g at f*256 + g (f = 0: the stored Y0)
module core_part2 (clk, inst, ofifo_valid, D_xmem, sfp_out, reset);

  parameter bw = 4;
  parameter psum_bw = 16;
  parameter y_bw = 20;
  parameter col = 8;
  parameter row = 8;

  input  clk, reset;
  input  [51:0] inst;
  input  [row*bw-1:0] D_xmem;
  output ofifo_valid;
  output [col*y_bw-1:0] sfp_out;

  wire [row*bw-1:0]      xmem_q;
  wire [col*psum_bw-1:0] pmem_q;
  wire [col*psum_bw-1:0] pmem_d;
  wire [col*y_bw-1:0]    ymem_q;

  sram_32b_w2048 xmem_instance (
      .CLK(clk), .D(D_xmem), .Q(xmem_q),
      .CEN(inst[19]), .WEN(inst[18]), .A(inst[17:7]));

  sram_param #(.width(col*psum_bw), .num(4096), .aw(12)) pmem_instance (
      .CLK(clk), .D(pmem_d), .Q(pmem_q),
      .CEN(inst[32]), .WEN(inst[31]), .A({inst[51], inst[30:20]}));

  sram_param #(.width(col*y_bw), .num(1024), .aw(10)) ymem_instance (
      .CLK(clk), .D(sfp_out), .Q(ymem_q),
      .CEN(inst[39]), .WEN(inst[40]), .A(inst[50:41]));

  corelet_part2 #(.bw(bw), .psum_bw(psum_bw), .y_bw(y_bw), .col(col), .row(row)) corelet_instance (
      .clk(clk), .reset(reset),
      .load(inst[0]), .execute(inst[1]),
      .l0_wr(inst[2]), .l0_rd(inst[3]),
      .ofifo_rd(inst[6]),
      .acc(inst[33]), .relu(inst[34]),
      .act_signed(inst[36]), .sh4(inst[37]), .acc_ld(inst[38]),
      .xmem_q(xmem_q), .pmem_q(pmem_q), .pmem_d(pmem_d), .ymem_q(ymem_q),
      .ofifo_valid(ofifo_valid), .sfp_out(sfp_out));

endmodule
