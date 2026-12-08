// Sparse testbench for corelet, arch 0 / 1 / 2. Data comes from SEED: W_SPARSITY % zero weights,
// X_ZERO % zero activations. make sparse ARCH=<n>, or in Questa:
//   vsim -c -Garch=2 work.corelet_sparse_tb -do "run -all; quit -f"
//
// arch 2: a kij block where some row has more than MACS non-zeros is split into column windows
// that fit, one pass each with the other weights zeroed; the SFP adds the passes like extra kij.
// Psums are checked per pass against the masked weights, outputs against the full weights.
`timescale 1ns/1ps

module corelet_sparse_tb;

parameter bw = 4;
parameter psum_bw = 16;
parameter col = 8;
parameter row = 8;
parameter len_nij = 36;            // 6x6 padded input
parameter len_onij = 16;           // 4x4 output
parameter len_kij = 9;
parameter arch = 2;                // 0 dense, 1 zero-gating, 2 VUSA
parameter MACS = 4;                // VUSA MACs per row
parameter W_SPARSITY = 80;         // % of weights forced to 0
parameter X_ZERO = 40;             // % of zero activations
parameter SEED = 284;
parameter T = 10;                  // clock period (ns)
parameter MAX_PASS = 72;
parameter NO_SPLIT = 0;            // 1: never split (VUSA must flag overflow)

reg clk = 1'b0;
always #(T/2) clk = ~clk;

reg reset = 1'b1;
reg load = 0, execute = 0, l0_wr = 0, l0_rd = 0, ofifo_rd = 0;
reg acc = 0, relu = 0, pmem_wsel = 0;
reg  [row*bw-1:0]      xmem_q = 0;
reg  [col*psum_bw-1:0] pmem_q = 0;
wire [col*psum_bw-1:0] pmem_d;
wire [col*psum_bw-1:0] sfp_out;
wire                   ofifo_valid;

`ifdef GATE
corelet dut (
`else
corelet #(.bw(bw), .psum_bw(psum_bw), .col(col), .row(row), .arch(arch), .macs(MACS)) dut (
`endif
    .clk(clk), .reset(reset),
    .load(load), .execute(execute), .l0_wr(l0_wr), .l0_rd(l0_rd),
    .ofifo_rd(ofifo_rd), .acc(acc), .relu(relu), .pmem_wsel(pmem_wsel),
`ifndef GATE
    .rq_ld(1'b0), .os_mode(1'b0), .drain(1'b0), .ififo_wr(1'b0), .ififo_rd(1'b0),
    .rq_out(),
`endif
    .xmem_q(xmem_q), .pmem_q(pmem_q), .pmem_d(pmem_d),
    .ofifo_valid(ofifo_valid), .sfp_out(sfp_out));

// ---------------- data ----------------
integer x [0:row-1][0:len_nij-1];             // activation x[ic][nij], 0..15
integer w [0:len_kij-1][0:col-1][0:row-1];    // weight w[kij][oc][ic], -7..7
integer p_kij [0:MAX_PASS-1];                 // pass list: kij and column window [c0, c1)
integer p_c0  [0:MAX_PASS-1];
integer p_c1  [0:MAX_PASS-1];
reg [col*psum_bw-1:0] pmem [0:MAX_PASS*len_nij-1];   // psums captured from pmem_d, per pass

integer seed, kij, oc, ic, n, t, o, p, npass, s, wd, nz, started, pops;
integer psum_error, out_error, fifo_error, ovf_error;
integer cycles, counting;
reg [col*psum_bw-1:0] exp_v, model;

always @ (posedge clk) if (counting) cycles = cycles + 1;

// weight of pass q, output channel c, input channel r (0 outside the pass's column window)
function integer wm (input integer q, input integer c, input integer r);
  begin
    wm = (c >= p_c0[q] && c < p_c1[q]) ? w[p_kij[q]][c][r] : 0;
  end
endfunction

function [row*bw-1:0] xword (input integer nij);
  integer r;
  begin
    for (r = 0; r < row; r = r + 1) xword[bw*r +: bw] = x[r][nij];
  end
endfunction

function [row*bw-1:0] wword (input integer q, input integer c);   // all ic of output channel c
  integer r;
  begin
    for (r = 0; r < row; r = r + 1) wword[bw*r +: bw] = wm(q, c, r);
  end
endfunction

function [col*psum_bw-1:0] psum_pass (input integer q, input integer nij);   // masked weights
  integer c, r, acc_s;
  begin
    for (c = 0; c < col; c = c + 1) begin
      acc_s = 0;
      for (r = 0; r < row; r = r + 1) acc_s = acc_s + wm(q, c, r) * x[r][nij];
      psum_pass[psum_bw*c +: psum_bw] = acc_s;
    end
  end
endfunction

function [col*psum_bw-1:0] psum_full (input integer k, input integer nij);   // unsplit weights
  integer c, r, acc_s;
  begin
    for (c = 0; c < col; c = c + 1) begin
      acc_s = 0;
      for (r = 0; r < row; r = r + 1) acc_s = acc_s + w[k][c][r] * x[r][nij];
      psum_full[psum_bw*c +: psum_bw] = acc_s;
    end
  end
endfunction

// every row of block k has <= MACS non-zeros within columns [c0, c0+width)
function fits (input integer k, input integer c0, input integer width);
  integer r, c, cnt;
  begin
    fits = 1;
    for (r = 0; r < row; r = r + 1) begin
      cnt = 0;
      for (c = c0; c < c0 + width; c = c + 1) if (w[k][c][r] != 0) cnt = cnt + 1;
      if (cnt > MACS) fits = 0;
    end
  end
endfunction

initial begin
  if ($test$plusargs("dump")) begin $dumpfile("corelet_sparse_tb.vcd"); $dumpvars(0, corelet_sparse_tb); end

  // ---- generate data ----
  seed = SEED;
  nz = 0;
  for (ic = 0; ic < row; ic = ic + 1)
    for (n = 0; n < len_nij; n = n + 1)
      if (n/6 == 0 || n/6 == 5 || n%6 == 0 || n%6 == 5)  x[ic][n] = 0;   // padding ring
      else if ({$random(seed)} % 100 < X_ZERO)           x[ic][n] = 0;
      else                                                 x[ic][n] = {$random(seed)} % 16;
  for (kij = 0; kij < len_kij; kij = kij + 1)
    for (oc = 0; oc < col; oc = oc + 1)
      for (ic = 0; ic < row; ic = ic + 1) begin
        if ({$random(seed)} % 100 < W_SPARSITY) w[kij][oc][ic] = 0;
        else                                     w[kij][oc][ic] = ({$random(seed)} % 15) - 7;
        if (w[kij][oc][ic] != 0) nz = nz + 1;
      end

  // ---- pass plan ----
  npass = 0;
  for (kij = 0; kij < len_kij; kij = kij + 1) begin
    if (arch != 2 || NO_SPLIT) begin
      p_kij[npass] = kij;  p_c0[npass] = 0;  p_c1[npass] = col;  npass = npass + 1;
    end
    else begin
      s = 0;
      while (s < col) begin
        wd = col - s;
        while (wd > MACS && !fits(kij, s, wd)) wd = wd - 1;   // width <= MACS always fits
        p_kij[npass] = kij;  p_c0[npass] = s;  p_c1[npass] = s + wd;  npass = npass + 1;
        s = s + wd;
      end
    end
  end
  $display("corelet_sparse_tb: arch=%0d MACS=%0d seed=%0d, %0d / %0d weights non-zero (target sparsity %0d%%), %0d passes for %0d kij",
           arch, MACS, SEED, nz, len_kij*col*row, W_SPARSITY, npass, len_kij);

  psum_error = 0; out_error = 0; fifo_error = 0; ovf_error = 0;
  cycles = 0; counting = 0;

  // ---- power-on reset ----
  @(negedge clk);
  repeat (10) @(negedge clk);

  counting = 1;
  for (p = 0; p < npass; p = p + 1) begin
    // reset re-arms the PE weight capture
    reset = 1;  repeat (10) @(negedge clk);
    reset = 0;  @(negedge clk);

    // Stage 2a: weights -> L0, one word per output channel
    for (t = 0; t < col; t = t + 1) begin
      xmem_q = wword(p, t);  l0_wr = 1;  @(negedge clk);
    end
    l0_wr = 0;  xmem_q = 0;  @(negedge clk);

    // Stage 2b: kernel load into the PEs (2*col cycles)
    for (t = 0; t < 2*col; t = t + 1) begin
      l0_rd = 1;  load = 1;  @(negedge clk);
    end
    l0_rd = 0;  load = 0;
    repeat (10) @(negedge clk);

`ifndef GATE
    if (dut.mac_array_instance.vusa_overflow !== 1'b0) begin
      $display("pass %0d (kij %0d, cols %0d..%0d): ERROR - VUSA overflow flag set", p, p_kij[p], p_c0[p], p_c1[p]-1);
      ovf_error = ovf_error + 1;
    end
`endif

    // Stage 3: activations -> L0
    for (t = 0; t < len_nij; t = t + 1) begin
      xmem_q = xword(t);  l0_wr = 1;  @(negedge clk);
    end
    l0_wr = 0;  xmem_q = 0;  @(negedge clk);

    // Stage 4 + 5: execute, popping the OFIFO from one cycle after the first ofifo_valid
    started = 0;  pops = 0;  t = 0;
    while (pops < len_nij && t < 200) begin
      if (t < len_nij) begin l0_rd = 1; execute = 1; end
      else             begin l0_rd = 0; execute = 0; end
      if (started) begin
        ofifo_rd = 1;  pmem_wsel = 0;
        #1;
        model = psum_pass(p, pops);
        pmem[p*len_nij + pops] = pmem_d;
        if (pmem_d !== model) begin
          if (psum_error < 10)
            $display("psum ERROR pass %0d (kij %0d) nij %0d\n  got   : %h\n  expect: %h", p, p_kij[p], pops, pmem_d, model);
          psum_error = psum_error + 1;
        end
        pops = pops + 1;
      end
      else begin
        ofifo_rd = 0;
        #1;
      end
      if (ofifo_valid === 1'b1) started = 1;
      t = t + 1;
      @(negedge clk);
    end
    ofifo_rd = 0;  l0_rd = 0;  execute = 0;
    if (pops < len_nij) begin
      $display("pass %0d: ERROR - only %0d of %0d psum rows came out of the OFIFO", p, pops, len_nij);
      fifo_error = fifo_error + 1;
    end
    @(negedge clk);
    if (ofifo_valid !== 1'b0) begin
      $display("pass %0d: ERROR - OFIFO not empty after %0d reads", p, len_nij);
      fifo_error = fifo_error + 1;
    end
  end
  counting = 0;

  // Stage 6 + 7: accumulate every pass per output pixel, ReLU; golden uses the full weights
  for (o = 0; o < len_onij; o = o + 1) begin
    reset = 1;  @(negedge clk);
    reset = 0;  @(negedge clk);
    for (p = 0; p < npass; p = p + 1) begin
      n = (o/4 + p_kij[p]/3) * 6 + (o%4 + p_kij[p]%3);
      pmem_q = pmem[p*len_nij + n];
      acc = 1;  @(negedge clk);
    end
    acc = 0;  pmem_q = 0;  relu = 1;  @(negedge clk);
    relu = 0;
    exp_v = 0;
    for (kij = 0; kij < len_kij; kij = kij + 1) begin
      n = (o/4 + kij/3) * 6 + (o%4 + kij%3);
      model = psum_full(kij, n);
      for (oc = 0; oc < col; oc = oc + 1)
        exp_v[psum_bw*oc +: psum_bw] = exp_v[psum_bw*oc +: psum_bw] + model[psum_bw*oc +: psum_bw];
    end
    for (oc = 0; oc < col; oc = oc + 1)
      if (exp_v[psum_bw*oc + psum_bw-1]) exp_v[psum_bw*oc +: psum_bw] = 0;   // ReLU
    #1;
    if (sfp_out !== exp_v) begin
      $display("output %0d ERROR\n  got   : %h\n  expect: %h", o, sfp_out, exp_v);
      out_error = out_error + 1;
    end
    pmem_wsel = 1;  @(negedge clk);   // store-back cycle (pmem_d = sfp_out), as in core_tb
    pmem_wsel = 0;
  end

  repeat (10) @(negedge clk);
  $display("################ corelet_sparse_tb summary (arch=%0d) ################", arch);
  $display("  passes            : %0d (dense needs %0d), array cycles %0d", npass, len_kij, cycles);
  $display("  psum mismatches   : %0d / %0d", psum_error, npass*len_nij);
  $display("  output mismatches : %0d / %0d", out_error, len_onij);
  $display("  OFIFO errors      : %0d", fifo_error);
  $display("  overflow errors   : %0d", ovf_error);
  if (psum_error + out_error + fifo_error + ovf_error == 0) $display("  PASS");
  else                                                     $display("  FAIL");
  $finish;
end

endmodule
