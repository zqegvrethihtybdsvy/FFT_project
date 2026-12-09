`timescale 1ns/1ns
// Two demos, one cosine and 100 seeded random frames. Test indexed readout.
module fft_core_v2_tb;
logic clk=0, reset=1, start=0, load=0, done;
logic [4:0] addr;
logic [31:0] rd, wd, words[0:3295], gold[0:3295];
always #10 clk=~clk;
fft #(.INDEXED_OUTPUT(1)) dut(clk,reset,start,load,addr,rd,wd,done);
integer f,k,t;
initial begin
  $readmemh("simulation/board/core_inputs.hex",words);
  $readmemh("simulation/board/core_bins.hex",gold);
  for(f=0;f<103;f=f+1) begin
    reset=1; @(negedge clk); reset=0; load=1;
    for(k=0;k<32;k=k+1) begin
      addr=k[4:0];rd=words[f*32+k]; @(negedge clk);
    end
    load=0;start=1;@(negedge clk);start=0;
    // Count rising edges after the start pulse and before indexed readout.
    for(t=0;t<81 && !done;t=t+1) @(negedge clk);
    if(!done || t!=80) $fatal(1,"cycles %d",t);
    for(k=0;k<32;k=k+1) begin
      addr=k[4:0];#1;
      if(wd!==gold[32*f+k]) $fatal(1,"frame %d bin %d",f,k);
      @(negedge clk);
    end
  end
  $display("PASS: 3296 bins and 80 cycles for all 103 frames");
  $finish;
end
endmodule
