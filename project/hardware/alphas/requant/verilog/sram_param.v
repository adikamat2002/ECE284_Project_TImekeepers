// Single-port SRAM like sram_32b_w2048, with width and depth as parameters
// (160b PMEM with tiling_alpha; Part 2's PMEM and YMEM).
module sram_param (CLK, D, Q, CEN, WEN, A);

  parameter width = 128;
  parameter num   = 4096;
  parameter aw    = 12;

  input  CLK;
  input  WEN;
  input  CEN;
  input  [width-1:0] D;
  input  [aw-1:0] A;
  output [width-1:0] Q;

  reg [width-1:0] memory [num-1:0];
  reg [aw-1:0] add_q;
  assign Q = memory[add_q];

  always @ (posedge CLK) begin
   if (!CEN && WEN) // read
      add_q <= A;
   if (!CEN && !WEN) // write
      memory[A] <= D;
  end

endmodule
