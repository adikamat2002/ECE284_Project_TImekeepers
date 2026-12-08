// VUSA row (arch = 2): col register-only SPEs sharing `macs` MACs, same timing as mac_row.
// MAC k can serve SPE k..k+span. The i-th non-zero weight (column p_i) goes to MAC
// max(i, p_i - span), so any row with at most `macs` non-zeros maps; more raises `overflow`
// and the controller has to split the pass. The mapping is registered after the weight load.
module vusa_row (clk, out_s, in_w, in_n, valid, inst_w, reset, overflow);

  parameter bw = 4;
  parameter psum_bw = 16;
  parameter col = 8;
  parameter macs = 4;
  localparam span = col - macs;
  localparam IW = 4;                  // index width (col <= 16)

  input  clk, reset;
  output [psum_bw*col-1:0] out_s;
  output [col-1:0] valid;
  input  [bw-1:0] in_w;               // inst[1]:execute, inst[0]: kernel loading
  input  [1:0] inst_w;
  input  [psum_bw*col-1:0] in_n;
  output overflow;                    // more than `macs` non-zero weights

  // SPE chain, wired like mac_row
  wire [(col+1)*bw-1:0] temp;         // west->east activation/weight chain
  wire [2*(col+1)-1:0]  inst_temp;    // west->east instruction chain
  wire [col*bw-1:0]      a_all, b_all;
  wire [col*psum_bw-1:0] c_all;

  assign temp[bw-1:0]   = in_w;
  assign inst_temp[1:0] = inst_w;

  genvar g;
  generate
  for (g = 0; g < col; g = g + 1) begin : spe_num
    vusa_spe #(.bw(bw), .psum_bw(psum_bw)) spe_instance (
      .clk(clk), .reset(reset),
      .in_w  (temp[bw*(g+1)-1:bw*g]),
      .out_e (temp[bw*(g+2)-1:bw*(g+1)]),
      .inst_w(inst_temp[2*(g+1)-1:2*g]),
      .inst_e(inst_temp[2*(g+2)-1:2*(g+1)]),
      .in_n  (in_n[psum_bw*(g+1)-1:psum_bw*g]),
      .a_q   (a_all[bw*(g+1)-1:bw*g]),
      .b_q   (b_all[bw*(g+1)-1:bw*g]),
      .c_q   (c_all[psum_bw*(g+1)-1:psum_bw*g]));
    assign valid[g] = inst_temp[2*(g+2)-1];
  end
  endgenerate

  // MAC-to-SPE mapping from the weights
  reg [col-1:0]     use_c;            // SPE j has a MAC attached
  reg [col*IW-1:0]  kidx_c;           // which MAC serves SPE j
  reg [macs-1:0]    en_c;             // MAC k is in use
  reg [macs*IW-1:0] off_c;            // MAC k sits at SPE k + off
  reg               ovf_c;
  integer j, k, d, cnt, kk;

  always @ (*) begin
    use_c  = {col{1'b0}};
    kidx_c = {(col*IW){1'b0}};
    en_c   = {macs{1'b0}};
    off_c  = {(macs*IW){1'b0}};
    ovf_c  = 1'b0;
    cnt    = 0;
    for (j = 0; j < col; j = j + 1) begin
      if (|b_all[bw*j +: bw]) begin
        if (cnt < macs) begin
          kk = (cnt > j - span) ? cnt : j - span;      // k_i = max(i, p_i - span)
          use_c[j]           = 1'b1;
          kidx_c[IW*j +: IW] = kk;
          en_c[kk]           = 1'b1;
          off_c[IW*kk +: IW] = j - kk;
        end
        else
          ovf_c = 1'b1;
        cnt = cnt + 1;
      end
    end
  end

  // mapping registers
  reg [col-1:0]     use_q;
  reg [col*IW-1:0]  kidx_q;
  reg [macs-1:0]    en_q;
  reg [macs*IW-1:0] off_q;
  reg               ovf_q;

  always @ (posedge clk) begin
    if (reset) begin
      use_q  <= {col{1'b0}};
      kidx_q <= {(col*IW){1'b0}};
      en_q   <= {macs{1'b0}};
      off_q  <= {(macs*IW){1'b0}};
      ovf_q  <= 1'b0;
    end
    else begin
      use_q  <= use_c;
      kidx_q <= kidx_c;
      en_q   <= en_c;
      off_q  <= off_c;
      ovf_q  <= ovf_c;
    end
  end

  assign overflow = ovf_q;

  // MAC input muxes: SPE k..k+span -> MAC k
  reg [macs*bw-1:0]      a_m, b_m;
  reg [macs*psum_bw-1:0] c_m;

  always @ (*) begin
    a_m = {(macs*bw){1'b0}};
    b_m = {(macs*bw){1'b0}};
    c_m = {(macs*psum_bw){1'b0}};
    for (k = 0; k < macs; k = k + 1)
      for (d = 0; d <= span; d = d + 1)
        if (en_q[k] && (off_q[IW*k +: IW] == d)) begin
          a_m[bw*k +: bw]           = a_all[bw*(k+d) +: bw];
          b_m[bw*k +: bw]           = b_all[bw*(k+d) +: bw];
          c_m[psum_bw*k +: psum_bw] = c_all[psum_bw*(k+d) +: psum_bw];
        end
  end

  wire [macs*psum_bw-1:0] m_out;

  generate
  for (g = 0; g < macs; g = g + 1) begin : mac_num
    mac #(.bw(bw), .psum_bw(psum_bw)) mac_instance (
      .a(a_m[bw*(g+1)-1:bw*g]),
      .b(b_m[bw*(g+1)-1:bw*g]),
      .c(c_m[psum_bw*(g+1)-1:psum_bw*g]),
      .out(m_out[psum_bw*(g+1)-1:psum_bw*g]),
      .act_signed(1'b0));
  end
  endgenerate

  // SPE output muxes: MAC result, or bypass for w = 0. Only MACs j-span..j reach SPE j.
  reg [col*psum_bw-1:0] out_r;

  always @ (*) begin
    for (j = 0; j < col; j = j + 1) begin
      out_r[psum_bw*j +: psum_bw] = c_all[psum_bw*j +: psum_bw];     // bypass (w = 0)
      for (k = 0; k < macs; k = k + 1)
        if ((k <= j) && (j - k <= span))
          if (use_q[j] && (kidx_q[IW*j +: IW] == k))
            out_r[psum_bw*j +: psum_bw] = m_out[psum_bw*k +: psum_bw];
    end
  end

  assign out_s = out_r;

endmodule
