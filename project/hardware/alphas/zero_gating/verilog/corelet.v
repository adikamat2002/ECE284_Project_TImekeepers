// corelet: everything except the SRAMs (the FPGA top).
// PMEM D = pmem_wsel ? sfp_out : OFIFO psums.
// tiling_alpha:  PMEM/SFP lanes are acc_bw bits; OFIFO psums are sign-extended to that width.
// requant_alpha: rq_ld loads the SFP requant parameters from XMEM; rq_out = requantised activations.
// os_alpha:      builds the IFIFO; os_mode = 1 runs output stationary, drain shifts the sums out.
// arch:          0 dense, 1 zero-weight gating, 2 VUSA with `macs` MACs per row.
module corelet (clk, reset,
                load, execute, l0_wr, l0_rd, ofifo_rd, acc, relu, pmem_wsel, rq_ld,
                os_mode, drain, ififo_wr, ififo_rd,
                xmem_q, pmem_q, pmem_d, ofifo_valid, sfp_out, rq_out);

  parameter bw = 4;
  parameter psum_bw = 16;
  parameter col = 8;
  parameter row = 8;
  parameter tiling_alpha = 0;
  parameter acc_bw = 20;
  parameter requant_alpha = 0;
  parameter os_alpha = 0;
  localparam W = tiling_alpha ? acc_bw : psum_bw;   // PMEM / SFP lane width
  parameter arch = 1;
  parameter macs = 4;

  input  clk, reset;
  input  load, execute;
  input  l0_wr, l0_rd;
  input  ofifo_rd;
  input  acc, relu;              // SFP operations
  input  pmem_wsel;              // 0: OFIFO -> PMEM, 1: SFP -> PMEM
  input  rq_ld;                  // requant_alpha
  input  os_mode;                // os_alpha: 0 WS, 1 OS
  input  drain;
  input  ififo_wr, ififo_rd;

  input  [row*bw-1:0] xmem_q;
  input  [col*W-1:0]  pmem_q;
  output [col*W-1:0]  pmem_d;
  output              ofifo_valid;
  output [col*W-1:0]  sfp_out;
  output [col*bw-1:0] rq_out;

  wire [row*bw-1:0]      l0_out;
  wire [col*psum_bw-1:0] array_out;
  wire [col-1:0]         array_valid;
  wire [col*psum_bw-1:0] ofifo_out;
  wire [col*W-1:0]       ofifo_out_w;
  wire [col*bw-1:0]      ififo_out;
  wire [col*psum_bw-1:0] array_in_n;
  wire                   os_on    = os_alpha ? os_mode : 1'b0;
  wire                   drain_on = os_alpha ? drain   : 1'b0;
  wire l0_full, l0_ready, ofifo_full, ofifo_ready, ififo_full, ififo_ready;

  // OS: weights enter on the low bits of in_n; zeros while draining and in WS
  genvar c;
  generate
  for (c=0; c<col; c=c+1) begin : north_in
    assign array_in_n[psum_bw*c +: psum_bw] = (os_on & ~drain_on) ?
        {{(psum_bw-bw){1'b0}}, ififo_out[bw*c +: bw]} : {psum_bw{1'b0}};
  end
  endgenerate

  l0 #(.row(row), .bw(bw)) l0_instance (
      .clk(clk), .reset(reset),
      .in(xmem_q), .out(l0_out),
      .rd(l0_rd), .wr(l0_wr),
      .o_full(l0_full), .o_ready(l0_ready));

  generate
    if (os_alpha) begin : g_ififo
      ififo #(.col(col), .bw(bw)) ififo_instance (
          .clk(clk), .reset(reset),
          .in(xmem_q), .out(ififo_out),
          .rd(ififo_rd), .wr(ififo_wr),
          .o_full(ififo_full), .o_ready(ififo_ready));
    end else begin : g_ififo
      assign ififo_out   = {col*bw{1'b0}};
      assign ififo_full  = 1'b0;
      assign ififo_ready = 1'b1;
    end
  endgenerate

  mac_array #(.bw(bw), .psum_bw(psum_bw), .col(col), .row(row), .arch(arch), .macs(macs)) mac_array_instance (
      .clk(clk), .reset(reset),
      .in_w(l0_out),
      .in_n(array_in_n),
      .inst_w({execute, load}),
      .os_mode(os_on), .drain(drain_on), .act_signed(1'b0),
      .out_s(array_out),
      .valid(array_valid));

  ofifo #(.col(col), .bw(psum_bw)) ofifo_instance (
      .clk(clk), .reset(reset),
      .in(array_out), .out(ofifo_out),
      .wr(array_valid), .rd(ofifo_rd),
      .o_full(ofifo_full), .o_ready(ofifo_ready), .o_valid(ofifo_valid));

  sfp #(.col(col), .psum_bw(psum_bw), .tiling_alpha(tiling_alpha), .acc_bw(acc_bw),
        .requant_alpha(requant_alpha), .bw(bw), .row(row)) sfp_instance (
      .clk(clk), .reset(reset),
      .acc(acc), .relu(relu),
      .in(pmem_q), .out(sfp_out),
      .rq_ld(rq_ld), .rq_in(xmem_q), .rq_out(rq_out));

  generate
    if (tiling_alpha) begin : g_sext
      for (c=0; c<col; c=c+1) begin : lane
        wire [psum_bw-1:0] p = ofifo_out[psum_bw*(c+1)-1:psum_bw*c];
        assign ofifo_out_w[W*(c+1)-1:W*c] = {{(W-psum_bw){p[psum_bw-1]}}, p};
      end
    end else begin : g_base
      assign ofifo_out_w = ofifo_out;
    end
  endgenerate

  assign pmem_d = pmem_wsel ? sfp_out : ofifo_out_w;

endmodule
