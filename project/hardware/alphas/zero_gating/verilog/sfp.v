// SFP: one signed accumulator per column. Priority reset > acc > relu; relu clears negative sums.
// tiling_alpha:  lanes are acc_bw bits instead of psum_bw.
// requant_alpha: rq_out[c] = clip((acc*m + b + 2^(s-1)) >>> s, 0, 15), packed like an XMEM word.
//   Parameters are shifted in from XMEM with rq_ld: word c = {3'b0, s[4:0], m[23:0]}, word col+c = b.
module sfp (clk, reset, acc, relu, in, out, rq_ld, rq_in, rq_out);

  parameter col = 8;
  parameter psum_bw = 16;
  parameter tiling_alpha = 0;
  parameter acc_bw = 20;
  parameter requant_alpha = 0;
  parameter bw = 4;
  parameter row = 8;
  localparam W = tiling_alpha ? acc_bw : psum_bw;   // accumulator / PMEM lane width
  localparam RQW = 48;                              // requant datapath width

  input  clk, reset;
  input  acc, relu;
  input  [col*W-1:0] in;
  output [col*W-1:0] out;
  input  rq_ld;
  input  [row*bw-1:0] rq_in;
  output [col*bw-1:0] rq_out;

  reg [31:0] prm [0:2*col-1];     // requant parameters

  genvar i;
  generate
    if (requant_alpha) begin : g_prm
      integer k;
      always @ (posedge clk)
        if (rq_ld) begin
          for (k=0; k<2*col-1; k=k+1)
            prm[k] <= prm[k+1];
          prm[2*col-1] <= rq_in;
        end
    end
  endgenerate

  for (i=0; i<col; i=i+1) begin : col_num
    reg  signed [W-1:0] acc_q;
    wire signed [W-1:0] in_c = in[W*(i+1)-1:W*i];

    assign out[W*(i+1)-1:W*i] = acc_q;

    always @ (posedge clk) begin
      if (reset)
        acc_q <= {W{1'b0}};
      else if (acc)
        acc_q <= acc_q + in_c;
      else if (relu && acc_q[W-1])
        acc_q <= {W{1'b0}};
    end

    if (requant_alpha) begin : g_rq
      wire        [31:0]    pm   = prm[i];
      wire        [31:0]    pb   = prm[col+i];
      wire signed [23:0]    m    = pm[23:0];
      wire        [4:0]     s    = pm[28:24];
      wire signed [31:0]    b    = pb;
      wire signed [RQW-1:0] prod = acc_q * m;
      wire signed [RQW-1:0] rnd  = (s == 5'd0) ? {RQW{1'b0}} : ({{(RQW-1){1'b0}}, 1'b1} << (s - 5'd1));
      wire signed [RQW-1:0] sum  = prod + b + rnd;
      wire signed [RQW-1:0] shr  = sum >>> s;
      assign rq_out[bw*(i+1)-1:bw*i] = shr[RQW-1]              ? {bw{1'b0}} :
                                       (shr > ((1 << bw) - 1)) ? {bw{1'b1}} : shr[bw-1:0];
    end else begin : g_norq
      assign rq_out[bw*(i+1)-1:bw*i] = {bw{1'b0}};
    end
  end

endmodule
