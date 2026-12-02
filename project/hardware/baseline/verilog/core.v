// core: corelet + XMEM + PMEM.
//
// inst[37:0]:
//   [37] drain (OS)  [36] os_mode (0: WS, 1: OS)
//   [35] pmem_wsel  [34] relu  [33] acc
//   [32] CEN_pmem   [31] WEN_pmem  [30:20] A_pmem
//   [19] CEN_xmem   [18] WEN_xmem  [17:7]  A_xmem
//   [6] ofifo_rd  [5] ififo_wr (OS)  [4] ififo_rd (OS)
//   [3] l0_rd     [2] l0_wr  [1] execute  [0] load
// inst_x[1:0] (requant_alpha, else tie to 0):
//   [1] rq_ld      shift the XMEM word read last cycle into the SFP requant parameters
//   [0] xmem_wsel  1: XMEM D = SFP requant word instead of D_xmem
module core (clk, inst, inst_x, ofifo_valid, D_xmem, sfp_out, reset);

  parameter bw = 4;
  parameter psum_bw = 16;
  parameter col = 8;
  parameter row = 8;
  parameter tiling_alpha = 0;
  parameter acc_bw = 20;
  parameter requant_alpha = 0;
  parameter os_alpha = 0;
  localparam W = tiling_alpha ? acc_bw : psum_bw;   // PMEM / SFP lane width
  parameter arch = 0;        // see corelet

  input  clk, reset;
  input  [37:0] inst;
  input  [1:0]  inst_x;
  input  [row*bw-1:0] D_xmem;
  output ofifo_valid;
  output [col*W-1:0] sfp_out;

  wire [row*bw-1:0] xmem_q;
  wire [col*W-1:0]  pmem_q;
  wire [col*W-1:0]  pmem_d;
  wire [col*bw-1:0] rq_out;
  wire [row*bw-1:0] xmem_d;

  generate
    if (requant_alpha) begin : g_xmem_d
      assign xmem_d = inst_x[0] ? rq_out : D_xmem;
    end else begin : g_xmem_d
      assign xmem_d = D_xmem;
    end
  endgenerate

  sram_32b_w2048 xmem_instance (
      .CLK(clk), .D(xmem_d), .Q(xmem_q),
      .CEN(inst[19]), .WEN(inst[18]), .A(inst[17:7]));

  generate
    if (tiling_alpha) begin : g_pmem
      sram_param #(.width(col*W), .num(2048), .aw(11)) pmem_instance (
          .CLK(clk), .D(pmem_d), .Q(pmem_q),
          .CEN(inst[32]), .WEN(inst[31]), .A(inst[30:20]));
    end else begin : g_pmem
      sram_128b_w2048 pmem_instance (
          .CLK(clk), .D(pmem_d), .Q(pmem_q),
          .CEN(inst[32]), .WEN(inst[31]), .A(inst[30:20]));
    end
  endgenerate

  corelet #(.bw(bw), .psum_bw(psum_bw), .col(col), .row(row),
            .tiling_alpha(tiling_alpha), .acc_bw(acc_bw),
            .requant_alpha(requant_alpha), .os_alpha(os_alpha), .arch(arch)) corelet_instance (
      .clk(clk), .reset(reset),
      .load(inst[0]), .execute(inst[1]),
      .l0_wr(inst[2]), .l0_rd(inst[3]),
      .ofifo_rd(inst[6]),
      .acc(inst[33]), .relu(inst[34]), .pmem_wsel(inst[35]),
      .rq_ld(requant_alpha ? inst_x[1] : 1'b0),
      .os_mode(os_alpha ? inst[36] : 1'b0), .drain(os_alpha ? inst[37] : 1'b0),
      .ififo_wr(os_alpha ? inst[5] : 1'b0), .ififo_rd(os_alpha ? inst[4] : 1'b0),
      .xmem_q(xmem_q), .pmem_q(pmem_q), .pmem_d(pmem_d),
      .ofifo_valid(ofifo_valid), .sfp_out(sfp_out), .rq_out(rq_out));

endmodule
