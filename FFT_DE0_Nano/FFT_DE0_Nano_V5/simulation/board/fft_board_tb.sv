`timescale 1ns/1ps
module fft_board_tb;
    logic clk = 0, reset = 1, cs = 1, sclk = 0, mosi = 0;
    wire miso;
    wire [7:0] led;
    fft_de0_nano dut(clk, reset, cs, sclk, mosi, miso, led);
    logic test_passed = 0;
    initial while (!test_passed) #10 clk = ~clk;
    logic [31:0] req_id = 0;
    logic [31:0] stimulus[0:63], expected[0:63];

    task automatic packet(input logic [7:0] header, input logic [31:0] payload,
                          output logic [31:0] reply);
        logic [39:0] tx;
        tx = {header, payload};
        reply = 0;
        cs = 0;
        for (int bit_idx=39; bit_idx>=0; bit_idx--) begin
            mosi = tx[bit_idx];
            #1000;
            reply = {reply[30:0], miso};
            sclk = 1;
            #1000;
            sclk = 0;
        end
        #200; cs = 1; #300;
    endtask
    task automatic put(input logic [3:0] slot, input logic [31:0] value);
        logic [31:0] unused;
        packet({4'h8, slot}, value, unused);
    endtask
    task automatic request(input int op);
        logic [31:0] ack;
        put(1, op);
        req_id++;
        put(0, req_id);
        for (int attempt=0; attempt<10; attempt++) begin
            packet(0, 0, ack);
            if (ack === req_id) return;
        end
        $fatal(1, "Request %d op %d timed out, ack %h", req_id, op, ack);
    endtask

    initial begin
        logic [31:0] actual;
        int k;
        realtime edge_time, period_ns;
        $readmemh("simulation/board/samples.hex", stimulus);
        $readmemh("simulation/board/bins.hex", expected);
        #425;
        if (dut.reset !== 1) $fatal(1, "System escaped reset during PI_RESET");
        reset = 0;
        wait (dut.pll_locked && !dut.reset);
        repeat (8) @(posedge dut.sys_clk);
        edge_time = $realtime;
        repeat (10) @(posedge dut.sys_clk);
        period_ns = ($realtime - edge_time) / 10;
        if (period_ns < 1000.0/dut.system_clock.SYSTEM_CLOCK_MHZ - 0.02 ||
            period_ns > 1000.0/dut.system_clock.SYSTEM_CLOCK_MHZ + 0.02)
            $fatal(1, "Unexpected system clock period %f ns", period_ns);
        for (int frame=0; frame<2; frame++) begin
            request(4);
            for (int i=0; i<32; i++) begin
                put(2, i);
                put(3, stimulus[32*frame+i]);
                request(1);
            end
            request(2);
            if (led[0] !== 1) $fatal(1, "Missing done");
            for (int i=0; i<32; i++) begin
                k = (13*i) % 32; // Deliberately request bins out of order.
                put(2, k);
                request(3);
                packet(3, 0, actual);
                if (actual !== expected[32*frame+k])
                    $fatal(1, "Frame %d bin %d: expected %h, received %h",
                           frame, k, expected[32*frame+k], actual);
            end
        end
        // Repeat both inputs using the V1 eight-word mailbox commands.
        for (int frame=0; frame<2; frame++) begin
            request(4);
            for (int first=0; first<32; first+=8) begin
                for (int j=0; j<8; j++)
                    put(4+j, stimulus[32*frame+first+j]);
                put(2, first);
                request(5);
            end
            request(2);
            if (led[0] !== 1) $fatal(1, "Missing done after batch load");
            for (int first=24; first>=0; first-=8) begin
                put(2, first);
                request(6);
                for (int j=0; j<8; j++) begin
                    packet(4+j, 0, actual);
                    if (actual !== expected[32*frame+first+j])
                        $fatal(1, "Batch frame %d bin %d: expected %h, received %h",
                               frame, first+j, expected[32*frame+first+j], actual);
                end
            end
        end
        $display("PASS: single and batch SPI, 128 bit-exact complex bins");
        test_passed = 1;

    end
endmodule
