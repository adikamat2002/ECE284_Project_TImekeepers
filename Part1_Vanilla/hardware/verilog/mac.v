// Created by prof. Mingu Kang @VVIP Lab in UCSD ECE department
// Please do not spread this code without permission 
// act_signed: 0 = unsigned activation (0..15), 1 = signed (-8..7, Part 2's dX)
module mac (out, a, b, c, act_signed);

parameter bw = 4;
parameter psum_bw = 16;

output signed [psum_bw-1:0] out;
input signed  [bw-1:0] a;  // activation
input signed  [bw-1:0] b;  // weight
input signed  [psum_bw-1:0] c;
input         act_signed;


wire signed [2*bw:0] product;
wire signed [psum_bw-1:0] psum;
wire signed [bw:0]   a_pad;

assign a_pad = {act_signed & a[bw-1], a}; // zero-extend (unsigned) or sign-extend (signed)
assign product = a_pad * b;

assign psum = product + c;
assign out = psum;

endmodule
