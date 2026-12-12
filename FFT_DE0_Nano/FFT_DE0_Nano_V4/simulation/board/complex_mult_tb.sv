`timescale 1ns/1ns
// Test-only oracle: use the direct four-product identity with wide arithmetic.
// Round AFTER combining the terms, just as specified for V2.
module complex_mult_tb;
    logic [31:0] a, b;
    wire [31:0] out;
    complex_mult dut(a, b, out);

    task automatic check(input logic [31:0] x, input logic [31:0] y);
        longint signed ar, ai, br, bi, re_ref, im_ref;
        logic [31:0] expected;
        begin
            a = x;
            b = y;
            ar = $signed(x[31:16]);
            ai = $signed(x[15:0]);
            br = $signed(y[31:16]);
            bi = $signed(y[15:0]);
            re_ref = (ar*br - ai*bi + 16384) >>> 15;
            im_ref = (ar*bi + ai*br + 16384) >>> 15;
            expected = {re_ref[15:0], im_ref[15:0]};
            #1;
            if (out !== expected)
                $fatal(1, "a=%h b=%h expected=%h got=%h", a, b, expected, out);
        end
    endtask

    logic [15:0] edge_value [0:6];
    integer i, j, k, m;
    initial begin
        edge_value[0] = 16'h8000;
        edge_value[1] = 16'hc000;
        edge_value[2] = 16'hffff;
        edge_value[3] = 16'h0000;
        edge_value[4] = 16'h0001;
        edge_value[5] = 16'h4000;
        edge_value[6] = 16'h7fff;
        for (i=0; i<7; i=i+1)
            for (j=0; j<7; j=j+1)
                for (k=0; k<7; k=k+1)
                    for (m=0; m<7; m=m+1)
                        check({edge_value[i], edge_value[j]}, {edge_value[k], edge_value[m]});
        repeat (10000) check($urandom, $urandom);
        $display("PASS: 12401 complex products");
        $finish;
    end
endmodule
