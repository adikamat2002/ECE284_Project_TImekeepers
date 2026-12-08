// Part 2 testbench for core_part2.v. Run from hardware/sim_part2 (part2.py gen).
// 16 tiles of 4x4 outputs; per (tile, kij) W_kij is loaded once and reused by every pass.
// One simulation runs both methods on the same hardware, one after the other:
//   conv_mode 0 (differential): X0_high, X0_low, dX1, dX2, dX3
//   conv_mode 1 (conventional): X0_high, X0_low, ..., X3_high, X3_low
// Psums go to PMEM[(p*9 + kij)*36 + nij]; the SFP builds Y0 = 16*high + low and Yi = Y0 + dXi
// into YMEM[f*256 + g]. The YMEM read-back is written to y_hw_{diff|conv}.txt.
`timescale 1ns/1ps

module core_tb_part2;

parameter bw = 4;
parameter psum_bw = 16;
parameter y_bw = 20;
parameter col = 8;
parameter row = 8;
parameter len_kij = 9;
parameter len_nij = 36;
parameter len_onij = 16;
parameter n_tile = 16;            // 4x4 grid of 4x4 output tiles
parameter img = 16;               // output map side
localparam wbase  = 1024;         // XMEM address of the current kij's weights

integer conv_mode;                // 0: differential (5 passes), 1: conventional (8 passes)
integer n_pass;
integer run, err_total;
integer passes_m [0:1], cycles_m [0:1];

reg clk = 0;
reg reset = 1;

wire [51:0] inst_q;

reg [bw*row-1:0] D_xmem_q = 0;
reg CEN_xmem = 1, WEN_xmem = 1;   reg [10:0] A_xmem = 0;
reg CEN_xmem_q = 1, WEN_xmem_q = 1; reg [10:0] A_xmem_q = 0;
reg CEN_pmem = 1, WEN_pmem = 1;   reg [11:0] A_pmem = 0;
reg CEN_pmem_q = 1, WEN_pmem_q = 1; reg [11:0] A_pmem_q = 0;
reg CEN_ymem = 1, WEN_ymem = 1;   reg [9:0]  A_ymem = 0;
reg CEN_ymem_q = 1, WEN_ymem_q = 1; reg [9:0] A_ymem_q = 0;
reg ofifo_rd = 0, ofifo_rd_q = 0;
reg l0_rd = 0, l0_rd_q = 0, l0_wr = 0, l0_wr_q = 0;
reg execute = 0, execute_q = 0, load = 0, load_q = 0;
reg acc = 0, acc_q = 0, sh4 = 0, sh4_q = 0, acc_ld = 0, acc_ld_q = 0, relu = 0, relu_q = 0;
reg act_signed = 0, act_signed_q = 0;

reg [bw*row-1:0] D_xmem;
reg [psum_bw*col-1:0] psum_answer;
reg [y_bw*col-1:0] y_exp [0:4*img*img-1];
reg [y_bw*col-1:0] answer;
reg [8*40:1] fname;
reg [8*8:1] mname;

wire ofifo_valid;
wire [col*y_bw-1:0] sfp_out;

integer f_in, scan, cap, f_dump;
integer t, i, j, p, kij, tile, ty, tx, o, oy, ox, g, fr, started, pops;
integer err_y, err_psum, err_rb, err_fifo, error, psum_checked;
integer cycles, passes, exec_cycles, wloads, xmem_wr, xmem_rd, pmem_wr, pmem_rd, ymem_wr, ymem_rd;

assign inst_q[51]    = A_pmem_q[11];
assign inst_q[50:41] = A_ymem_q;
assign inst_q[40]    = WEN_ymem_q;
assign inst_q[39]    = CEN_ymem_q;
assign inst_q[38]    = acc_ld_q;
assign inst_q[37]    = sh4_q;
assign inst_q[36]    = act_signed_q;
assign inst_q[35]    = 1'b0;
assign inst_q[34]    = relu_q;
assign inst_q[33]    = acc_q;
assign inst_q[32]    = CEN_pmem_q;
assign inst_q[31]    = WEN_pmem_q;
assign inst_q[30:20] = A_pmem_q[10:0];
assign inst_q[19]    = CEN_xmem_q;
assign inst_q[18]    = WEN_xmem_q;
assign inst_q[17:7]  = A_xmem_q;
assign inst_q[6]     = ofifo_rd_q;
assign inst_q[5:4]   = 2'b00;
assign inst_q[3]     = l0_rd_q;
assign inst_q[2]     = l0_wr_q;
assign inst_q[1]     = execute_q;
assign inst_q[0]     = load_q;

core_part2 #(.bw(bw), .psum_bw(psum_bw), .y_bw(y_bw), .col(col), .row(row)) core_instance (
    .clk(clk), .inst(inst_q), .ofifo_valid(ofifo_valid),
    .D_xmem(D_xmem_q), .sfp_out(sfp_out), .reset(reset));

// plane file name of pass p
task plane_name;
  input integer pp;
  begin
    if (conv_mode == 0)
      case (pp) 0: mname = "x0h"; 1: mname = "x0l"; 2: mname = "d1"; 3: mname = "d2"; default: mname = "d3"; endcase
    else
      case (pp) 0: mname = "x0h"; 1: mname = "x0l"; 2: mname = "x1h"; 3: mname = "x1l";
                4: mname = "x2h"; 5: mname = "x2l"; 6: mname = "x3h"; default: mname = "x3l"; endcase
  end
endtask

task tick;   // one clock cycle
  begin
    #0.5 clk = 1'b0;
    #0.5 clk = 1'b1;
  end
endtask

task do_reset;   // the SRAMs keep their contents
  begin
    #0.5 clk = 1'b0; reset = 1;
    #0.5 clk = 1'b1;
    for (i=0; i<10; i=i+1) tick;
    #0.5 clk = 1'b0; reset = 0;
    #0.5 clk = 1'b1;
    tick;
  end
endtask

// SFP: accumulate the 9 psums of local output pixel (oy,ox) from pass pa (with << 4 if sh_a) and,
// if pb >= 0, the 9 psums of pass pb (no shift). PMEM Q arrives one cycle after the address,
// so acc (and sh4) trail the reads by one cycle.
task sfp_sum2;
  input integer pa, sh_a, pb;
  integer nr;
  begin
    nr = (pb >= 0) ? 2*len_kij : len_kij;
    for (j=0; j<nr+1; j=j+1) begin
      #0.5 clk = 1'b0;
        if (j < nr) begin
          kij = j % len_kij;
          CEN_pmem = 0; WEN_pmem = 1;
          A_pmem = (((j < len_kij) ? pa : pb)*len_kij + kij)*len_nij + (oy + kij/3)*6 + (ox + kij%3);
        end
        else begin CEN_pmem = 1; WEN_pmem = 1; end
        if (j > 0) begin acc = 1; sh4 = (j-1 < len_kij) ? sh_a : 0; end
      #0.5 clk = 1'b1;
    end
    #0.5 clk = 1'b0; acc = 0; sh4 = 0;
    #0.5 clk = 1'b1;
  end
endtask

// store sfp_out to YMEM[addr] and compare it with the expected word
task y_store;
  input integer addr;
  begin
    #0.5 clk = 1'b0; CEN_ymem = 0; WEN_ymem = 0; A_ymem = addr;
    #0.5 clk = 1'b1;
    #0.5 clk = 1'b0; CEN_ymem = 1; WEN_ymem = 1; A_ymem = 0;
    #0.5 clk = 1'b1;
    if (sfp_out !== y_exp[addr]) begin
      if (err_y < 10) begin
        $display("Y ERROR: frame %0d pixel %0d (tile %0d)", addr/256, addr%256, tile);
        $display("  sfp_out: %160b", sfp_out);
        $display("  answer : %160b", y_exp[addr]);
      end
      err_y = err_y + 1;
    end
  end
endtask

initial begin
  D_xmem = 0;
  err_total = 0;
  cycles = 0;

  if ($test$plusargs("dump")) begin
    $dumpfile("core_tb_part2.vcd");
    $dumpvars(0, core_tb_part2);
  end

  for (run=0; run<2; run=run+1) begin
  if (run > 0) #0.25;   // let the counters finish the last clock edge before clearing them
  conv_mode = run;
  n_pass = conv_mode ? 8 : 5;
  err_y = 0; err_psum = 0; err_rb = 0; err_fifo = 0; psum_checked = 0;
  cycles = 0; passes = 0; exec_cycles = 0; wloads = 0;
  xmem_wr = 0; xmem_rd = 0; pmem_wr = 0; pmem_rd = 0; ymem_wr = 0; ymem_rd = 0;

  // expected outputs of this mode
  fname = conv_mode ? "y_ref.txt" : "y_diff.txt";
  f_in = $fopen(fname, "r");
  if (f_in == 0) begin $display("ERROR: %0s not found (run from hardware/sim_part2)", fname); $finish; end
  for (i=0; i<3; i=i+1) scan = $fscanf(f_in, "%s", answer);
  for (i=0; i<4*img*img; i=i+1) scan = $fscanf(f_in, "%160b", y_exp[i]);
  $fclose(f_in);

  do_reset;

  for (tile=0; tile<n_tile; tile=tile+1) begin
    ty = tile / 4;  tx = tile % 4;

    /////// Stage 1a: the tile's activation planes -> XMEM[p*36 + nij] (DRAM -> XMEM) ///////
    for (p=0; p<n_pass; p=p+1) begin
      plane_name(p);
      $sformat(fname, "act_t%0d_%0s.txt", tile, mname);
      f_in = $fopen(fname, "r");
      if (f_in == 0) begin $display("ERROR: %0s not found", fname); $finish; end
      for (i=0; i<3; i=i+1) scan = $fscanf(f_in, "%s", cap);
      for (t=0; t<len_nij; t=t+1) begin
        #0.5 clk = 1'b0; scan = $fscanf(f_in, "%32b", D_xmem); CEN_xmem = 0; WEN_xmem = 0; A_xmem = p*len_nij + t;
        #0.5 clk = 1'b1;
      end
      $fclose(f_in);
    end
    #0.5 clk = 1'b0; CEN_xmem = 1; WEN_xmem = 1; A_xmem = 0;
    #0.5 clk = 1'b1;

    for (kij=0; kij<len_kij; kij=kij+1) begin

      do_reset;   // re-arms the PE weight capture for the new kij

      /////// Stage 1b: W_kij -> XMEM[1024..1031] ///////
      $sformat(fname, "../sim/weight_itile0_otile0_kij%0d.txt", kij);   // W = the Part 1 layer
      f_in = $fopen(fname, "r");
      if (f_in == 0) begin $display("ERROR: %0s not found", fname); $finish; end
      for (i=0; i<3; i=i+1) scan = $fscanf(f_in, "%s", cap);
      for (t=0; t<col; t=t+1) begin
        #0.5 clk = 1'b0; scan = $fscanf(f_in, "%32b", D_xmem); CEN_xmem = 0; WEN_xmem = 0; A_xmem = wbase + t;
        #0.5 clk = 1'b1;
      end
      $fclose(f_in);
      #0.5 clk = 1'b0; CEN_xmem = 1; WEN_xmem = 1; A_xmem = 0;
      #0.5 clk = 1'b1;

      /////// Stage 2a: XMEM weights -> L0 (l0_wr trails the read by one cycle) ///////
      for (t=0; t<col+1; t=t+1) begin
        #0.5 clk = 1'b0;
          if (t<col) begin CEN_xmem = 0; WEN_xmem = 1; A_xmem = wbase + t; end
          else       begin CEN_xmem = 1; WEN_xmem = 1; end
          if (t>0) l0_wr = 1;
        #0.5 clk = 1'b1;
      end
      #0.5 clk = 1'b0; l0_wr = 0; CEN_xmem = 1; A_xmem = 0;
      #0.5 clk = 1'b1;

      /////// Stage 2b: L0 -> PE weight registers (loaded once for all passes below) ///////
      for (t=0; t<2*col; t=t+1) begin
        #0.5 clk = 1'b0; l0_rd = 1; load = 1;
        #0.5 clk = 1'b1;
      end
      #0.5 clk = 1'b0; load = 0; l0_rd = 0;
      #0.5 clk = 1'b1;
      for (i=0; i<10; i=i+1) tick;
      wloads = wloads + 1;

      for (p=0; p<n_pass; p=p+1) begin   // all passes reuse the loaded W_kij

        // PE activation mode for this pass (static level): signed only for dX
        #0.5 clk = 1'b0; act_signed = (conv_mode == 0 && p >= 2);
        #0.5 clk = 1'b1;

        /////// Stage 3: XMEM plane p -> L0 ///////
        for (t=0; t<len_nij+1; t=t+1) begin
          #0.5 clk = 1'b0;
            if (t<len_nij) begin CEN_xmem = 0; WEN_xmem = 1; A_xmem = p*len_nij + t; end
            else           begin CEN_xmem = 1; WEN_xmem = 1; end
            if (t>0) l0_wr = 1;
          #0.5 clk = 1'b1;
        end
        #0.5 clk = 1'b0; l0_wr = 0; CEN_xmem = 1; A_xmem = 0;
        #0.5 clk = 1'b1;

        /////// Stage 4+5: execute, popping the OFIFO into PMEM[(p*9 + kij)*36 + nij] ///////
        started = 0; pops = 0; t = 0;
        while (pops < len_nij) begin
          #0.5 clk = 1'b0;
            if (t<len_nij) begin l0_rd = 1; execute = 1; end
            else           begin l0_rd = 0; execute = 0; end
            if (ofifo_valid === 1'b1) started = 1;
            if (started) begin
              ofifo_rd = 1; CEN_pmem = 0; WEN_pmem = 0; A_pmem = (p*len_kij + kij)*len_nij + pops;
              pops = pops + 1;
            end
            t = t + 1;
          #0.5 clk = 1'b1;
        end
        #0.5 clk = 1'b0; ofifo_rd = 0; CEN_pmem = 1; WEN_pmem = 1; A_pmem = 0;
        #0.5 clk = 1'b1;
        tick;
        if (ofifo_valid !== 1'b0) begin
          $display("tile %0d kij %0d pass %0d: ERROR - OFIFO not empty after %0d pops", tile, kij, p, len_nij);
          err_fifo = err_fifo + 1;
        end
        passes = passes + 1;
      end
    end

    /////// PMEM psums of this tile vs the golden, if present ///////
    $sformat(fname, "psum_t%0d_%0s.txt", tile, conv_mode ? "conv" : "diff");
    f_in = $fopen(fname, "r");
    if (f_in != 0) begin
      psum_checked = psum_checked + 1;
      for (i=0; i<3; i=i+1) scan = $fscanf(f_in, "%s", cap);
      for (t=0; t<n_pass*len_kij*len_nij; t=t+1) begin
        scan = $fscanf(f_in, "%128b", psum_answer);
        if (core_instance.pmem_instance.memory[t] !== psum_answer) begin
          if (err_psum < 10) $display("psum ERROR: tile %0d PMEM[%0d] (pass %0d kij %0d nij %0d)", tile, t,
                                      t/(len_kij*len_nij), (t/len_nij)%len_kij, t%len_nij);
          err_psum = err_psum + 1;
        end
      end
      $fclose(f_in);
    end

    /////// Stage 6+7: SFP builds the tile's outputs into YMEM ///////
    for (o=0; o<len_onij; o=o+1) begin
      oy = o / 4;  ox = o % 4;
      g  = (4*ty + oy)*img + (4*tx + ox);
      if (conv_mode == 0) begin
        // Y0 = 16 * (W x X0_high) + (W x X0_low), stored once
        do_reset;
        sfp_sum2(0, 1, 1);
        y_store(g);
        // Yi = Y0 + W x dXi: Y0 is loaded back from YMEM (acc_ld trails the YMEM read by one cycle)
        for (fr=1; fr<4; fr=fr+1) begin
          do_reset;
          #0.5 clk = 1'b0; CEN_ymem = 0; WEN_ymem = 1; A_ymem = g;
          #0.5 clk = 1'b1;
          #0.5 clk = 1'b0; CEN_ymem = 1; acc_ld = 1;
          #0.5 clk = 1'b1;
          #0.5 clk = 1'b0; acc_ld = 0;
          #0.5 clk = 1'b1;
          sfp_sum2(1+fr, 0, -1);
          y_store(fr*img*img + g);
        end
      end
      else begin
        // Yf = 16 * (W x Xf_high) + (W x Xf_low) for every frame
        for (fr=0; fr<4; fr=fr+1) begin
          do_reset;
          sfp_sum2(2*fr, 1, 2*fr+1);
          y_store(fr*img*img + g);
        end
      end
    end
    $display("tile %0d done", tile);
  end

  /////// YMEM read-back through the SRAM port, dumped for the accuracy analysis ///////
  // address set at iteration i -> registered by the TB -> latched by the SRAM: Q holds word i-2
  $sformat(fname, "y_hw_%0s.txt", conv_mode ? "conv" : "diff");
  f_dump = $fopen(fname, "w");
  $fdisplay(f_dump, "#y_hw_%0s:line=f*256+g", conv_mode ? "conv" : "diff");
  $fdisplay(f_dump, "#bits:oc7[msb]...oc0[lsb],%0db_signed", y_bw);
  $fdisplay(f_dump, "#.....");
  for (i=0; i<4*img*img+2; i=i+1) begin
    #0.5 clk = 1'b0;
      if (i < 4*img*img) begin CEN_ymem = 0; WEN_ymem = 1; A_ymem = i; end
      else               begin CEN_ymem = 1; WEN_ymem = 1; end
    #0.5 clk = 1'b1;
    if (i > 1) begin
      $fdisplay(f_dump, "%160b", core_instance.ymem_q);
      if (core_instance.ymem_q !== y_exp[i-2]) err_rb = err_rb + 1;
    end
  end
  $fclose(f_dump);

  error = err_y + err_psum + err_rb + err_fifo;
  $display("################ Summary (Part 2, %0s) ################", conv_mode ? "conventional" : "differential");
  $display("  passes (36-pixel streams)  : %0d  (%0d per tile per kij)", passes, n_pass);
  $display("  weight loads               : %0d", wloads);
  $display("  cycles (incl. read-back)   : %0d", cycles);
  $display("  execute (array busy)       : %0d", exec_cycles);
  $display("  XMEM writes / reads        : %0d / %0d", xmem_wr, xmem_rd);
  $display("  PMEM writes / reads        : %0d / %0d", pmem_wr, pmem_rd);
  $display("  YMEM writes / reads        : %0d / %0d (reads include the %0d-word read-back)", ymem_wr, ymem_rd, 4*img*img);
  $display("  output mismatches          : %0d / %0d", err_y, 4*img*img);
  if (psum_checked) $display("  psum mismatches            : %0d (%0d tiles checked)", err_psum, psum_checked);
  else             $display("  psum mismatches            : not checked (no psum_t*.txt; part2.py gen --psum)");
  $display("  YMEM read-back mismatches  : %0d", err_rb);
  $display("  OFIFO errors               : %0d", err_fifo);
  if (error == 0) $display("############ No error detected ##############");
  else            $display("############ %0d error(s) detected ##############", error);
  passes_m[conv_mode] = passes;
  cycles_m[conv_mode] = cycles;
  err_total = err_total + error;
  end

  $display("################ Conventional vs differential ################");
  $display("  passes : conventional %0d, differential %0d (%0d fewer)",
           passes_m[1], passes_m[0], passes_m[1] - passes_m[0]);
  $display("  cycles : conventional %0d, differential %0d (%0d fewer)",
           cycles_m[1], cycles_m[0], cycles_m[1] - cycles_m[0]);
  if (err_total == 0) $display("############ No error detected (both methods) ##############");
  else                $display("############ %0d error(s) detected ##############", err_total);
  for (t=0; t<10; t=t+1) tick;
  #10 $finish;
end

always @ (posedge clk) begin
  D_xmem_q   <= D_xmem;
  CEN_xmem_q <= CEN_xmem;  WEN_xmem_q <= WEN_xmem;  A_xmem_q <= A_xmem;
  CEN_pmem_q <= CEN_pmem;  WEN_pmem_q <= WEN_pmem;  A_pmem_q <= A_pmem;
  CEN_ymem_q <= CEN_ymem;  WEN_ymem_q <= WEN_ymem;  A_ymem_q <= A_ymem;
  ofifo_rd_q <= ofifo_rd;
  l0_rd_q    <= l0_rd;     l0_wr_q    <= l0_wr;
  execute_q  <= execute;   load_q     <= load;
  acc_q      <= acc;       sh4_q      <= sh4;       acc_ld_q <= acc_ld;  relu_q <= relu;
  act_signed_q <= act_signed;
end

// counters
always @ (posedge clk) begin
  cycles = cycles + 1;
  if (execute_q) exec_cycles = exec_cycles + 1;
  if (!CEN_xmem_q) begin if (WEN_xmem_q) xmem_rd = xmem_rd + 1; else xmem_wr = xmem_wr + 1; end
  if (!CEN_pmem_q) begin if (WEN_pmem_q) pmem_rd = pmem_rd + 1; else pmem_wr = pmem_wr + 1; end
  if (!CEN_ymem_q) begin if (WEN_ymem_q) ymem_rd = ymem_rd + 1; else ymem_wr = ymem_wr + 1; end
end

// OFIFO checker: every pop must find a complete row, and the FIFO must never fill up
always @ (posedge clk) begin
  if (!reset && ofifo_rd_q && ofifo_valid !== 1'b1) begin
    $display("ERROR: OFIFO popped while no complete row was valid (t=%0t)", $time);
    err_fifo = err_fifo + 1;
  end
  if (!reset && core_instance.corelet_instance.ofifo_full) begin
    $display("ERROR: OFIFO full (t=%0t)", $time);
    err_fifo = err_fifo + 1;
  end
end

endmodule
