// corelet for Part 2: the SFP (sfp_part2) writes to YMEM and can load Y0 back from it,
// PMEM only holds psums (no pmem_wsel), and act_signed is broadcast to the PEs.
module corelet_part2 (clk, reset,
                load, execute, l0_wr, l0_rd, ofifo_rd, acc, sh4, acc_ld, relu, act_signed,
                xmem_q, pmem_q, pmem_d, ymem_q, ofifo_valid, sfp_out);

  parameter bw = 4;
  parameter psum_bw = 16;
  parameter y_bw = 20;
  parameter col = 8;
  parameter row = 8;

  input  clk, reset;
  input  load, execute;
  input  l0_wr, l0_rd;
  input  ofifo_rd;
  input  acc, sh4, acc_ld, relu;
  input  act_signed;             // 1 for dX passes

  input  [row*bw-1:0]      xmem_q;
  input  [col*psum_bw-1:0] pmem_q;
  output [col*psum_bw-1:0] pmem_d;
  input  [col*y_bw-1:0]    ymem_q;
  output                   ofifo_valid;
  output [col*y_bw-1:0]    sfp_out;

  wire [row*bw-1:0]      l0_out;
  wire [col*psum_bw-1:0] array_out;
  wire [col-1:0]         array_valid;
  wire [col*psum_bw-1:0] ofifo_out;
  wire l0_full, l0_ready, ofifo_full, ofifo_ready;

  l0 #(.row(row), .bw(bw)) l0_instance (
      .clk(clk), .reset(reset),
      .in(xmem_q), .out(l0_out),
      .rd(l0_rd), .wr(l0_wr),
      .o_full(l0_full), .o_ready(l0_ready));

  mac_array #(.bw(bw), .psum_bw(psum_bw), .col(col), .row(row)) mac_array_instance (
      .clk(clk), .reset(reset), .act_signed(act_signed), .os_mode(1'b0), .drain(1'b0),
      .in_w(l0_out),
      .in_n({col*psum_bw{1'b0}}),
      .inst_w({execute, load}),
      .out_s(array_out),
      .valid(array_valid));

  ofifo #(.col(col), .bw(psum_bw)) ofifo_instance (
      .clk(clk), .reset(reset),
      .in(array_out), .out(ofifo_out),
      .wr(array_valid), .rd(ofifo_rd),
      .o_full(ofifo_full), .o_ready(ofifo_ready), .o_valid(ofifo_valid));

  sfp_part2 #(.col(col), .psum_bw(psum_bw), .y_bw(y_bw)) sfp_instance (
      .clk(clk), .reset(reset),
      .acc(acc), .sh4(sh4), .acc_ld(acc_ld), .relu(relu),
      .in(pmem_q), .y_in(ymem_q), .out(sfp_out));

  assign pmem_d = ofifo_out;

endmodule
