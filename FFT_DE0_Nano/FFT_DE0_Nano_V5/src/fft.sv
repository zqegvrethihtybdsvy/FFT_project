//FFT Top-level module.
// Connect the controller, two RAM banks, twiddle ROM and one butterfly.
// M = 5 gives 32 points. Each complex word has two 16-bit components.
module fft
  #(parameter width=16, M=5, INDEXED_OUTPUT=0)
   (input logic                clk,
    input logic                reset,
    input logic                start,  // Pulse after loading all samples.
    input logic                load,  // Store one input sample.
    input logic [M - 1:0]    rd_adr,  // Sample index or bin index in indexed mode.
    input logic [2*width-1:0]  rd,  // Packed input sample.
    output logic [2*width-1:0] wd,  // Packed FFT output bin.
    output logic               done); // Stays high until reset.

   logic                       rdsel;
   logic                       we0, we1;
   logic [M - 1:0]           adr0a, adr0b, adr1a, adr1b;
   logic [M - 2:0]           twiddleadr;
   logic [2*width-1:0]         twiddle, a, b, writea, writeb, aout, bout;
   logic [2*width-1:0]         rd0a, rd0b, rd1a, rd1b, val_in;

   // RAM0 accepts input samples during loading and butterfly results afterward.
   assign val_in = rd;
   assign writea = load ? val_in : aout;
   assign writeb = load ? val_in : bout;

   // An odd number of FFT stages leaves the results in RAM1 (M = 5).
   assign wd = M[0] ? rd1a : rd0a;

   // Read both operands from RAM0 if rdsel = 0, or RAM1 if rdsel = 1.
   assign a = rdsel ? rd1a : rd0a;
   assign b = rdsel ? rd1b : rd0b;

   fft_twiddleROM #(width, M) twiddlerom(twiddleadr, twiddle);
   // The controller delays write addresses and enables to match the results.
   fft_control    #(width, M, INDEXED_OUTPUT) control(clk, start, reset, load, rd_adr, done, rdsel,
                                        we0, adr0a, adr0b, we1, adr1a, adr1b, twiddleadr);

   twoport_RAM #(width, M) ram0(clk, we0, adr0a, adr0b, writea, writeb, rd0a, rd0b);
   twoport_RAM #(width, M) ram1(clk, we1, adr1a, adr1b,   aout,   bout, rd1a, rd1b);

   // Reuse this one butterfly for every pair.
   fft_butterfly #(width) bgu(clk, twiddle, a, b, aout, bout);

endmodule

// Butterfly pipeline used in V4 and V5. Each _q signal holds a saved value.
module fft_butterfly
  #(parameter width=16)
   (input logic clk,
    input logic [2*width-1:0] twiddle,
    input logic [2*width-1:0]  a,
    input logic [2*width-1:0]  b,
    output logic [2*width-1:0] aout,
    output logic [2*width-1:0] bout);

   logic signed [width-1:0]    a_re, a_im, aout_re, aout_im, bout_re, bout_im;
   logic signed [width-1:0]    b_re_mult, b_im_mult;
   logic [2*width-1:0]         b_mult;

   // 1. Read (registers added in V4).
   // Save A and B from RAM and their matching W from ROM at the rising edge.
   logic [2*width-1:0] a_read_q, b_read_q, twiddle_q;
   always_ff @(posedge clk) begin
      a_read_q  <= a;
      b_read_q  <= b;
      twiddle_q <= twiddle;
   end

   // 2. Multiply (registers added in V3).
   // Compute T = W * B. At the next edge, save T and the A from the same pair.
   logic [2*width-1:0] a_q, product_q;
   complex_mult #(width) twiddle_mult(b_read_q, twiddle_q, b_mult);
   always_ff @(posedge clk) begin
      a_q       <= a_read_q;
      product_q <= b_mult;
   end

   // 3. Add and subtract. Split A and T into real (high) and imaginary (low) halves.
   assign a_re = a_q[2*width-1:width];
   assign a_im = a_q[width-1:0];
   assign b_re_mult = product_q[2*width-1:width];
   assign b_im_mult = product_q[width-1:0];

   // First result = A + T.
   assign aout_re = a_re + b_re_mult;
   assign aout_im = a_im + b_im_mult;

   // Second result = A - T.
   assign bout_re = a_re - b_re_mult;
   assign bout_im = a_im - b_im_mult;

   // Pack both results. The destination RAM writes them on the next enabled edge.
   assign aout = {aout_re, aout_im};
   assign bout = {bout_re, bout_im};

endmodule
