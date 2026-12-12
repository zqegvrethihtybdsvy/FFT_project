// adapted from HDL example 5.6 in 
// Harris, Digital Design and Computer Architecture
module twoport_RAM //almost a dual-port RAM, but with one write port and one read port
//Dual ram because there are two ram in fft.sv, one for the reading (input) of A and B and one for the writing (output) of A and B,
//so that the input can be read while the output is being written to and vice-versa
// → ping-pong buffering: each RAM alternates between being read and being written,
//and the two never conflict within a stage. The rdsel signal in fft.sv selects which RAM's outputs are fed to the butterfly. 
  #(parameter width=16, M=5)
   (input logic                clk,
    input logic                we, // write enable
    input logic [M-1:0]      adra,
    input logic [M-1:0]      adrb,
    input logic [2*width-1:0]  wda,
    input logic [2*width-1:0]  wdb,
    output logic [2*width-1:0] rda,
    output logic [2*width-1:0] rdb);

   reg [2*width-1:0]           mem [2**M-1:0];
         //↓ 32 bits                   //↓ 32 words → mem = 32 words of 32 bits RAM

   // Two writes and two asynchronous reads per butterfly cycle. At N=32
   // use flip-flops so the board build needs no asynchronous block RAM mode.
   genvar word_idx;
   generate
      for (word_idx = 0; word_idx < 2**M; word_idx = word_idx + 1) begin : words
         always @(posedge clk)
            if (we && adrb == word_idx) mem[word_idx] <= wdb;
            else if (we && adra == word_idx) mem[word_idx] <= wda;
      end
   endgenerate

   assign rda = mem[adra]; //combbinational, aka continuous, aka asynchronous read 
   assign rdb = mem[adrb];

endmodule // twoport_RAM


module fft_twiddleROM // ROM (Read Only Memory) for twiddle factors. The twiddle factors are stored in a file called "rom/twiddle.vectors" in the project directory.
  #(parameter width=16, M=5)
   (input logic  [M-2:0] twiddleadr, // ROM addresses for twiddle factor, only 16 entries because  W[(k+N)/2]=−W[k]
    output logic [2*width-1:0] twiddle);// twiddle factor output (Q1.15)

   // twiddle table pseudocode: w[k] = w[k-1] * w,
   // where w[0] = 1 and w = exp(-j 2pi/N)
   // for k=0... N/2-1

   logic [2*width-1:0]         vectors [0:2**(M-1)-1]; //→ each word is 32 bits, and there are (2^(M-1) 16 words 
   initial $readmemb("rom/twiddle.vectors", vectors);
   assign twiddle = vectors[twiddleadr]; //asynchronous read

endmodule // fft_twiddleROM
