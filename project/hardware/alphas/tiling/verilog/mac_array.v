// Created by prof. Mingu Kang @VVIP Lab in UCSD ECE department
// Please do not spread this code without permission
module mac_array (clk, reset, out_s, in_w, in_n, inst_w, valid, os_mode, drain, act_signed);

  parameter bw = 4;
  parameter psum_bw = 16;
  parameter col = 8;
  parameter row = 8;
  parameter arch = 0;        // 0 dense, 1 zero-weight gating, 2 VUSA
  parameter macs = 4;        // VUSA: MACs per row

  input  clk, reset;
  input  os_mode;   // 0: WS, 1: OS
  input  drain;     // OS: broadcast, not skewed
  input  act_signed; // Part 2
  output [psum_bw*col-1:0] out_s;
  input  [row*bw-1:0] in_w; // inst[1]:execute, inst[0]: kernel loading
  input  [1:0] inst_w;
  input  [psum_bw*col-1:0] in_n;
  output [col-1:0] valid;

  reg  [2*row-1:0]               inst_w_temp;  // one 2-bit stage per row
  wire [psum_bw*col*(row+1)-1:0] temp;         // north->south psum chain
  wire [row*col-1:0]             valid_temp;   // valid vectors of all rows
  wire [row-1:0]                 row_overflow; // VUSA: row has more non-zeros than MACs
  wire                           vusa_overflow;// read by the testbench

  assign temp[psum_bw*col-1:0] = in_n;
  assign out_s = temp[psum_bw*col*(row+1)-1:psum_bw*col*row];
  // WS: execute bit leaving the last row.  OS: every column emits one sum per drain cycle.
  assign valid = os_mode ? {col{drain}} : valid_temp[row*col-1:(row-1)*col];
  assign vusa_overflow = |row_overflow;

  genvar i;
  generate
  for (i=1; i < row+1 ; i=i+1) begin : row_num
    if (arch == 2) begin : vusa
      vusa_row #(.bw(bw), .psum_bw(psum_bw), .col(col), .macs(macs)) vusa_row_instance (
         .clk(clk),
         .reset(reset),
	 .in_w(in_w[bw*i-1:bw*(i-1)]),
	 .inst_w(inst_w_temp[2*i-1:2*(i-1)]),
	 .in_n(temp[psum_bw*col*i-1:psum_bw*col*(i-1)]),
	 .valid(valid_temp[col*i-1:col*(i-1)]),
	 .out_s(temp[psum_bw*col*(i+1)-1:psum_bw*col*i]),
	 .overflow(row_overflow[i-1]));
    end
    else begin : dense
      mac_row #(.bw(bw), .psum_bw(psum_bw), .col(col), .zero_gate(arch == 1)) mac_row_instance (
         .clk(clk),
         .reset(reset),
         .os_mode(os_mode),
         .drain(drain),
         .act_signed(act_signed),
	 .in_w(in_w[bw*i-1:bw*(i-1)]),
	 .inst_w(inst_w_temp[2*i-1:2*(i-1)]),
	 .in_n(temp[psum_bw*col*i-1:psum_bw*col*(i-1)]),
	 .valid(valid_temp[col*i-1:col*(i-1)]),
	 .out_s(temp[psum_bw*col*(i+1)-1:psum_bw*col*i]));
      assign row_overflow[i-1] = 1'b0;
    end
  end
  endgenerate

  integer j;
  always @ (posedge clk) begin
   // inst_w flows to row0 to row7
    inst_w_temp[1:0] <= inst_w;
    for (j=1; j < row; j=j+1)
      inst_w_temp[2*j +: 2] <= inst_w_temp[2*(j-1) +: 2];
  end

endmodule
