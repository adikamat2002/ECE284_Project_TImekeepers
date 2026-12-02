// VUSA SPE: mac_tile's registers and load protocol without the MAC (see vusa_row).
// With no MAC attached (w = 0) the psum passes straight through.
module vusa_spe (clk, reset, in_w, out_e, inst_w, inst_e, in_n, a_q, b_q, c_q);

  parameter bw = 4;
  parameter psum_bw = 16;

  input                     clk, reset;
  input      [bw-1:0]       in_w;
  output     [bw-1:0]       out_e;
  input      [1:0]          inst_w;    // [1]: execute, [0]: kernel loading
  output     [1:0]          inst_e;
  input      [psum_bw-1:0]  in_n;
  output reg [bw-1:0]       a_q;
  output reg [bw-1:0]       b_q;
  output reg [psum_bw-1:0]  c_q;

  reg [1:0] inst_q;
  reg       load_ready_q;   // 1 = this SPE has not captured its weight yet

  assign out_e  = a_q;
  assign inst_e = inst_q;

  always @ (posedge clk) begin
    if (reset) begin
      inst_q       <= 2'b00;
      load_ready_q <= 1'b1;
      a_q          <= {bw{1'b0}};
      b_q          <= {bw{1'b0}};
      c_q          <= {psum_bw{1'b0}};
    end
    else begin
      inst_q[1] <= inst_w[1];                 // execute always passes through
      c_q       <= in_n;                      // psum from the north, every cycle
      if (inst_w[0] | inst_w[1])              // activation / weight stream
        a_q <= in_w;
      if (inst_w[0] & load_ready_q) begin     // capture own weight once
        b_q          <= in_w;
        load_ready_q <= 1'b0;
      end
      if (!load_ready_q)                      // forward load only after own capture
        inst_q[0] <= inst_w[0];
    end
  end

endmodule
