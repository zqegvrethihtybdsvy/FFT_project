`timescale 1ns/1ns
// Two demos, one cosine and 100 seeded random frames. Test indexed readout.
module fft_core_v4_tb;
logic clk=0, reset=1, start=0, load=0, done;
logic [4:0] addr;
logic [31:0] rd, wd, words[0:3295], gold[0:3295];
always #10 clk=~clk;
fft #(.INDEXED_OUTPUT(1)) dut(clk,reset,start,load,addr,rd,wd,done);
integer f,k,t;
initial begin
  $readmemh("simulation/board/core_inputs.hex",words);
  $readmemh("simulation/board/core_bins.hex",gold);
  // Abort with both pipeline stages occupied. Reset must suppress stale writes.
  @(negedge clk); reset=0; start=1;
  @(negedge clk); start=0;
  repeat (5) @(negedge clk);
  reset=1;
  @(negedge clk); reset=0;
  repeat (3) begin
    @(negedge clk);
    if ({done,dut.we0,dut.we1} !== 3'b000) $fatal(1,"Stale write after reset");
  end
  for(f=0;f<103;f=f+1) begin
    reset=1; @(negedge clk); reset=0; load=1;
    for(k=0;k<32;k=k+1) begin
      addr=k[4:0];rd=words[f*32+k]; @(negedge clk);
    end
    load=0;start=1;@(negedge clk);start=0;
    // Count rising edges after the start pulse and before indexed readout.
    for(t=0;t<91 && !done;t=t+1) begin
      // Two fill clocks, then 16 writes. The last two writes occur during drain.
      #1;
      if (dut.rdsel !== ((t/18)%2==1)) $fatal(1,"Read bank at cycle %d",t+1);
      if (dut.control.fft_agu.drain !== (t%18>=16)) $fatal(1,"Drain at cycle %d",t+1);
      if ({dut.we0,dut.we1} !== ((t%18<2) ? 2'b00 :
          ((t/18)%2==0) ? 2'b01 : 2'b10)) $fatal(1,"Bank enables at cycle %d",t+1);
      @(negedge clk);
    end
    if(done!==1'b1 || t!=90) $fatal(1,"cycles %d",t);
    for(k=0;k<32;k=k+1) begin
      addr=k[4:0];#1;
      if ({done,dut.we0,dut.we1} !== 3'b100) $fatal(1,"Unstable readout");
      if(wd!==gold[32*f+k]) $fatal(1,"frame %d bin %d",f,k);
      @(negedge clk);
    end
  end
  $display("PASS: 3296 bins and 90 cycles for all 103 frames");
  $finish;
end
endmodule
