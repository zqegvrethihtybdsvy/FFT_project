// Lab 5 wire format: one header byte and one big-endian word, SPI mode 0.
// The host commits on the 40th rising edge. Partial packets have no effect.
module spi_mailbox(
    input logic clk, reset, spi_cs_n, spi_sclk, spi_mosi,
    output logic spi_miso,
    input logic cpu_store,
    input logic [3:0] cpu_slot,
    input logic [31:0] cpu_data,
    output logic [31:0] host_data
);
    logic [31:0] from_pi[0:15], to_pi[0:15];
    assign host_data = from_pi[cpu_slot];

    logic [1:0] cs_pipe, sclk_pipe, mosi_pipe;
    logic previous_sclk;
    always_ff @(posedge clk) begin
        cs_pipe <= {cs_pipe[0], spi_cs_n};
        sclk_pipe <= {sclk_pipe[0], spi_sclk};
        mosi_pipe <= {mosi_pipe[0], spi_mosi};
        previous_sclk <= sclk_pipe[1];
    end

    logic [5:0] count;
    logic [7:0] header;
    logic [31:0] incoming, outgoing;
    integer i;
    always_ff @(posedge clk) begin
        if (reset) begin
            count <= 0;
            outgoing <= 0;
            header <= 0;
            incoming <= 0;
            for (i=0; i<16; i=i+1) begin
                from_pi[i] <= 0;
                to_pi[i] <= 0;
            end
        end else begin
            if (cpu_store) to_pi[cpu_slot] <= cpu_data;
            if (cs_pipe[1]) begin
                count <= 0;
                outgoing <= 0;
            end else if (sclk_pipe[1] && !previous_sclk && count < 40) begin
                count <= count + 1'b1;
                if (count < 8)
                    header <= {header[6:0], mosi_pipe[1]};
                else begin
                    incoming <= {incoming[30:0], mosi_pipe[1]};
                    if (count == 39 && header[7])
                        from_pi[header[3:0]] <= {incoming[30:0], mosi_pipe[1]};
                end
            end else if (!sclk_pipe[1] && previous_sclk) begin
                if (count == 8) outgoing <= to_pi[header[3:0]];
                else outgoing <= outgoing << 1;
            end
        end
    end
    assign spi_miso = spi_cs_n ? 1'bz : outgoing[31];
endmodule
