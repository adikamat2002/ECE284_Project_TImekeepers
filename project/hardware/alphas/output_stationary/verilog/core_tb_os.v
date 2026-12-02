// OS testbench for core.v (os_alpha = 1). Needs os_activation.txt, os_weight.txt and out_raw.txt
// (hardware/python/gen_os_stim.py) plus out.txt. +dump writes core_tb_os.vcd.
// PE(r, c) accumulates output o = tile*8 + 7 - r of channel c over 72 (kij, ic) steps; 2 tiles.
`timescale 1ns/1ps

module core_tb_os;

parameter bw = 4;
parameter psum_bw = 16;
parameter col = 8;
parameter row = 8;
parameter len_kij = 9;
parameter len_ic = 8;
parameter len_onij = 16;
parameter n_tile = len_onij / row;   // 2
parameter len_red = len_kij*len_ic;  // 72 reduction steps per output
parameter w_base = 1024;             // XMEM address of the OS weights
parameter out_base = 512;            // PMEM address of the outputs

reg clk = 0, reset = 1;

reg [bw*row-1:0] D_xmem = 0, D_xmem_q = 0;
reg CEN_xmem = 1, WEN_xmem = 1, CEN_xmem_q = 1, WEN_xmem_q = 1;
reg [10:0] A_xmem = 0, A_xmem_q = 0;
reg CEN_pmem = 1, WEN_pmem = 1, CEN_pmem_q = 1, WEN_pmem_q = 1;
reg [10:0] A_pmem = 0, A_pmem_q = 0;
reg ofifo_rd = 0, ififo_wr = 0, ififo_rd = 0, l0_rd = 0, l0_wr = 0, execute = 0;
reg ofifo_rd_q = 0, ififo_wr_q = 0, ififo_rd_q = 0, l0_rd_q = 0, l0_wr_q = 0, execute_q = 0;
reg acc = 0, relu = 0, pmem_wsel = 0, drain = 0;
reg acc_q = 0, relu_q = 0, pmem_wsel_q = 0, drain_q = 0, os_mode_q = 0;

always @ (posedge clk) begin
  D_xmem_q <= D_xmem;  CEN_xmem_q <= CEN_xmem;  WEN_xmem_q <= WEN_xmem;  A_xmem_q <= A_xmem;
  CEN_pmem_q <= CEN_pmem;  WEN_pmem_q <= WEN_pmem;  A_pmem_q <= A_pmem;
  ofifo_rd_q <= ofifo_rd;  ififo_wr_q <= ififo_wr;  ififo_rd_q <= ififo_rd;
  l0_rd_q <= l0_rd;  l0_wr_q <= l0_wr;  execute_q <= execute;
  acc_q <= acc;  relu_q <= relu;  pmem_wsel_q <= pmem_wsel;  drain_q <= drain;  os_mode_q <= 1'b1;
end

// load (inst[0]) is never used in OS
wire [37:0] inst_q = {drain_q, os_mode_q, pmem_wsel_q, relu_q, acc_q, CEN_pmem_q, WEN_pmem_q, A_pmem_q,
                      CEN_xmem_q, WEN_xmem_q, A_xmem_q, ofifo_rd_q, ififo_wr_q, ififo_rd_q,
                      l0_rd_q, l0_wr_q, execute_q, 1'b0};
wire ofifo_valid;
wire [col*psum_bw-1:0] sfp_out;

core #(.bw(bw), .col(col), .row(row), .os_alpha(1)) core_instance (
  .clk(clk), .inst(inst_q), .inst_x(2'b00), .ofifo_valid(ofifo_valid),
  .D_xmem(D_xmem_q), .sfp_out(sfp_out), .reset(reset));

// counters
integer cyc = 0, exec_cyc = 0, xmem_rd = 0, xmem_wr = 0, pmem_rd = 0, pmem_wr = 0;
always @ (posedge clk) begin
  cyc = cyc + 1;
  if (execute_q) exec_cyc = exec_cyc + 1;
  if (!CEN_xmem_q) begin if (WEN_xmem_q) xmem_rd = xmem_rd + 1; else xmem_wr = xmem_wr + 1; end
  if (!CEN_pmem_q) begin if (WEN_pmem_q) pmem_rd = pmem_rd + 1; else pmem_wr = pmem_wr + 1; end
end

// OFIFO and IFIFO: no pop without data, never full
integer fifo_error = 0;
always @ (posedge clk) begin
  if (!reset && ofifo_rd_q && ofifo_valid !== 1'b1) begin
    $display("ERROR: OFIFO popped while no complete row was valid (t=%0t)", $time);
    fifo_error = fifo_error + 1;
  end
  if (!reset && core_instance.corelet_instance.ofifo_full) begin
    $display("ERROR: OFIFO full (t=%0t)", $time);
    fifo_error = fifo_error + 1;
  end
  if (!reset && core_instance.corelet_instance.ififo_full) begin
    $display("ERROR: IFIFO full (t=%0t)", $time);
    fifo_error = fifo_error + 1;
  end
  if (!reset && |(core_instance.corelet_instance.g_ififo.ififo_instance.rd_en &
                  core_instance.corelet_instance.g_ififo.ififo_instance.empty)) begin
    $display("ERROR: IFIFO column read while empty (t=%0t)", $time);
    fifo_error = fifo_error + 1;
  end
end

task lo; begin #0.5 clk = 1'b0; end endtask
task hi; begin #0.5 clk = 1'b1; end endtask
task idle; input integer n; integer q; begin for (q=0; q<n; q=q+1) begin lo; hi; end end endtask
task pulse_reset; begin lo; reset = 1; hi; idle(10); lo; reset = 0; hi; idle(1); end endtask

task open_stim; output integer fd; input [8*40:1] name; reg [8*64:1] s; integer r; begin
  fd = $fopen(name, "r");
  if (fd == 0) begin $display("ERROR: %0s not found (run gen_os_stim.py on the stimulus folder)", name); $finish; end
  r = $fscanf(fd, "%s", s); r = $fscanf(fd, "%s", s); r = $fscanf(fd, "%s", s);   // 3 header lines
end endtask

integer fd, r, t, i, kij, tile;
integer raw_error = 0, out_error = 0, rb_error = 0, error;
integer t_start, t_compute0, t_compute1, t_post1, x_rd_c0, x_rd_c1, p_wr_c1;
reg [psum_bw*col-1:0] answer;
reg [psum_bw*col-1:0] out_answer [0:len_onij-1];

initial begin
  if ($test$plusargs("dump")) begin $dumpfile("core_tb_os.vcd"); $dumpvars(0, core_tb_os); end

  pulse_reset;
  t_start = cyc;

  // 1: activations -> XMEM[tile*72 + kij*8 + ic], weights -> XMEM[1024 + kij*8 + ic]
  open_stim(fd, "os_activation.txt");
  for (t=0; t<n_tile*len_red; t=t+1) begin
    lo; r = $fscanf(fd, "%32b", D_xmem); CEN_xmem = 0; WEN_xmem = 0; A_xmem = t; hi;
  end
  $fclose(fd);
  open_stim(fd, "os_weight.txt");
  for (t=0; t<len_red; t=t+1) begin
    lo; r = $fscanf(fd, "%32b", D_xmem); CEN_xmem = 0; WEN_xmem = 0; A_xmem = w_base + t; hi;
  end
  $fclose(fd);
  lo; CEN_xmem = 1; WEN_xmem = 1; A_xmem = 0; hi;

  t_compute0 = cyc;  x_rd_c0 = xmem_rd;
  for (tile=0; tile<n_tile; tile=tile+1) begin
    pulse_reset;                           // clears the PE accumulators and the FIFOs

    for (kij=0; kij<len_kij; kij=kij+1) begin
      // 2: 8 weight words -> IFIFO, then 8 activation words -> L0 (each write a cycle after its read)
      for (t=0; t<2*len_ic+1; t=t+1) begin
        lo;
          CEN_xmem = (t == 2*len_ic);  WEN_xmem = 1;
          A_xmem = (t < len_ic) ? w_base + kij*len_ic + t : tile*len_red + kij*len_ic + (t-len_ic);
          ififo_wr = (t >= 1 && t <= len_ic);
          l0_wr    = (t >= len_ic+1);
        hi;
      end
      lo; ififo_wr = 0; l0_wr = 0; CEN_xmem = 1; A_xmem = 0; hi;

      // 2: execute, reading L0 (west) and IFIFO (north) together
      for (t=0; t<len_ic; t=t+1) begin lo; l0_rd = 1; ififo_rd = 1; execute = 1; hi; end
      lo; l0_rd = 0; ififo_rd = 0; execute = 0; hi;
    end

    idle(row+col+4);                       // let the last operands reach the bottom-right PE

    // 3: drain, one row per cycle; the bottom row (pixel tile*8 + 0) comes out first
    for (t=0; t<row; t=t+1) begin lo; drain = 1; hi; end
    lo; drain = 0; hi;
    idle(2);

    // 4: OFIFO -> PMEM[tile*8 + t]
    if (ofifo_valid !== 1'b1) begin
      $display("tile %0d: ERROR - OFIFO has no valid output vector after the drain", tile);
      fifo_error = fifo_error + 1;
    end
    for (t=0; t<row; t=t+1) begin
      lo; ofifo_rd = 1; pmem_wsel = 0; CEN_pmem = 0; WEN_pmem = 0; A_pmem = tile*row + t; hi;
    end
    lo; ofifo_rd = 0; CEN_pmem = 1; WEN_pmem = 1; A_pmem = 0; hi;
    idle(1);
    if (ofifo_valid !== 1'b0) begin
      $display("tile %0d: ERROR - OFIFO still holds data after %0d reads", tile, row);
      fifo_error = fifo_error + 1;
    end
    $display("tile %0d done", tile);
  end
  t_compute1 = cyc;  x_rd_c1 = xmem_rd;  p_wr_c1 = pmem_wr;

  // check the 16 sums before ReLU
  open_stim(fd, "out_raw.txt");
  for (t=0; t<len_onij; t=t+1) begin
    r = $fscanf(fd, "%128b", answer);
    if (core_instance.g_pmem.pmem_instance.memory[t] !== answer) begin
      $display("pre-ReLU ERROR at PMEM[%0d]", t);
      $display("  pmem  : %128b", core_instance.g_pmem.pmem_instance.memory[t]);
      $display("  answer: %128b", answer);
      raw_error = raw_error + 1;
    end
  end
  $fclose(fd);
  $display("############ Stage 4 check: %0d / %0d pre-ReLU vectors mismatched #############", raw_error, len_onij);

  // 5: the array already made the full sums, so the SFP adds one word per output, then ReLU
  open_stim(fd, "out.txt");
  for (i=0; i<len_onij; i=i+1) begin
    r = $fscanf(fd, "%128b", out_answer[i]);
    lo; reset = 1; hi;
    lo; reset = 0; hi;
    lo; CEN_pmem = 0; WEN_pmem = 1; A_pmem = i; hi;
    lo; CEN_pmem = 1; acc = 1; hi;
    lo; acc = 0; relu = 1; hi;
    lo; relu = 0; pmem_wsel = 1; CEN_pmem = 0; WEN_pmem = 0; A_pmem = out_base + i; hi;
    lo; pmem_wsel = 0; CEN_pmem = 1; WEN_pmem = 1; A_pmem = 0; hi;
    if (sfp_out == out_answer[i])
      $display("%2d-th output featuremap Data matched! :D", i);
    else begin
      $display("%2d-th output featuremap Data ERROR!!", i);
      $display("sfpout: %128b", sfp_out);
      $display("answer: %128b", out_answer[i]);
      out_error = out_error + 1;
    end
  end
  $fclose(fd);
  t_post1 = cyc;

  // read the stored outputs back through the PMEM port (Q holds the word of iteration i-2)
  for (i=0; i<len_onij+2; i=i+1) begin
    lo; CEN_pmem = (i >= len_onij); WEN_pmem = 1; A_pmem = out_base + i; hi;
    if (i > 1 && core_instance.pmem_q !== out_answer[i-2]) begin
      $display("PMEM read-back ERROR at address %0d", out_base + i - 2);
      rb_error = rb_error + 1;
    end
  end
  idle(1);
  $display("############ PMEM read-back of stored outputs: %0d / %0d mismatched #############", rb_error, len_onij);

  $display("################ Performance (output stationary) ################");
  $display("  total cycles (after initial reset)    : %0d", cyc - t_start);
  $display("  compute phase (array + OFIFO -> PMEM) : %0d cycles", t_compute1 - t_compute0);
  $display("  post-processing (SFP acc/ReLU/store)  : %0d cycles", t_post1 - t_compute1);
  $display("  execute cycles / kernel-load cycles   : %0d / 0", exec_cyc);
  $display("  XMEM reads in compute phase           : %0d", x_rd_c1 - x_rd_c0);
  $display("  XMEM reads / writes (total)           : %0d / %0d", xmem_rd, xmem_wr);
  $display("  PMEM writes in compute phase          : %0d", p_wr_c1);
  $display("  PMEM reads / writes (total)           : %0d / %0d", pmem_rd, pmem_wr);

  error = raw_error + out_error + rb_error + fifo_error;
  $display("################ Summary (output stationary) ################");
  $display("  pre-ReLU mismatches       : %0d / %0d", raw_error, len_onij);
  $display("  output mismatches (ReLU)  : %0d / %0d", out_error, len_onij);
  $display("  PMEM read-back mismatches : %0d / %0d", rb_error, len_onij);
  $display("  FIFO errors               : %0d", fifo_error);
  if (error == 0) $display("############ No error detected ##############");
  else            $display("############ %0d error(s) detected ##############", error);
  idle(10);
  #10 $finish;
end

endmodule
