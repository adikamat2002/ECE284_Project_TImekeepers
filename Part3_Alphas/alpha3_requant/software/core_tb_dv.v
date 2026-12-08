// DV driver for core.v, run by software/VGGNet16_DV_executed.ipynb. No expected values: it runs the layers
// in weights.txt / activations.txt and writes array_outputs.txt for the notebook to compare.
//
// weights.txt     : "<n_layer> <odim>", one "<n_itile> <n_otile>" line per layer, then per layer and
//                   output tile: 16 requant words (not on the last layer: 8 x {3'b0,s[4:0],m[23:0]},
//                   8 x b), then n_itile*9*8 weight words (itile, kij, column; ic7..ic0 x 4b signed)
// activations.txt : first layer's input, n_itile*odim^2 words (itile, pixel; ic7..ic0 x 4b unsigned)
// array_outputs.txt, per layer: n_otile*odim^2 conv sums (oc7..oc0 x W bits), then (not on the last
//                   layer) n_otile*odim^2 4-bit words the chip wrote to XMEM
// XMEM : activation buffers at 0 and 512, zero word 1023, weights 1024..1031, requant words 1032..1047
// PMEM : psums kij*len_nij+nij, partial sums 512+o, outputs 1024+...
`timescale 1ns/1ps

module core_tb_dv;

parameter bw = 4;
parameter psum_bw = 16;
parameter col = 8;
parameter row = 8;
parameter tiling_alpha = 1;
parameter requant_alpha = 1;
parameter acc_bw = 20;
localparam W = tiling_alpha ? acc_bw : psum_bw;
localparam len_kij = 9, BUF1 = 512, ZERO_ADDR = 1023, W_BASE = 1024, RQ_BASE = 1032;
localparam PART_BASE = 512, OUT_BASE = 1024, MAX_LAYER = 16;

reg clk = 0, reset = 1;
reg [bw*row-1:0] D_xmem = 0, D_xmem_q = 0;
reg CEN_xmem = 1, WEN_xmem = 1, CEN_xmem_q = 1, WEN_xmem_q = 1;
reg [10:0] A_xmem = 0, A_xmem_q = 0;
reg CEN_pmem = 1, WEN_pmem = 1, CEN_pmem_q = 1, WEN_pmem_q = 1;
reg [10:0] A_pmem = 0, A_pmem_q = 0;
reg ofifo_rd = 0, l0_rd = 0, l0_wr = 0, execute = 0, load = 0;
reg ofifo_rd_q = 0, l0_rd_q = 0, l0_wr_q = 0, execute_q = 0, load_q = 0;
reg acc = 0, pmem_wsel = 0, rq_ld = 0, xmem_wsel = 0;
reg acc_q = 0, pmem_wsel_q = 0, rq_ld_q = 0, xmem_wsel_q = 0;

wire ofifo_valid;
wire [col*W-1:0] sfp_out;
wire [35:0] inst_q = {pmem_wsel_q, 1'b0, acc_q, CEN_pmem_q, WEN_pmem_q, A_pmem_q,
                      CEN_xmem_q, WEN_xmem_q, A_xmem_q, ofifo_rd_q, 2'b00,
                      l0_rd_q, l0_wr_q, execute_q, load_q};

core #(.bw(bw), .psum_bw(psum_bw), .col(col), .row(row),
       .tiling_alpha(tiling_alpha), .acc_bw(acc_bw), .requant_alpha(requant_alpha)) core_instance (
  .clk(clk), .inst({2'b00, inst_q}), .inst_x({rq_ld_q, xmem_wsel_q}), .ofifo_valid(ofifo_valid),
  .D_xmem(D_xmem_q), .sfp_out(sfp_out), .reset(reset));

integer cycles = 0, fifo_err = 0, host_wr = 0, chip_wr = 0;
always @ (posedge clk) begin
  D_xmem_q <= D_xmem;  CEN_xmem_q <= CEN_xmem;  WEN_xmem_q <= WEN_xmem;  A_xmem_q <= A_xmem;
  CEN_pmem_q <= CEN_pmem;  WEN_pmem_q <= WEN_pmem;  A_pmem_q <= A_pmem;
  ofifo_rd_q <= ofifo_rd;  l0_rd_q <= l0_rd;  l0_wr_q <= l0_wr;  execute_q <= execute;  load_q <= load;
  acc_q <= acc;  pmem_wsel_q <= pmem_wsel;  rq_ld_q <= rq_ld;  xmem_wsel_q <= xmem_wsel;
  cycles = cycles + 1;
  if (!CEN_xmem_q && !WEN_xmem_q) begin
    if (xmem_wsel_q) chip_wr = chip_wr + 1; else host_wr = host_wr + 1;
  end
  if (!reset && ((ofifo_rd_q && ofifo_valid !== 1'b1) || core_instance.corelet_instance.ofifo_full))
    fifo_err = fifo_err + 1;
end

task lo; begin #0.5 clk = 1'b0; end endtask
task hi; begin #0.5 clk = 1'b1; end endtask
task idle; input integer n; integer q; begin for (q=0; q<n; q=q+1) begin lo; hi; end end endtask
task pulse_reset; begin lo; reset = 1; hi; idle(10); lo; reset = 0; hi; idle(1); end endtask

task xmem_write; input integer addr; input [bw*row-1:0] d; begin
  lo; D_xmem = d; CEN_xmem = 0; WEN_xmem = 0; A_xmem = addr; hi;
end endtask
task xmem_off; begin lo; CEN_xmem = 1; WEN_xmem = 1; hi; end endtask

task read_word; input integer fd; output [bw*row-1:0] d; begin
  if ($fscanf(fd, "%b", d) != 1) begin $display("ERROR: stimulus file too short"); $finish; end
end endtask

integer n_layer, odim, p_dim, len_nij, px, r, bad;
integer n_it [0:MAX_LAYER-1];
integer n_ot [0:MAX_LAYER-1];
integer fd_w, fd_a, fd_o;
integer l, ot, it, kij, o, t, j, n_acc, pops, started, in_base, out_base, y, x, last;
reg [bw*row-1:0] word;

initial begin
  if ($test$plusargs("dump")) begin $dumpfile("core_tb_dv.vcd"); $dumpvars(0, core_tb_dv); end
  fd_w = $fopen("weights.txt", "r");  fd_a = $fopen("activations.txt", "r");
  if (fd_w == 0 || fd_a == 0) begin $display("ERROR: weights.txt / activations.txt not found"); $finish; end
  bad = 0;
  r = $fscanf(fd_w, "%d %d", n_layer, odim);
  if (r != 2 || n_layer < 1 || n_layer > MAX_LAYER) begin $display("ERROR: bad weights.txt header"); $finish; end
  p_dim = odim + 2;  len_nij = p_dim*p_dim;  px = odim*odim;
  for (l=0; l<n_layer; l=l+1) begin
    r = $fscanf(fd_w, "%d %d", n_it[l], n_ot[l]);
    if (!tiling_alpha && (n_it[l] > 1 || n_ot[l] > 1)) begin $display("ERROR: layer %0d has more than one tile, needs tiling_alpha=1", l); bad = 1; end
    if (n_it[l]*px > BUF1 || (l < n_layer-1 && n_ot[l]*px > ZERO_ADDR-BUF1)) begin $display("ERROR: layer %0d activations do not fit XMEM", l); bad = 1; end
    if (l > 0) if (n_it[l] != n_ot[l-1]) begin $display("ERROR: layer %0d input does not match the previous output", l); bad = 1; end
  end
  if (!requant_alpha && n_layer > 1) begin $display("ERROR: more than one layer needs requant_alpha=1"); bad = 1; end
  if (len_kij*len_nij > PART_BASE || n_ot[n_layer-1]*px > 2048-OUT_BASE) begin $display("ERROR: layer does not fit PMEM"); bad = 1; end
  if (bad) $finish;
  fd_o = $fopen("array_outputs.txt", "w");

  pulse_reset;
  for (t=0; t<n_it[0]*px; t=t+1) begin read_word(fd_a, word); xmem_write(t, word); end
  xmem_write(ZERO_ADDR, 0);
  xmem_off;

  for (l=0; l<n_layer; l=l+1) begin
    in_base = (l % 2) ? BUF1 : 0;  out_base = (l % 2) ? 0 : BUF1;  last = (l == n_layer-1);
    for (ot=0; ot<n_ot[l]; ot=ot+1) begin

      if (!last) begin                                   // requant words: host -> XMEM -> SFP
        for (t=0; t<2*col; t=t+1) begin read_word(fd_w, word); xmem_write(RQ_BASE + t, word); end
        xmem_off;
        for (t=0; t<2*col+1; t=t+1) begin
          lo; CEN_xmem = (t < 2*col) ? 1'b0 : 1'b1; WEN_xmem = 1; A_xmem = RQ_BASE + t; rq_ld = (t > 0); hi;
        end
        lo; rq_ld = 0; hi;
      end

      for (it=0; it<n_it[l]; it=it+1) begin
        for (kij=0; kij<len_kij; kij=kij+1) begin
          pulse_reset;
          for (t=0; t<col; t=t+1) begin read_word(fd_w, word); xmem_write(W_BASE + t, word); end
          xmem_off;
          for (t=0; t<col+1; t=t+1) begin                // weights XMEM -> L0
            lo; CEN_xmem = (t < col) ? 1'b0 : 1'b1; WEN_xmem = 1; A_xmem = W_BASE + t; l0_wr = (t > 0); hi;
          end
          lo; l0_wr = 0; hi;
          for (t=0; t<2*col; t=t+1) begin lo; l0_rd = 1; load = 1; hi; end
          lo; load = 0; l0_rd = 0; hi;
          idle(10);
          for (t=0; t<len_nij+1; t=t+1) begin            // activations XMEM -> L0 (padding = zero word)
            y = t / p_dim;  x = t % p_dim;
            lo;
              CEN_xmem = (t < len_nij) ? 1'b0 : 1'b1;  WEN_xmem = 1;
              A_xmem = (y == 0 || x == 0 || y >= p_dim-1 || x == p_dim-1) ? ZERO_ADDR
                                                                          : in_base + it*px + (y-1)*odim + (x-1);
              l0_wr = (t > 0);
            hi;
          end
          lo; l0_wr = 0; hi;
          started = 0; pops = 0; t = 0;
          while (pops < len_nij) begin                   // execute, OFIFO -> PMEM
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
          lo; ofifo_rd = 0; CEN_pmem = 1; WEN_pmem = 1; hi;
          idle(1);
          if (ofifo_valid !== 1'b0) fifo_err = fifo_err + 1;
        end

        for (o=0; o<px; o=o+1) begin                     // 9 psums (+ partial sum of the earlier tiles)
          n_acc = (it > 0) ? len_kij + 1 : len_kij;
          lo; reset = 1; hi;
          lo; reset = 0; hi;
          for (j=0; j<n_acc+1; j=j+1) begin
            lo;
              CEN_pmem = (j < n_acc) ? 1'b0 : 1'b1;  WEN_pmem = 1;
              A_pmem = (j < len_kij) ? j*len_nij + (o/odim + j/3)*p_dim + (o%odim + j%3) : PART_BASE + o;
              acc = (j > 0);
            hi;
          end
          lo; acc = 0; hi;
          idle(1);
          if (it == n_it[l]-1 && !last) begin            // requantised word -> XMEM
            $fwrite(fd_o, "%b\n", sfp_out);
            lo; xmem_wsel = 1; CEN_xmem = 0; WEN_xmem = 0; A_xmem = out_base + ot*px + o; hi;
            lo; xmem_wsel = 0; CEN_xmem = 1; WEN_xmem = 1; hi;
          end else begin                                 // partial sum, or final sum -> PMEM
            lo; pmem_wsel = 1; CEN_pmem = 0; WEN_pmem = 0;
                A_pmem = (it == n_it[l]-1) ? OUT_BASE + ot*px + o : PART_BASE + o; hi;
            lo; pmem_wsel = 0; CEN_pmem = 1; WEN_pmem = 1; hi;
          end
        end
      end
    end
    idle(2);
    for (t=0; t<n_ot[l]*px; t=t+1)                       // what the chip stored
      if (last) $fwrite(fd_o, "%b\n", core_instance.g_pmem.pmem_instance.memory[OUT_BASE + t]);
      else      $fwrite(fd_o, "%b\n", core_instance.xmem_instance.memory[out_base + t]);
    $display("layer %0d: %0d x %0d tiles done, %0d cycles", l, n_it[l], n_ot[l], cycles);
  end

  $fclose(fd_o);
  $display("DV_DONE cycles=%0d fifo_err=%0d xmem_host_wr=%0d xmem_chip_wr=%0d", cycles, fifo_err, host_wr, chip_wr);
  $finish;
end

endmodule
