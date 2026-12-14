// FFT control unit.
//
// This file manages the execution of the FFT algorithm.
// It contains three modules:
//
// 1. fft_control     : Main controller. Handles loading, RAM addresses,
//                      pipeline write delays and output selection.
// 2. fft_agu         : Address Generation Unit. Keeps track of the FFT
//                      stage and butterfly index.
// 3. fft_agu_adrcalc : Computes the RAM addresses for A and B,
//                      and the ROM address for the twiddle factor W.
//
// For our V4/V5 implementation:
// - 32-point radix-2 DIT FFT.
// - 1 physical butterfly circuit.
// - 5 FFT stages.
// - 16 butterfly operations per FFT stage.
// - 2 additional pipeline drain clocks per FFT stage.
// - 5 x (16 + 2) = 90 clock cycles per FFT.

module fft_control
  #(parameter width=16, M=5, INDEXED_OUTPUT=0)  // INDEXED_OUTPUT selects how the completed FFT results are read.
                                                // 0 = automatic sequential output (original design).
                                                // 1 = externally selected output bin (integrated design).

   (input logic             clk,
    input logic             start,       // Start the FFT.
    input logic             reset,
    input logic             load,        // Load input samples.
    input logic [M-1:0]     rd_adr,      // Input sample or output bin index.
    output logic            done,        // FFT completed.
    output logic            rdsel,       // Select the source RAM.
    output logic            we0,         // RAM0 write enable.
    output logic [M-1:0]    adr0a, adr0b,
    output logic            we1,         // RAM1 write enable.
    output logic [M-1:0]    adr1a, adr1b,
    output logic [M-2:0]    twiddleadr); // Twiddle ROM address.

   // 1. Keep the FFT running after 'start'.
   // start is a pulse, whereas enable remains high throughout the FFT computation
   logic enable;
   always_ff @(posedge clk) begin
      if (reset || done) enable <= 0;
      else if (start) enable <= 1;
   end

   // 2. Generate the butterfly addresses and destination RAM signals.

   // Addresses of the pair of samples currently being issued.
   logic [M-1:0] adrA, adrB;
   // Indicate which RAM will receive the results of this pair.
   logic issue0, issue1; // = we0 and we1 in the project


   // Instantiattion of the Address Generation Unit.
   //
   // It generates:
   // - done       : FFT completion flag.
   // - rdsel      : Source RAM selection.
   // - issue0/1   : Destination RAM selection for a new operation.
   // - adrA/adrB  : Two sample addresses.
   // - twiddleadr : Address of the associated twiddle factor.
   fft_agu #(width, M) fft_agu(clk, enable, reset, load,
                               done, rdsel, issue0, issue1,
                               adrA, adrB, twiddleadr);

   // 3. Store inputs in bit-reversed order for the DIT algorithm.
   logic [M-1:0] adr_load;
   bit_reverse #(M) reverseaddr(rd_adr, adr_load);

   // 4. Sequential output counter, used when INDEXED_OUTPUT = 0.
   logic [M-1:0] out_idx;
   always_ff @(posedge clk)
      if (reset) out_idx <= 0;
      else if (done) out_idx <= out_idx + 1'b1;

   // 5. V4 pipeline: delay write addresses and enables by two clocks
   // so they arrive at the same time as the butterfly results.
   logic [M-1:0] read_a_q, read_b_q;
   logic issue0_q, issue1_q;
   logic [M-1:0] write_a_q, write_b_q;
   logic write0_q, write1_q;

   always_ff @(posedge clk) begin
      read_a_q  <= adrA;     // First clock delay.
      read_b_q  <= adrB;
      write_a_q <= read_a_q; // Second clock delay.
      write_b_q <= read_b_q;

      if (reset) begin
         issue0_q <= 0;
         issue1_q <= 0;
         write0_q <= 0;
         write1_q <= 0;
      end else begin
         issue0_q <= issue0;
         issue1_q <= issue1;
         write0_q <= issue0_q;
         write1_q <= issue1_q;
      end
   end

   // 6. Select the RAM addresses and enable writes.
   always_comb begin
      // rdsel = 0: read RAM0, write RAM1.
      // rdsel = 1: read RAM1, write RAM0.
      adr0a = rdsel ? write_a_q : adrA;
      adr0b = rdsel ? write_b_q : adrB;
      adr1a = rdsel ? adrA : write_a_q;
      adr1b = rdsel ? adrB : write_b_q;

      we0 = !reset && (load || write0_q);
      we1 = !reset && write1_q;

      // Load input samples directly into RAM0.
      if (load) begin
         adr0a = adr_load;
         adr0b = adr_load;
      end

      // Indexed output allows the ARM to select the FFT bin to read.
      if (done) begin
         adr0a = INDEXED_OUTPUT ? rd_adr : out_idx;
         adr1a = INDEXED_OUTPUT ? rd_adr : out_idx;
      end
   end
endmodule // fft_control


// AGU (Address Generation Unit).
// Tracks the FFT stage and butterfly index.
module fft_agu
  #(parameter width=16, M=5)
   (input logic             clk, enable, reset, load,
    output logic            done, rdsel, we0, we1,
    output logic [M-1:0]    adrA, adrB,
    output logic [M-2:0]    twiddleadr);

   logic [M-1:0] fftLevel = 0; // FFT stages 0 to 4, completed at 5.
   logic [M-1:0] flyInd = 0;   // Pair index and pipeline drain counter.

   // Each stage takes 16 pairs + 2 drain clocks = 18 clocks.
   localparam [M-1:0] LAST_CYCLE = (1 << (M-1)) + 1;

   // Allow the last two pairs to finish before swapping RAMs.
   wire drain = flyInd[M-1];
   wire issue = enable && !reset && !done && !drain && !load;

   always_ff @(posedge clk) begin
      if (reset) begin
         fftLevel <= 0;
         flyInd <= 0;
      end else if (enable && !done) begin
         if (flyInd == LAST_CYCLE) begin
            flyInd <= 0;                 // Restart the pair counter.
            fftLevel <= fftLevel + 1'b1; // Next FFT stage.
         end else begin
            flyInd <= flyInd + 1'b1;
         end
      end
   end

   // FFT complete after five stages (90 clocks).
   assign done = (fftLevel == (M));

   // Calculate the RAM and twiddle addresses.
   fft_agu_adrcalc #(width, M) adrcalc(fftLevel, flyInd,
                                       adrA, adrB, twiddleadr);

   // Ping-pong buffering: alternate the RAM roles each FFT stage.
   assign rdsel = fftLevel[0];
   assign we0 =   fftLevel[0] & issue;
   assign we1 =  ~fftLevel[0] & issue;

endmodule // fft_agu


// Combinational address calculator for the radix-2 FFT.
module fft_agu_adrcalc
  #(parameter width=16, M=5)
   (input logic [M-1:0]    fftLevel, flyInd,
    output logic [M-1:0]   adrA, adrB,
    output logic [M-2:0]   twiddleadr);

   logic [M-1:0] tempA, tempB;
   logic signed [M-1:0] mask, smask;

   always_comb begin
      // Generate two consecutive addresses.
      tempA = flyInd << 1'd1; // 2 * flyInd.
      tempB = tempA + 1'd1;   // 2 * flyInd + 1.

      // Rotate the addresses to select butterfly pairs.
      // Pair separation doubles each stage: 1, 2, 4, 8, 16.
      adrA = ((tempA << fftLevel) | (tempA >> (M - fftLevel)));
      adrB = ((tempB << fftLevel) | (tempB >> (M - fftLevel)));

      // Generate a mask to select the correct twiddle ROM address.
      mask       = {1'b1, {M-1{1'b0}}};
      smask      = mask >>> fftLevel;
      twiddleadr = smask & flyInd;
   end
endmodule // fft_agu_adrcalc