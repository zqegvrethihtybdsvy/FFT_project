// Multiplication.
// This performs `width`-bit multiplication on fixed point signed
// integers, returning `width`-bit outputs, with rounding of the lsb.
module mult
  #(parameter width=16)
   (input logic signed [width-1:0]  a,
    input logic signed [width-1:0]  b,
    output logic signed [width-1:0] out);

   logic [2*width-1:0]              untruncated_out;

   assign untruncated_out = a * b; // 32 bits wide → needs to be truncated to 16 bits with rounding
   assign out = untruncated_out[2*width-2:width-1] + untruncated_out[width-2];  //out = bits[30:15] + bit[14] 
                                                                                                      //↑ to round the lsb
   // /!\ We can discard the msb as long as we're not multiplying two maximum mag. negative numbers.
   // /!\ -1*-1=1, which is higher than (2^(width-1)-1)/2^(width-1)= highest positive number in Q1.15 format

endmodule // mult 

// V2 improvement - Complex multiplication using three real multipliers.
// Also used in V3, V4 and V5.
//
// Given two complex numbers a = a_re + j*a_im and b = b_re + j*b_im,
// this module calculates their complex product.
//
// The conventional method requires four real multiplications.
// This implementation uses only three, by applying the identity:
//
// p = a_re * b_re
// q = a_im * b_im
// r = (a_re + a_im) * (b_re + b_im)
//
// Real result      = p - q
// Imaginary result = r - p - q
//
// The full intermediate precision is retained until the final rounding.
// The entire module is combinational (no clock or internal registers).

module complex_mult
  #(parameter width=16)
   (input logic [2*width-1:0]  a, // = B in the FFT butterfly
    input logic [2*width-1:0]  b, // = W in the FFT butterfly
    output logic [2*width-1:0] out); // = BW = T in the FFT butterfly


   //--- 1. DECLARATION OF INTERNAL SIGNALS ---
   
   // Real and imaginary components of the inputs and output.
   // Each component is a signed 16-bit two's complement number
   logic signed [width-1:0] a_re, a_im, b_re, b_im, out_re, out_im;

   // 17-bit signed sums.
   // Adding two 16-bit signed numbers requires an extra bit to prevent overflow.
   logic signed [width:0] sum_a, sum_b;

   // 32-bit intermediate products.
   // Multiplying two 16-bit numbers produces a 32-bit result.
   logic signed [2*width-1:0] p, q;

   // 34-bit intermediate signals.
   // r requires 34 bits because it is a 17 x 17-bit product.
   // p_ext and q_ext are the sign-extended versions of p and q.
   // full_re and full_im hold the results before rounding.
   logic signed [2*width+1:0] r, p_ext, q_ext, full_re, full_im;


   // --- 2. UNPACK THE COMPLEX INPUTS ---
   
   assign a_re = a[2*width-1:width];
   assign a_im = a[width-1:0];
   assign b_re = b[2*width-1:width];
   assign b_im = b[width-1:0];


   // --- 3. CALCULATE THE SUMS FOR THE THIRD MULTIPLICATION ---

   // Sign-extend each component from 16 to 17 bits before addition.
   //
   // a_re[width-1] selects the sign bit of a_re.
   // {a_re[width-1], a_re} duplicates the sign bit on the left,
   // preserving the numerical value, including negative numbers.
   // $signed(...) interprets the concatenated bits as signed.
   //
   // Each 16-bit component ranges from -32768 to +32767.
   // Each sum can therefore range from -65536 to +65534.
   assign sum_a = $signed({a_re[width-1], a_re}) + $signed({a_im[width-1], a_im});
   assign sum_b = $signed({b_re[width-1], b_re}) + $signed({b_im[width-1], b_im});

   // --- 4. PERFORM THE THREE REAL MULTIPLICATIONS---
   assign p = a_re * b_re;
   assign q = a_im * b_im;
   assign r = sum_a * sum_b;


   // --- 5. CALCULATE THE FULL-PRECISION REAL AND IMAGINARY RESULTS ---

   // Sign-extend p and q from 32 bits to 34 bits so that they have the same width as r.
   //
   // {2{p[2*width-1]}} repeats the sign bit twice.
   // For width = 16, p_ext = {p[31], p[31], p}.
   // No numerical value or precision is lost.
   assign p_ext = {{2{p[2*width-1]}}, p};
   assign q_ext = {{2{q[2*width-1]}}, q};

   // Combine the three products to obtain the complex result.
   // All fractional bits are retained at this step.
   assign full_re = p_ext - q_ext;
   assign full_im = r - (p_ext + q_ext);


   // --- 6. RESTORE THE FIXED-POINT SCALE AND ROUND THE RESULTS ---

   // The twiddle factors W use the Q1.15 fixed-point format.
   // Their stored integer values are scaled by 2^15 = 32768.
   //
   // After multiplication, divide by 2^15 to restore the
   // original sample scale and return to 16-bit components.
   //
   // For width = 16:
   //
   // full_re[30:15] = 16 bits retained for the output.
   // full_re[14]    = rounding bit.
   // full_re[13:0]  = discarded fractional bits.
   // full_re[33:31] = discarded upper bits.
   //
   // If the rounding bit is 1, add 1 to the retained result.
   // If the rounding bit is 0, keep the retained result.
   //
   // {{(width-1){1'b0}}, full_re[width-2]} zero-extends the
   // rounding bit to 16 bits, producing either 0 or 1.
   //
   // Exact halfway values are rounded toward positive infinity.
   // If the final result overflows 16 bits, it wraps around.
   //
   // Unlike V0/V1, rounding happens only once per final component.
   assign out_re = full_re[2*width-2:width-1] + {{(width-1){1'b0}}, full_re[width-2]}; //out_re = full_re[30:15] + full_re[14];
   assign out_im = full_im[2*width-2:width-1] + {{(width-1){1'b0}}, full_im[width-2]}; //out_im = full_im[30:15] + full_im[14];
   assign out = {out_re, out_im};
endmodule // complex_mult



// Bit reversal module - Used by the radix-2 DIT FFT.
//
// Reverses the order of the bits in an input sample's address.
//
// This permutation places the input samples in the order required
// by our FFT algorithm, allowing the outputs to be obtained in natural order.
module bit_reverse

  #(parameter M=5)  // Number of address bits.
                    // M = 5 for a 32-point FFT

   (input logic  [M-1:0] in,   // Original sample address (5 bits).
    output logic [M-1:0] out); // Bit-reversed address in RAM0 (5 bits).

   // Variable used during elaboration to generate repeated connections.
   genvar i;

   generate

      // Generate M connections, reversing the input bit order.
      // For M = 5, i takes the values 0, 1, 2, 3 and 4.
      for (i = 0; i < M; i = i + 1) begin : BIT_REVERSE

         // Connect each output bit to its mirrored input bit.
         // The least significant input bit becomes the most
         // significant output bit.
         assign out[i] = in[M-i-1];

      end

   endgenerate

endmodule // bit_reverse