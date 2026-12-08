// Created by prof. Mingu Kang @VVIP Lab in UCSD ECE department
// Please do not spread this code without permission
module mac_tile (clk, out_s, in_w, out_e, in_n, inst_w, inst_e, reset, os_mode, drain, act_signed);

parameter bw = 4;
parameter psum_bw = 16;
parameter zero_gate = 0;  // arch = 1

output [psum_bw-1:0] out_s;
input  [bw-1:0] in_w; // inst[1]:execute, inst[0]: kernel loading
output [bw-1:0] out_e;
input  [1:0] inst_w;
output [1:0] inst_e;
input  [psum_bw-1:0] in_n;
input  clk;
input  reset;
input  os_mode;  // 0: WS, 1: OS
input  drain;    // OS: shift the sums south
input  act_signed; // Part 2

reg [1:0]         inst_q;        // [1]: execute, [0]: kernel loading
reg [bw-1:0]      a_q;           // activation (x)
reg [bw-1:0]      b_q;           // weight (w): WS = stationary once loaded, OS = streamed from the north
reg [psum_bw-1:0] c_q;           // WS: psum from the north, OS: this PE's accumulator
reg               load_ready_q;  // 1 = this PE has not loaded its weight yet

wire [psum_bw-1:0] mac_out;
wire [bw-1:0]      a_mac;         // activation operand seen by the multiplier

assign out_e  = a_q;
assign inst_e = inst_q;
// WS: psum goes south.  OS: weight goes south while executing, accumulator while draining.
assign out_s  = !os_mode ? mac_out :
                drain    ? c_q     : {{(psum_bw-bw){1'b0}}, b_q};

// Zero-weight gating: the multiplier gets its own copy of a, loaded only when w != 0,
// so its inputs don't toggle for zero weights (a_q still moves east).
generate
if (zero_gate) begin : zg
  reg [bw-1:0] a_mul_q;
  wire         w_nz = |b_q;
  always @ (posedge clk) begin
    if (reset)
      a_mul_q <= {bw{1'b0}};
    else if ((inst_w[0] | inst_w[1]) & w_nz)
      a_mul_q <= in_w;
  end
  assign a_mac = a_mul_q;
end
else begin : dense
  assign a_mac = a_q;
end
endgenerate

mac #(.bw(bw), .psum_bw(psum_bw)) mac_instance (
        .a(a_mac),
        .b(b_q),
        .c(c_q),
	.out(mac_out),
	.act_signed(act_signed)
);

always @ (posedge clk) begin
  if (reset) begin
    inst_q       <= 2'b00;
    load_ready_q <= 1'b1;
    a_q          <= {bw{1'b0}};
    b_q          <= {bw{1'b0}};
    c_q          <= {psum_bw{1'b0}};
  end
  else begin
    // execution instruction always passes through
    inst_q[1] <= inst_w[1];

    // activation / weight stream moves west -> east on load or execute
    if (inst_w[0] | inst_w[1])
      a_q <= in_w;

    if (os_mode) begin
      // OS: weight arrives from the north with the activation and moves south
      if (inst_w[1])
        b_q <= in_n[bw-1:0];
      // drain: column becomes a shift register (zeros shift in from the top row)
      // execute: accumulate in place, only when a_q/b_q hold a fresh operand pair
      if (drain)
        c_q <= in_n;
      else if (inst_q[1])
        c_q <= mac_out;
    end
    else begin
      // WS: psum from the north is latched every cycle
      c_q <= in_n;

      // capture own weight once, then stop being "ready"
      if (inst_w[0] & load_ready_q) begin
        b_q          <= in_w;
        load_ready_q <= 1'b0;
      end
    end

    // forward kernel-load instruction only after own weight is loaded
    if (!load_ready_q)
      inst_q[0] <= inst_w[0];
  end
end

endmodule
