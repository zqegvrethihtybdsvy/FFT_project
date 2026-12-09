// Multiplication.
// This performs `width`-bit multiplication on fixed point signed
// integers, returning `width`-bit outputs, with rounding of the lsb.
module mult
  #(parameter width=16)
   (input logic signed [width-1:0]  a,
    input logic signed [width-1:0]  b,
    output logic signed [width-1:0] out);

   logic [2*width-1:0]              untruncated_out;

   assign untruncated_out = a * b;
   assign out = untruncated_out[2*width-2:width-1] + untruncated_out[width-2];  //out = bits[30:15] + bit[14] 
                                                                                                      //↑ to round the lsb
   // We can discard the msb as long as we're not
   // multiplying two maximum mag. negative numbers. (-1*-1=1, which is higher than (2^(width-1)-1)/2^(width-1)= highest positive number in Q1.15 format)

endmodule // mult

// V2: three real products, with one final rounding per complex component.
// Packed format: signed real in the high half, signed imaginary in the low half.
module complex_mult
  #(parameter width=16)
   (input logic [2*width-1:0]  a,
    input logic [2*width-1:0]  b,
    output logic [2*width-1:0] out);

   logic signed [width-1:0] a_re, a_im, b_re, b_im, out_re, out_im;
   logic signed [width:0] sum_a, sum_b;
   logic signed [2*width-1:0] p, q;
   logic signed [2*width+1:0] r, p_ext, q_ext, full_re, full_im;

   assign a_re = a[2*width-1:width];
   assign a_im = a[width-1:0];
   assign b_re = b[2*width-1:width];
   assign b_im = b[width-1:0];

   // Sign-extend before addition. Each sum can range from -65536 to 65534.
   assign sum_a = $signed({a_re[width-1], a_re}) + $signed({a_im[width-1], a_im});
   assign sum_b = $signed({b_re[width-1], b_re}) + $signed({b_im[width-1], b_im});
   assign p = a_re * b_re;
   assign q = a_im * b_im;
   assign r = sum_a * sum_b;

   // Keep all fractional bits until the cross terms have been recovered.
   assign p_ext = {{2{p[2*width-1]}}, p};
   assign q_ext = {{2{q[2*width-1]}}, q};
   assign full_re = p_ext - q_ext;
   assign full_im = r - (p_ext + q_ext);

   // Divide by 2^(width-1), round ties toward +infinity, wrap to width bits.
   assign out_re = full_re[2*width-2:width-1] + {{(width-1){1'b0}}, full_re[width-2]};
   assign out_im = full_im[2*width-2:width-1] + {{(width-1){1'b0}}, full_im[width-2]};
   assign out = {out_re, out_im};
endmodule // complex_mult

// Parameterized bit reversal.
module bit_reverse  //// Needed because it's the radix-2 decimation-in-time (DIT) algorithm 
  #(parameter M=5)
   (input logic [M-1:0] in,
    output logic [M-1:0] out);

   genvar                  i;
   generate
      for(i=0; i<M; i=i+1) begin : BIT_REVERSE
	 assign out[i] = in[M-i-1];
      end
   endgenerate

endmodule // bit_reverse

