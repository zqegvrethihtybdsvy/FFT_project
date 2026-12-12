// FFT control unit.
// Contains the address generation unit
// and handles loading and output logic.
module fft_control
  #(parameter width=16, M=5, INDEXED_OUTPUT=0)
   (input logic             clk,
    input logic             start,
    input logic             reset,
    input logic             load,
    input logic [M-1:0]   rd_adr,
    output logic            done,
    output logic            rdsel,
    output logic            we0,
    output logic [M-1:0]  adr0a,
    output logic [M-1:0]  adr0b,
    output logic            we1,
    output logic [M-1:0]  adr1a,
    output logic [M-1:0]  adr1b,
    output logic [M-2:0]  twiddleadr);

   // pulsed start -> enable hold logic
   logic                    enable;
   always_ff @(posedge clk)
     begin
	if (reset || done) enable <= 0;
        else if (start) enable <= 1;
     end

   // normal operation logic (generate butterfly addresses for RAM)
   logic [M-1:0]         adrA, adrB;
   logic                   issue0, issue1;
   fft_agu #(width, M) fft_agu(clk, enable, reset, load,
                                 done, rdsel, issue0, issue1,
                                 adrA, adrB, twiddleadr);

   // load logic (generate bit-reversed indexes for RAM)
   logic [M - 1:0]     adr_load; // if loading, use addr from loader to load RAM0
   bit_reverse #(M) reverseaddr(rd_adr, adr_load);

   // done state/output logic (counter to address ram to write out on `rd`)
   logic [M-1:0]       out_idx;
   always_ff @(posedge clk)
     if      (reset) out_idx <= 0;
     else if (done)  out_idx <= out_idx + 1'b1;

   // Delay the destinations through the read and multiply registers.
   // Both drain clocks shift in zero enables while older pairs finish.
   logic [M-1:0] read_a_q, read_b_q;
   logic issue0_q, issue1_q;
   logic [M-1:0] write_a_q, write_b_q;
   logic write0_q, write1_q;
   always_ff @(posedge clk) begin
      read_a_q  <= adrA;
      read_b_q  <= adrB;
      write_a_q <= read_a_q;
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

   // The source bank reads this cycle's pair while the destination bank
   // writes the pair issued two clocks earlier. Input loads bypass the pipeline.
   always_comb begin
      adr0a = rdsel ? write_a_q : adrA;
      adr0b = rdsel ? write_b_q : adrB;
      adr1a = rdsel ? adrA : write_a_q;
      adr1b = rdsel ? adrB : write_b_q;
      we0 = !reset && (load || write0_q);
      we1 = !reset && write1_q;
      if (load) begin
         adr0a = adr_load;
         adr0b = adr_load;
      end
      if (done) begin
         adr0a = INDEXED_OUTPUT ? rd_adr : out_idx;
         adr1a = INDEXED_OUTPUT ? rd_adr : out_idx;
      end
   end

endmodule // fft_control


// address generation unit (AGU).
// counts the fft level and butterfly index within each level
// and generates ram addresses for each butterfly operation.
// also handles ping-pong control based on fft level.
module fft_agu
  #(parameter width=16, M=5)
   (input logic            clk,
    input logic            enable,
    input logic            reset,
    input logic            load,
    output logic           done,
    output logic           rdsel,
    output logic           we0,
    output logic           we1,
    output logic [M-1:0] adrA,
    output logic [M-1:0] adrB,
    output logic [M-2:0] twiddleadr);

   logic [M-1:0]         fftLevel = 0;
   logic [M-1:0]         flyInd = 0;
   
   // For M=5, issue at counts 0..15 and drain at counts 16 and 17.
   // Switch banks on the same edge that writes the final pair.
   localparam [M-1:0] LAST_CYCLE = (1 << (M-1)) + 1;
   wire drain = flyInd[M-1];
   wire issue = enable && !reset && !done && !drain && !load;
   always_ff @(posedge clk) begin
      if (reset) begin
         fftLevel <= 0;
         flyInd <= 0;
      end else if (enable && !done) begin
         if (flyInd == LAST_CYCLE) begin
            flyInd <= 0;
            fftLevel <= fftLevel + 1'b1;
         end else begin
            flyInd <= flyInd + 1'b1;
         end
      end
   end

   // sets done when we are finished with the FFT
   assign done = (fftLevel == (M));
   fft_agu_adrcalc #(width, M) adrcalc(fftLevel, flyInd, adrA, adrB, twiddleadr);

   // ping-pong logic that flips every level:
   assign rdsel = fftLevel[0];
   assign we0 =   fftLevel[0] & issue;
   assign we1 =  ~fftLevel[0] & issue;

endmodule // fft_agu


// AGU address calculation unit.
// given FFT level and butterfly index, performs the proper
// rotations to generate the BFU input A and B addresses,
// and the masking to generate the twiddle addresses.
module fft_agu_adrcalc
  #(parameter width=16, M=5)
   (input logic  [M-1:0] fftLevel,
    input logic  [M-1:0] flyInd,
    output logic [M-1:0] adrA,
    output logic [M-1:0] adrB,
    output logic [M-2:0] twiddleadr);

   logic [M-1:0]         tempA, tempB;
   logic signed [M-1:0]  mask, smask; // signed for sign extension
   
   always_comb begin
      // implement the rotations with shifting:
      //     adrA = ROTATE_{M}(2*flyInd,     fftLevel)
      //     adrB = ROTATE_{M}(2*flyInd + 1, fftLevel)
      tempA = flyInd << 1'd1;
      tempB = tempA  +  1'd1;
      adrA  = ((tempA << fftLevel) | (tempA >> (M - fftLevel)));
      adrB  = ((tempB << fftLevel) | (tempB >> (M - fftLevel)));

      // replication operator to create the mask that gets shifted
      // (mask out the last n-1-i least significant bits of flyInd)
      mask       = {1'b1, {M-1{1'b0}} };
      smask      = mask >>> fftLevel;
      twiddleadr = smask & flyInd;
   end
   
endmodule // fft_agu_adrcalc
