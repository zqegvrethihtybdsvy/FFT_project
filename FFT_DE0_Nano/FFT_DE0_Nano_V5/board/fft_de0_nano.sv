module fft_de0_nano(
    input logic CLOCK_50, PI_RESET, SPI_CS_N, SPI_SCLK, SPI_MOSI,
    output wire SPI_MISO,
    output wire [7:0] LED
);
    wire sys_clk, pll_locked;
    system_pll system_clock(.ref_clk(CLOCK_50), .reset(PI_RESET),
                            .sys_clk(sys_clk), .locked(pll_locked));

    // Assert reset immediately on external reset or loss of lock.
    // Release only after three rising edges of the locked system clock.
    wire reset_request = PI_RESET || !pll_locked;
    logic [2:0] reset_pipe = 3'b111;
    always_ff @(posedge sys_clk or posedge reset_request)
        if (reset_request) reset_pipe <= 3'b111;
        else reset_pipe <= {reset_pipe[1:0], 1'b0};
    wire reset = reset_pipe[2];

    logic [31:0] pc, instruction, address, write_data, read_data;
    logic mem_write;
    arm cpu(sys_clk, reset, pc, instruction, mem_write, address, write_data, read_data);
    logic [31:0] program_rom[0:255];
    initial $readmemh("firmware/fft_service.hex", program_rom);
    assign instruction = program_rom[pc[9:2]];

    wire cs_ram = address[31:10] == 0;
    wire cs_spi = address[31:6] == (32'h400 >> 6);
    wire cs_fft = address[31:4] == (32'h600 >> 4) && address[1:0] == 0;
    logic [31:0] ram[0:255], spi_data, fft_data;
    always_ff @(posedge sys_clk)
        if (cs_ram && mem_write) ram[address[9:2]] <= write_data;

    spi_mailbox spi(.clk(sys_clk), .reset(reset), .spi_cs_n(SPI_CS_N),
        .spi_sclk(SPI_SCLK), .spi_mosi(SPI_MOSI), .spi_miso(SPI_MISO),
        .cpu_store(cs_spi && mem_write), .cpu_slot(address[5:2]),
        .cpu_data(write_data), .host_data(spi_data));

    logic busy, done;
    fft_peripheral accelerator(.clk(sys_clk), .reset(reset), .selected(cs_fft),
        .write_enable(mem_write), .word_addr(address[3:2]), .write_data(write_data),
        .read_data(fft_data), .busy(busy), .done(done));

    assign LED = {6'b0, busy, done};
    always_comb begin
        if (cs_ram) read_data = ram[address[9:2]];
        else if (cs_spi) read_data = spi_data;
        else if (cs_fft) read_data = fft_data;
        else read_data = 0;
    end
endmodule
