// Created by prof. Mingu Kang @VVIP Lab in UCSD ECE department
// Please do not spread this code without permission
//
// Base WS testbench for core.v. Run from a folder with activation_tile0.txt,
// weight_itile0_otile0_kij0..8.txt, psum.txt and out.txt. +dump writes core_tb.vcd.
// Controls change on the falling edge and are registered once (*_q), so SRAM data arrives
// two edges after the address: l0_wr and acc trail their reads by one cycle.
`timescale 1ns/1ps

module core_tb;

parameter bw = 4;
parameter psum_bw = 16;
parameter col = 8;
parameter row = 8;
parameter len_kij = 9;
parameter len_nij = 36;            // 6x6 padded input
parameter len_onij = 16;           // 4x4 output
parameter w_base = 1024;           // XMEM address of the current kij's weights
parameter out_base = 512;          // PMEM address of the outputs
parameter arch = 1;                // 0 dense, 1 zero-weight gating

reg clk = 0, reset = 1;

reg [bw*row-1:0] D_xmem = 0, D_xmem_q = 0;
reg CEN_xmem = 1, WEN_xmem = 1, CEN_xmem_q = 1, WEN_xmem_q = 1;
reg [10:0] A_xmem = 0, A_xmem_q = 0;
reg CEN_pmem = 1, WEN_pmem = 1, CEN_pmem_q = 1, WEN_pmem_q = 1;
reg [10:0] A_pmem = 0, A_pmem_q = 0;
reg ofifo_rd = 0, l0_rd = 0, l0_wr = 0, execute = 0, load = 0;
reg ofifo_rd_q = 0, l0_rd_q = 0, l0_wr_q = 0, execute_q = 0, load_q = 0;
reg acc = 0, relu = 0, pmem_wsel = 0;
reg acc_q = 0, relu_q = 0, pmem_wsel_q = 0;

always @ (posedge clk) begin
  D_xmem_q <= D_xmem;  CEN_xmem_q <= CEN_xmem;  WEN_xmem_q <= WEN_xmem;  A_xmem_q <= A_xmem;
  CEN_pmem_q <= CEN_pmem;  WEN_pmem_q <= WEN_pmem;  A_pmem_q <= A_pmem;
  ofifo_rd_q <= ofifo_rd;  l0_rd_q <= l0_rd;  l0_wr_q <= l0_wr;  execute_q <= execute;  load_q <= load;
  acc_q <= acc;  relu_q <= relu;  pmem_wsel_q <= pmem_wsel;
end

// OS and IFIFO bits stay 0
wire [37:0] inst_q = {2'b00, pmem_wsel_q, relu_q, acc_q, CEN_pmem_q, WEN_pmem_q, A_pmem_q,
                      CEN_xmem_q, WEN_xmem_q, A_xmem_q, ofifo_rd_q, 2'b00,
                      l0_rd_q, l0_wr_q, execute_q, load_q};
wire ofifo_valid;
wire [col*psum_bw-1:0] sfp_out;

core #(.bw(bw), .col(col), .row(row), .arch(arch)) core_instance (
  .clk(clk), .inst(inst_q), .inst_x(2'b00), .ofifo_valid(ofifo_valid),
  .D_xmem(D_xmem_q), .sfp_out(sfp_out), .reset(reset));

// counters
integer cyc = 0, exec_cyc = 0, load_cyc = 0, xmem_rd = 0, xmem_wr = 0, pmem_rd = 0, pmem_wr = 0;
always @ (posedge clk) begin
  cyc = cyc + 1;
  if (execute_q) exec_cyc = exec_cyc + 1;
  if (load_q)    load_cyc = load_cyc + 1;
  if (!CEN_xmem_q) begin if (WEN_xmem_q) xmem_rd = xmem_rd + 1; else xmem_wr = xmem_wr + 1; end
  if (!CEN_pmem_q) begin if (WEN_pmem_q) pmem_rd = pmem_rd + 1; else pmem_wr = pmem_wr + 1; end
end

// OFIFO: every pop must find a complete row, and it must never fill up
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
end

task lo; begin #0.5 clk = 1'b0; end endtask
task hi; begin #0.5 clk = 1'b1; end endtask
task idle; input integer n; integer q; begin for (q=0; q<n; q=q+1) begin lo; hi; end end endtask
task pulse_reset; begin lo; reset = 1; hi; idle(10); lo; reset = 0; hi; idle(1); end endtask

task open_stim; output integer fd; input [8*40:1] name; reg [8*64:1] s; integer r; begin
  fd = $fopen(name, "r");
  if (fd == 0) begin $display("ERROR: %0s not found (run from the stimulus folder)", name); $finish; end
  r = $fscanf(fd, "%s", s); r = $fscanf(fd, "%s", s); r = $fscanf(fd, "%s", s);   // 3 header lines
end endtask

integer fd, r, t, i, j, kij, started, pops;
integer psum_error = 0, out_error = 0, rb_error = 0, error;
integer t_start, t_compute0, t_compute1, t_post1, x_rd_c0, x_rd_c1, p_wr_c1;
reg [8*40:1] w_name;
reg [psum_bw*col-1:0] answer;
reg [psum_bw*col-1:0] out_answer [0:len_onij-1];

initial begin
  if ($test$plusargs("dump")) begin $dumpfile("core_tb.vcd"); $dumpvars(0, core_tb); end

  pulse_reset;
  t_start = cyc;

  // 1: activations -> XMEM[0..35]
  open_stim(fd, "activation_tile0.txt");
  for (t=0; t<len_nij; t=t+1) begin
    lo; r = $fscanf(fd, "%32b", D_xmem); CEN_xmem = 0; WEN_xmem = 0; A_xmem = t; hi;
  end
  lo; CEN_xmem = 1; WEN_xmem = 1; A_xmem = 0; hi;
  $fclose(fd);

  t_compute0 = cyc;  x_rd_c0 = xmem_rd;
  for (kij=0; kij<len_kij; kij=kij+1) begin
    pulse_reset;

    // 1: this kij's weights -> XMEM[1024..1031]
    $sformat(w_name, "weight_itile0_otile0_kij%0d.txt", kij);
    open_stim(fd, w_name);
    for (t=0; t<col; t=t+1) begin
      lo; r = $fscanf(fd, "%32b", D_xmem); CEN_xmem = 0; WEN_xmem = 0; A_xmem = w_base + t; hi;
    end
    lo; CEN_xmem = 1; WEN_xmem = 1; A_xmem = 0; hi;
    $fclose(fd);

    // 2: weights XMEM -> L0
    for (t=0; t<col+1; t=t+1) begin
      lo; CEN_xmem = (t == col); WEN_xmem = 1; A_xmem = w_base + t; l0_wr = (t > 0); hi;
    end
    lo; l0_wr = 0; CEN_xmem = 1; A_xmem = 0; hi;

    // 2: L0 -> PEs; with the one-cycle bubble per PE a row needs 2*col-1 cycles
    for (t=0; t<2*col; t=t+1) begin lo; l0_rd = 1; load = 1; hi; end
    lo; load = 0; l0_rd = 0; hi;
    idle(10);

    // 3: activations XMEM -> L0
    for (t=0; t<len_nij+1; t=t+1) begin
      lo; CEN_xmem = (t == len_nij); WEN_xmem = 1; A_xmem = t; l0_wr = (t > 0); hi;
    end
    lo; l0_wr = 0; CEN_xmem = 1; A_xmem = 0; hi;

    // 4 + 5: execute, popping the OFIFO into PMEM[kij*36 + nij] from the first ofifo_valid
    started = 0;  pops = 0;  t = 0;
    while (pops < len_nij) begin
      lo;
        l0_rd = (t < len_nij);  execute = (t < len_nij);
        if (ofifo_valid === 1'b1) started = 1;
        if (started) begin
          ofifo_rd = 1; pmem_wsel = 0; CEN_pmem = 0; WEN_pmem = 0; A_pmem = kij*len_nij + pops;
          pops = pops + 1;
        end
        t = t + 1;
      hi;
    end
    lo; ofifo_rd = 0; CEN_pmem = 1; WEN_pmem = 1; A_pmem = 0; hi;
    idle(1);
    if (ofifo_valid !== 1'b0) begin
      $display("kij %0d: ERROR - OFIFO still holds data after %0d reads", kij, len_nij);
      fifo_error = fifo_error + 1;
    end
    $display("kij %0d done", kij);
  end
  t_compute1 = cyc;  x_rd_c1 = xmem_rd;  p_wr_c1 = pmem_wr;

  // check the 324 psums in PMEM
  open_stim(fd, "psum.txt");
  for (t=0; t<len_kij*len_nij; t=t+1) begin
    r = $fscanf(fd, "%128b", answer);
    if (core_instance.g_pmem.pmem_instance.memory[t] !== answer) begin
      if (psum_error < 10) begin
        $display("psum ERROR at PMEM[%0d] (kij %0d, nij %0d)", t, t/len_nij, t%len_nij);
        $display("  pmem  : %128b", core_instance.g_pmem.pmem_instance.memory[t]);
        $display("  answer: %128b", answer);
      end
      psum_error = psum_error + 1;
    end
  end
  $fclose(fd);
  $display("############ Stage 5 check: %0d / %0d psum vectors mismatched #############", psum_error, len_kij*len_nij);

  // 6 + 7: per output pixel, add its 9 psums, ReLU, store to PMEM[512 + o]
  open_stim(fd, "out.txt");
  for (i=0; i<len_onij; i=i+1) begin
    r = $fscanf(fd, "%128b", out_answer[i]);
    lo; reset = 1; hi;                     // clear the SFP accumulators
    lo; reset = 0; hi;
    for (j=0; j<len_kij+1; j=j+1) begin    // tap j of pixel (oy, ox) is psum nij = (oy+ky)*6 + (ox+kx)
      lo;
        CEN_pmem = (j == len_kij);  WEN_pmem = 1;
        A_pmem = j*len_nij + (i/4 + j/3)*6 + (i%4 + j%3);
        acc = (j > 0);
      hi;
    end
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

  $display("################ Performance (weight stationary) ################");
  $display("  total cycles (after initial reset)    : %0d", cyc - t_start);
  $display("  compute phase (array + OFIFO -> PMEM) : %0d cycles", t_compute1 - t_compute0);
  $display("  post-processing (SFP acc/ReLU/store)  : %0d cycles", t_post1 - t_compute1);
  $display("  execute cycles / kernel-load cycles   : %0d / %0d", exec_cyc, load_cyc);
  $display("  XMEM reads in compute phase           : %0d", x_rd_c1 - x_rd_c0);
  $display("  XMEM reads / writes (total)           : %0d / %0d", xmem_rd, xmem_wr);
  $display("  PMEM writes in compute phase          : %0d", p_wr_c1);
  $display("  PMEM reads / writes (total)           : %0d / %0d", pmem_rd, pmem_wr);

  error = psum_error + out_error + rb_error + fifo_error;
  $display("################ Summary ################");
  $display("  stage 5 psum mismatches   : %0d / %0d", psum_error, len_kij*len_nij);
  $display("  output mismatches (ReLU)  : %0d / %0d", out_error, len_onij);
  $display("  PMEM read-back mismatches : %0d / %0d", rb_error, len_onij);
  $display("  OFIFO errors              : %0d", fifo_error);
  if (error == 0) $display("############ No error detected ##############");
  else            $display("############ %0d error(s) detected ##############", error);
  idle(10);
  // dump what the RTL stored, for the RTL-vs-PyTorch cell (10c) in the Part 1 notebook
  $writememh("rtl_psum.txt", core_instance.g_pmem.pmem_instance.memory, 0, len_kij*len_nij-1);  // kij*36 + nij
  $writememh("rtl_out.txt",  core_instance.g_pmem.pmem_instance.memory, out_base, out_base+len_onij-1);  // ReLU outputs
  #10 $finish;
end

endmodule
