// Created by prof. Mingu Kang @VVIP Lab in UCSD ECE department
// Please do not spread this code without permission
module mac_row (clk, out_s, in_w, in_n, valid, inst_w, reset, os_mode, drain, act_signed);

  parameter bw = 4;
  parameter psum_bw = 16;
  parameter col = 8;
  parameter zero_gate = 0;   // see mac_tile

  input  clk, reset;
  input  os_mode, drain;   // see mac_tile
  input  act_signed;       // see mac_tile
  output [psum_bw*col-1:0] out_s;
  output [col-1:0] valid;
  input  [bw-1:0] in_w; // inst[1]:execute, inst[0]: kernel loading
  input  [1:0] inst_w;
  input  [psum_bw*col-1:0] in_n;

  wire  [(col+1)*bw-1:0] temp;        // west->east activation/weight chain
  wire  [2*(col+1)-1:0]  inst_temp;   // west->east instruction chain

  assign temp[bw-1:0]   = in_w;
  assign inst_temp[1:0] = inst_w;

  genvar i;
  generate
  for (i=1; i < col+1 ; i=i+1) begin : col_num
      mac_tile #(.bw(bw), .psum_bw(psum_bw), .zero_gate(zero_gate)) mac_tile_instance (
         .clk(clk),
         .reset(reset),
         .os_mode(os_mode),
         .drain(drain),
         .act_signed(act_signed),
	 .in_w( temp[bw*i-1:bw*(i-1)]),
	 .out_e(temp[bw*(i+1)-1:bw*i]),
	 .inst_w(inst_temp[2*i-1:2*(i-1)]),
	 .inst_e(inst_temp[2*(i+1)-1:2*i]),
	 .in_n(in_n[psum_bw*i-1:psum_bw*(i-1)]),
	 .out_s(out_s[psum_bw*i-1:psum_bw*(i-1)]));

      // column is valid when its forwarded execute bit (inst_e[1]) is high
      assign valid[i-1] = inst_temp[2*(i+1)-1];
  end
  endgenerate

endmodule
