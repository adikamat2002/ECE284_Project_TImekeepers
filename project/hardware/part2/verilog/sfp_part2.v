// SFP for Part 2: one y_bw-bit accumulator per column. Priority reset > acc_ld > acc > relu.
//   acc        acc += in
//   acc & sh4  acc += in << 4     (high-nibble pass)
//   acc_ld     acc  = y_in        (stored Y0 from YMEM)
// Y0 = 16*(W x X0_high) + (W x X0_low); Yi = Y0 + W x dXi. |Y| < 2^18, so y_bw = 20.
module sfp_part2 (clk, reset, acc, sh4, acc_ld, relu, in, y_in, out);

  parameter col = 8;
  parameter psum_bw = 16;
  parameter y_bw = 20;

  input  clk, reset;
  input  acc, sh4, acc_ld, relu;
  input  [col*psum_bw-1:0] in;
  input  [col*y_bw-1:0]    y_in;
  output [col*y_bw-1:0]    out;

  genvar i;
  for (i=0; i<col; i=i+1) begin : col_num
    reg  signed [y_bw-1:0]    acc_q;
    wire signed [psum_bw-1:0] in_c  = in[psum_bw*(i+1)-1:psum_bw*i];
    wire signed [y_bw-1:0]    in_x  = in_c;                     // sign-extend to y_bw
    wire signed [y_bw-1:0]    addend = sh4 ? (in_x <<< 4) : in_x;

    assign out[y_bw*(i+1)-1:y_bw*i] = acc_q;

    always @ (posedge clk) begin
      if (reset)
        acc_q <= {y_bw{1'b0}};
      else if (acc_ld)
        acc_q <= y_in[y_bw*(i+1)-1:y_bw*i];
      else if (acc)
        acc_q <= acc_q + addend;
      else if (relu && acc_q[y_bw-1])
        acc_q <= {y_bw{1'b0}};
    end
  end

endmodule
