// adapted from HDL example 5.6 in 
// Harris, Digital Design and Computer Architecture
module twoport_RAM

// Dual-port RAM with two addresses, two read outputs and two write inputs.
// It can read two words asynchronously and write two words on the rising clock edge
// when the shared write enable (we) is high.
// If both write addresses are identical, port B has priority.
//
// Ping-pong buffering:
// Two instances of this module, RAM0 and RAM1, are instantiated in fft.sv.
// During each FFT stage, one RAM supplies the butterfly inputs (A and B),
// while the other stores the butterfly outputs (A + W*B and A - W*B).
// The two RAMs swap roles after all results of the stage have been written.
 // The rdsel signal selects which RAM supplies the butterfly inputs.


  #(parameter width=16, M=5)  //width = 16 means each real and imaginary component contains 16 bits.
                              // M = 5 bits per memory address. The RAM can therefore store 2^5 = 32 complex numbers.
   (input logic                clk,
    input logic                we, // Allows the stored values to be modified.
    input logic [M-1:0]      adra, //Selects a row for port A.
    input logic [M-1:0]      adrb,//Idem
    input logic [2*width-1:0]  wda,//Value to write at address A.
    input logic [2*width-1:0]  wdb,//Idem
    output logic [2*width-1:0] rda, //Current value at address A.
    output logic [2*width-1:0] rdb);//Idem

   reg [2*width-1:0]           mem [2**M-1:0];
         //→ 32 bits                   //→ 32 words → mem = 32 words of 32 bits RAM = 1024 bits = 128 bytes

   // The RAM supports two synchronous writes and two asynchronous reads.
   // For N = 32, the memory is implemented using flip-flops so that reads can be asynchronous.
   //
   // The code below implements the synchronous write logic.
   genvar word_idx;

   generate

      // Generate one write logic block for each memory word.
      // All 32 generated blocks operate in parallel.
      for (word_idx = 0; word_idx < 2**M; word_idx = word_idx + 1) begin : words

         always @(posedge clk)

            // Port B: if writing is enabled (we = 1) and the address adrb matches this memory word, store the data wdb.
            if (we && adrb == word_idx)
               mem[word_idx] <= wdb;

            // Port A: if writing is enabled and the address adra matches this memory word, store the data wda.
            else if (we && adra == word_idx)
               mem[word_idx] <= wda;

            // If both ports target the same address, port B has priority
            // because its condition is checked first.
            //
            // If neither condition is true, the memory word keeps its
            // previous value. This also happens when we = 0.
            //
            // The <= operator is a nonblocking assignment. If the two
            // addresses are different, both writes take place on the
            // same rising clock edge.

      end

   endgenerate

   assign rda = mem[adra]; //combinational, aka continuous, aka asynchronous read 
   assign rdb = mem[adrb]; // idem

endmodule // twoport_RAM


module fft_twiddleROM // ROM (Read Only Memory) for twiddle factors. The twiddle factors are stored in a file called "rom/twiddle.vectors" in the project directory.
  #(parameter width=16, M=5)
   (input logic  [M-2:0] twiddleadr, // ROM addresses for twiddle factor, only 16 entries because  W[(k+N)/2]=−W[k]
    output logic [2*width-1:0] twiddle);// twiddle factor output (Q1.15)

   // twiddle table pseudocode: w[k] = w[k-1] * w,
   // where w[0] = 1 and w = exp(-j 2pi/N)
   // for k=0... N/2-1

   logic [2*width-1:0]         vectors [0:2**(M-1)-1]; //→ each word is 32 bits, and there are 2^(M-1) = 16 words 
   
   // The twiddle factors are stored in a file called "rom/twiddle.vectors" in the project directory.
   initial $readmemb("rom/twiddle.vectors", vectors);

   // How the butterfly unit (BFU) gets the coefficents:
   assign twiddle = vectors[twiddleadr]; //asynchronous read

endmodule // fft_twiddleROM
