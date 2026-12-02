// Tiling / requant testbench for core.v. Run from a folder written by hardware/python/tiled_stim.py.
// meta.txt: n_itile n_otile odim n_pass acc_bw [sampled]. With sampled = 1 only some output tiles
// are computed, so every pass p > 0 starts from act_pass{p}.txt instead of the chip's own output.
//
// XMEM: buffer b at b*n_itile*odim^2 (no padding), zero word 1023, weights 1024..1031,
//       requant words 1032..1047
// PMEM: psums kij*len_nij + nij, partial sums 512 + o, outputs 1024 + otile*odim^2 + o
// +dump writes core_tb_alpha.vcd.
`timescale 1ns/1ps

module core_tb_alpha;

parameter bw = 4;
parameter psum_bw = 16;
parameter col = 8;
parameter row = 8;
parameter tiling_alpha = 1;
parameter requant_alpha = 0;
parameter acc_bw = 20;
parameter arch = 1;            // 0 dense, 1 zero-weight gating
localparam W = tiling_alpha ? acc_bw : psum_bw;     // PMEM / SFP lane width
localparam len_kij = 9;
localparam ZERO_ADDR = 1023, W_BASE = 1024, RQ_BASE = 1032;
localparam PART_BASE = 512, OUT_BASE = 1024;

reg clk = 0;
reg reset = 1;

// controls change on the falling edge and are registered once, as in core_tb.v
reg [bw*row-1:0] D_xmem = 0;   reg [bw*row-1:0] D_xmem_q = 0;
reg CEN_xmem = 1, WEN_xmem = 1; reg CEN_xmem_q = 1, WEN_xmem_q = 1;
reg [10:0] A_xmem = 0;          reg [10:0] A_xmem_q = 0;
reg CEN_pmem = 1, WEN_pmem = 1; reg CEN_pmem_q = 1, WEN_pmem_q = 1;
reg [10:0] A_pmem = 0;          reg [10:0] A_pmem_q = 0;
reg ofifo_rd = 0, l0_rd = 0, l0_wr = 0, execute = 0, load = 0;
reg ofifo_rd_q = 0, l0_rd_q = 0, l0_wr_q = 0, execute_q = 0, load_q = 0;
reg acc = 0, relu = 0, pmem_wsel = 0, rq_ld = 0, xmem_wsel = 0;
reg acc_q = 0, relu_q = 0, pmem_wsel_q = 0, rq_ld_q = 0, xmem_wsel_q = 0;

wire [35:0] inst_q = {pmem_wsel_q, relu_q, acc_q, CEN_pmem_q, WEN_pmem_q, A_pmem_q,
                      CEN_xmem_q, WEN_xmem_q, A_xmem_q, ofifo_rd_q, 2'b00,
                      l0_rd_q, l0_wr_q, execute_q, load_q};
wire [1:0]  inst_x_q = {rq_ld_q, xmem_wsel_q};

wire ofifo_valid;
wire [col*W-1:0] sfp_out;

core #(.bw(bw), .psum_bw(psum_bw), .col(col), .row(row),
       .tiling_alpha(tiling_alpha), .acc_bw(acc_bw), .requant_alpha(requant_alpha), .arch(arch)) core_instance (
  .clk(clk), .inst({2'b00, inst_q}), .inst_x(inst_x_q), .ofifo_valid(ofifo_valid),
  .D_xmem(D_xmem_q), .sfp_out(sfp_out), .reset(reset));

always @ (posedge clk) begin
  D_xmem_q <= D_xmem;  CEN_xmem_q <= CEN_xmem;  WEN_xmem_q <= WEN_xmem;  A_xmem_q <= A_xmem;
  CEN_pmem_q <= CEN_pmem;  WEN_pmem_q <= WEN_pmem;  A_pmem_q <= A_pmem;
  ofifo_rd_q <= ofifo_rd;  l0_rd_q <= l0_rd;  l0_wr_q <= l0_wr;  execute_q <= execute;  load_q <= load;
  acc_q <= acc;  relu_q <= relu;  pmem_wsel_q <= pmem_wsel;  rq_ld_q <= rq_ld;  xmem_wsel_q <= xmem_wsel;
end

// run-time configuration, from meta.txt
integer n_itile, n_otile, odim, n_pass, meta_acc_bw, sampled;
integer p_dim, len_nij, len_onij, abuf_words;

integer cycles = 0;
integer xmem_host_wr = 0, xmem_chip_wr = 0, xmem_rd = 0, pmem_wr = 0, pmem_rd = 0;
always @ (posedge clk) begin
  cycles = cycles + 1;
  if (!CEN_xmem_q && !WEN_xmem_q) begin
    if (requant_alpha && xmem_wsel_q) xmem_chip_wr = xmem_chip_wr + 1;
    else                              xmem_host_wr = xmem_host_wr + 1;
  end
  if (!CEN_xmem_q &&  WEN_xmem_q) xmem_rd = xmem_rd + 1;
  if (!CEN_pmem_q && !WEN_pmem_q) pmem_wr = pmem_wr + 1;
  if (!CEN_pmem_q &&  WEN_pmem_q) pmem_rd = pmem_rd + 1;
end

// OFIFO: every pop must find a complete row, and it must never fill up
integer sum_err = 0, out_err = 0, rq_err = 0, xmem_err = 0, fifo_err = 0, cfg_err = 0, pmem_err = 0;
always @ (posedge clk) begin
  if (!reset && ofifo_rd_q && ofifo_valid !== 1'b1) begin
    $display("ERROR: OFIFO popped while no complete row was valid (t=%0t)", $time);
    fifo_err = fifo_err + 1;
  end
  if (!reset && core_instance.corelet_instance.ofifo_full) begin
    $display("ERROR: OFIFO full (t=%0t)", $time);
    fifo_err = fifo_err + 1;
  end
end

task lo; begin #0.5 clk = 1'b0; end endtask
task hi; begin #0.5 clk = 1'b1; end endtask
task idle; input integer n; integer q; begin for (q=0; q<n; q=q+1) begin lo; hi; end end endtask

task skip_header; input integer fd; reg [8*256:1] s; integer r; begin
  r = $fscanf(fd, "%s", s); r = $fscanf(fd, "%s", s); r = $fscanf(fd, "%s", s);
end endtask

task open_or_die; output integer fd; input [8*64:1] name; begin
  fd = $fopen(name, "r");
  if (fd == 0) begin $display("ERROR: %0s not found (run from the stimulus folder)", name); $finish; end
  skip_header(fd);
end endtask

task pulse_reset; begin lo; reset = 1; hi; idle(10); lo; reset = 0; hi; idle(1); end endtask

// XMEM address of padded position nij of input tile it in buffer base
function integer act_addr; input integer base, it, nij; integer y, x; begin
  y = nij / p_dim;  x = nij % p_dim;
  if (y == 0 || x == 0 || y == p_dim-1 || x == p_dim-1) act_addr = ZERO_ADDR;
  else act_addr = base + it*len_onij + (y-1)*odim + (x-1);
end endfunction

integer fd_meta, fd_act, fd_w, fd_sum, fd_out, fd_rq, fd_exp, r;
integer p, ot, it, kij, o, t, j, n_acc, pops, started, in_base, out_base_x;
integer ky, kx, oy, ox, c0;
reg [8*64:1] fname;
reg [bw*row-1:0] word;
reg [col*W-1:0] sum_ans, out_ans;
reg [bw*row-1:0] rq_ans;
reg [10:0] acc_addr [0:len_kij];
integer total_err;

initial begin
  if ($test$plusargs("dump")) begin $dumpfile("core_tb_alpha.vcd"); $dumpvars(0, core_tb_alpha); end

  fd_meta = $fopen("meta.txt", "r");
  if (fd_meta == 0) begin $display("ERROR: meta.txt not found (run from the stimulus folder)"); $finish; end
  sampled = 0;                                  // optional 6th field
  r = $fscanf(fd_meta, "%d %d %d %d %d %d", n_itile, n_otile, odim, n_pass, meta_acc_bw, sampled);
  $fclose(fd_meta);
  p_dim = odim + 2;  len_nij = p_dim*p_dim;  len_onij = odim*odim;  abuf_words = n_itile*len_onij;

  $display("core_tb_alpha: tiling_alpha=%0d requant_alpha=%0d acc_bw=%0d | %0d x %0d tiles, %0dx%0d map, %0d pass(es)",
           tiling_alpha, requant_alpha, acc_bw, n_itile, n_otile, odim, odim, n_pass);
  if (meta_acc_bw != W)                         begin $display("ERROR: stimulus is for %0d-bit sums, the SFP lanes are %0d bits", meta_acc_bw, W); cfg_err = cfg_err + 1; end
  if (!tiling_alpha && (n_itile > 1 || n_otile > 1)) begin $display("ERROR: more than one tile needs tiling_alpha=1"); cfg_err = cfg_err + 1; end
  if (!requant_alpha && n_pass > 1)             begin $display("ERROR: n_pass > 1 needs requant_alpha=1"); cfg_err = cfg_err + 1; end
  if (n_pass > 1 && n_itile != n_otile && !sampled) begin $display("ERROR: a looped layer needs n_itile == n_otile"); cfg_err = cfg_err + 1; end
  if ((n_pass > 1 ? 2 : 1) * abuf_words > ZERO_ADDR) begin $display("ERROR: activations do not fit XMEM below the zero word"); cfg_err = cfg_err + 1; end
  if (len_kij*len_nij > PART_BASE)              begin $display("ERROR: psums of one tile do not fit below the partial-sum region"); cfg_err = cfg_err + 1; end
  if (n_otile*len_onij > 2048 - OUT_BASE)       begin $display("ERROR: outputs do not fit PMEM"); cfg_err = cfg_err + 1; end
  if (cfg_err) begin $display("############ configuration error ##############"); $finish; end

  pulse_reset;

  // ---- input activations of pass 0 -> XMEM buffer 0, zero word -> 1023 (host writes) ----
  open_or_die(fd_act, "act_pass0.txt");
  for (t=0; t<abuf_words+1; t=t+1) begin
    lo;
      if (t < abuf_words) begin r = $fscanf(fd_act, "%32b", word); D_xmem = word; A_xmem = t; end
      else                begin D_xmem = 0; A_xmem = ZERO_ADDR; end
      CEN_xmem = 0; WEN_xmem = 0;
    hi;
  end
  lo; CEN_xmem = 1; WEN_xmem = 1; hi;
  $fclose(fd_act);

  for (p=0; p<n_pass; p=p+1) begin : pass_loop
    in_base = (p % 2) * abuf_words;
    out_base_x = ((p + 1) % 2) * abuf_words;
    if (sampled && p > 0) begin                 // complete golden input of this pass (host writes)
      $sformat(fname, "act_pass%0d.txt", p);  open_or_die(fd_act, fname);
      for (t=0; t<abuf_words; t=t+1) begin
        lo; r = $fscanf(fd_act, "%32b", word); D_xmem = word; CEN_xmem = 0; WEN_xmem = 0; A_xmem = in_base + t; hi;
      end
      lo; CEN_xmem = 1; WEN_xmem = 1; hi;
      $fclose(fd_act);
    end
    open_or_die(fd_w, "weight.txt");
    $sformat(fname, "sum_pass%0d.txt", p);  open_or_die(fd_sum, fname);
    if (p < n_pass-1) begin $sformat(fname, "rq_pass%0d.txt", p);  open_or_die(fd_rq, fname);
                            if (sampled) $sformat(fname, "rqout_pass%0d.txt", p);
                            else         $sformat(fname, "act_pass%0d.txt", p+1);
                            open_or_die(fd_exp, fname); end
    else open_or_die(fd_out, "out.txt");

    for (ot=0; ot<n_otile; ot=ot+1) begin : otile_loop

      // ---- requant parameters of this output tile: host -> XMEM, then XMEM -> SFP ----
      if (p < n_pass-1) begin
        for (t=0; t<2*col; t=t+1) begin
          lo; r = $fscanf(fd_rq, "%32b", word); D_xmem = word; CEN_xmem = 0; WEN_xmem = 0; A_xmem = RQ_BASE + t; hi;
        end
        lo; CEN_xmem = 1; WEN_xmem = 1; hi;
        for (t=0; t<2*col+1; t=t+1) begin      // SRAM Q one cycle after the address: rq_ld trails by one
          lo;
            if (t < 2*col) begin CEN_xmem = 0; WEN_xmem = 1; A_xmem = RQ_BASE + t; end
            else           begin CEN_xmem = 1; end
            rq_ld = (t > 0);
          hi;
        end
        lo; rq_ld = 0; hi;
      end

      for (it=0; it<n_itile; it=it+1) begin : itile_loop

        for (kij=0; kij<len_kij; kij=kij+1) begin : kij_loop
          pulse_reset;

          // weights of (otile, itile, kij) -> XMEM (host)
          for (t=0; t<col; t=t+1) begin
            lo; r = $fscanf(fd_w, "%32b", word); D_xmem = word; CEN_xmem = 0; WEN_xmem = 0; A_xmem = W_BASE + t; hi;
          end
          lo; CEN_xmem = 1; WEN_xmem = 1; hi;

          // weights XMEM -> L0 (l0_wr trails the read by one cycle)
          for (t=0; t<col+1; t=t+1) begin
            lo;
              if (t < col) begin CEN_xmem = 0; WEN_xmem = 1; A_xmem = W_BASE + t; end
              else           CEN_xmem = 1;
              l0_wr = (t > 0);
            hi;
          end
          lo; l0_wr = 0; hi;

          // L0 -> PE weight registers (2*col cycles of load)
          for (t=0; t<2*col; t=t+1) begin lo; l0_rd = 1; load = 1; hi; end
          lo; load = 0; l0_rd = 0; hi;
          idle(10);

          // activations XMEM -> L0, padded positions read the zero word
          for (t=0; t<len_nij+1; t=t+1) begin
            lo;
              if (t < len_nij) begin CEN_xmem = 0; WEN_xmem = 1; A_xmem = act_addr(in_base, it, t); end
              else             CEN_xmem = 1;
              l0_wr = (t > 0);
            hi;
          end
          lo; l0_wr = 0; hi;

          // execute, popping the OFIFO into PMEM as rows arrive
          started = 0; pops = 0; t = 0;
          while (pops < len_nij) begin
            lo;
              if (t < len_nij) begin l0_rd = 1; execute = 1; end
              else             begin l0_rd = 0; execute = 0; end
              if (ofifo_valid === 1'b1) started = 1;
              if (started) begin
                ofifo_rd = 1; pmem_wsel = 0; CEN_pmem = 0; WEN_pmem = 0; A_pmem = kij*len_nij + pops;
                pops = pops + 1;
              end
              t = t + 1;
            hi;
          end
          lo; ofifo_rd = 0; CEN_pmem = 1; WEN_pmem = 1; hi;
          idle(1);
          if (ofifo_valid !== 1'b0) begin
            $display("ERROR: OFIFO not empty after %0d pops (otile %0d itile %0d kij %0d)", len_nij, ot, it, kij);
            fifo_err = fifo_err + 1;
          end
        end  // kij

        // ---- accumulate this input tile into every output pixel ----
        for (o=0; o<len_onij; o=o+1) begin : pixel_loop
          oy = o / odim;  ox = o % odim;
          for (j=0; j<len_kij; j=j+1) begin
            ky = j / 3;  kx = j % 3;
            acc_addr[j] = j*len_nij + (oy+ky)*p_dim + (ox+kx);
          end
          n_acc = len_kij;
          if (it > 0) begin acc_addr[len_kij] = PART_BASE + o; n_acc = len_kij + 1; end

          lo; reset = 1; hi;                    // clear the SFP accumulators
          lo; reset = 0; hi;
          for (j=0; j<n_acc+1; j=j+1) begin     // PMEM Q one cycle after the address: acc trails by one
            lo;
              if (j < n_acc) begin CEN_pmem = 0; WEN_pmem = 1; A_pmem = acc_addr[j]; end
              else             CEN_pmem = 1;
              acc = (j > 0);
            hi;
          end
          lo; acc = 0; hi;                      // last add happens at this edge
          idle(1);                              // sfp_out = complete sum

          if (it < n_itile-1) begin             // partial sum -> PMEM
            lo; pmem_wsel = 1; CEN_pmem = 0; WEN_pmem = 0; A_pmem = PART_BASE + o; hi;
            lo; pmem_wsel = 0; CEN_pmem = 1; WEN_pmem = 1; hi;
          end
          else begin
            r = $fscanf(fd_sum, "%b", sum_ans);
            if (sfp_out !== sum_ans) begin
              if (sum_err < 10) begin
                $display("sum ERROR pass %0d otile %0d o %0d", p, ot, o);
                $display("  sfp   : %b", sfp_out);
                $display("  answer: %b", sum_ans);
              end
              sum_err = sum_err + 1;
            end

            if (p < n_pass-1) begin             // requantise on chip -> next pass's input buffer
              r = $fscanf(fd_exp, "%32b", rq_ans);
              if (core_instance.rq_out !== rq_ans) begin
                if (rq_err < 10) begin
                  $display("requant ERROR pass %0d otile %0d o %0d", p, ot, o);
                  $display("  rq_out: %b", core_instance.rq_out);
                  $display("  answer: %b", rq_ans);
                end
                rq_err = rq_err + 1;
              end
              lo; xmem_wsel = 1; CEN_xmem = 0; WEN_xmem = 0; A_xmem = out_base_x + ot*len_onij + o; hi;
              lo; xmem_wsel = 0; CEN_xmem = 1; WEN_xmem = 1; hi;
            end
            else begin                          // last pass: ReLU, store, check
              lo; relu = 1; hi;
              lo; relu = 0; pmem_wsel = 1; CEN_pmem = 0; WEN_pmem = 0; A_pmem = OUT_BASE + ot*len_onij + o; hi;
              lo; pmem_wsel = 0; CEN_pmem = 1; WEN_pmem = 1; hi;
              r = $fscanf(fd_out, "%b", out_ans);
              if (sfp_out !== out_ans) begin
                if (out_err < 10) begin
                  $display("output ERROR otile %0d o %0d", ot, o);
                  $display("  sfp   : %b", sfp_out);
                  $display("  answer: %b", out_ans);
                end
                out_err = out_err + 1;
              end
            end
          end
        end  // pixel
      end  // itile
      if (ot % 8 == 7 || ot == n_otile-1)
        $display("pass %0d: output tile %0d / %0d done (%0d cycles)", p, ot+1, n_otile, cycles);
    end  // otile

    $fclose(fd_w);  $fclose(fd_sum);
    if (p < n_pass-1) begin
      $fclose(fd_rq);  $fclose(fd_exp);
      // the whole requantised buffer, read back from XMEM, must equal act_pass{p+1}.txt
      idle(2);                                  // let the last SRAM write land (non-blocking update)
      if (sampled) $sformat(fname, "rqout_pass%0d.txt", p);
      else         $sformat(fname, "act_pass%0d.txt", p+1);
      open_or_die(fd_exp, fname);
      for (t=0; t<n_otile*len_onij; t=t+1) begin
        r = $fscanf(fd_exp, "%32b", word);
        if (core_instance.xmem_instance.memory[out_base_x + t] !== word) begin
          if (xmem_err < 10) $display("XMEM ERROR pass %0d word %0d: %b vs %b", p+1, t,
                                      core_instance.xmem_instance.memory[out_base_x + t], word);
          xmem_err = xmem_err + 1;
        end
      end
      $fclose(fd_exp);
      $display("pass %0d -> %0d: requantised activations in XMEM: %0d / %0d words mismatched", p, p+1, xmem_err, n_otile*len_onij);
    end
    else $fclose(fd_out);
  end  // pass

  // the stored outputs in PMEM must equal out.txt
  idle(2);
  open_or_die(fd_out, "out.txt");
  for (t=0; t<n_otile*len_onij; t=t+1) begin
    r = $fscanf(fd_out, "%b", out_ans);
    if (core_instance.g_pmem.pmem_instance.memory[OUT_BASE + t] !== out_ans) begin
      if (pmem_err < 10) $display("PMEM output ERROR at %0d", OUT_BASE + t);
      pmem_err = pmem_err + 1;
    end
  end
  $fclose(fd_out);

  total_err = sum_err + out_err + rq_err + xmem_err + fifo_err + pmem_err;
  $display("################ Summary ################");
  $display("  config                 : tiling_alpha=%0d requant_alpha=%0d acc_bw=%0d, %0dx%0d tiles, %0dx%0d map, %0d pass(es)",
           tiling_alpha, requant_alpha, acc_bw, n_itile, n_otile, odim, odim, n_pass);
  $display("  sum mismatches         : %0d / %0d", sum_err, n_pass*n_otile*len_onij);
  $display("  output mismatches      : %0d / %0d", out_err, n_otile*len_onij);
  $display("  requant mismatches     : %0d (SFP) + %0d (XMEM read-back)", rq_err, xmem_err);
  $display("  PMEM stored outputs    : %0d / %0d mismatched", pmem_err, n_otile*len_onij);
  $display("  OFIFO errors           : %0d", fifo_err);
  $display("  cycles                 : %0d", cycles);
  $display("  XMEM writes host/chip  : %0d / %0d   reads %0d", xmem_host_wr, xmem_chip_wr, xmem_rd);
  $display("  PMEM writes / reads    : %0d / %0d", pmem_wr, pmem_rd);
  if (total_err == 0) $display("############ No error detected ##############");
  else                $display("############ %0d error(s) detected ##############", total_err);
  #10 $finish;
end

endmodule
