module fft_de0_nano(
    input logic CLOCK_50, PI_RESET, SPI_CS_N, SPI_SCLK, SPI_MOSI,
    output wire SPI_MISO,
    output wire [7:0] LED
);
    // Start in reset after configuration; release synchronously to CLOCK_50.
    logic [2:0] reset_pipe = 3'b111;
    always_ff @(posedge CLOCK_50 or posedge PI_RESET)
        if (PI_RESET) reset_pipe <= 3'b111;
        else reset_pipe <= {reset_pipe[1:0], 1'b0};
    wire reset = reset_pipe[2];

    logic [31:0] pc, instruction, address, write_data, read_data;
    logic mem_write;
    arm cpu(CLOCK_50, reset, pc, instruction, mem_write, address, write_data, read_data);
    logic [31:0] program_rom[0:255];
    initial $readmemh("firmware/fft_service.hex", program_rom);
    assign instruction = program_rom[pc[9:2]];

    wire cs_ram = address[31:10] == 0;
    wire cs_spi = address[31:6] == (32'h400 >> 6);
    wire cs_fft = address[31:4] == (32'h600 >> 4) && address[1:0] == 0;
    logic [31:0] ram[0:255], spi_data, fft_data;
    always_ff @(posedge CLOCK_50)
        if (cs_ram && mem_write) ram[address[9:2]] <= write_data;

    spi_mailbox spi(.clk(CLOCK_50), .reset(reset), .spi_cs_n(SPI_CS_N),
        .spi_sclk(SPI_SCLK), .spi_mosi(SPI_MOSI), .spi_miso(SPI_MISO),
        .cpu_store(cs_spi && mem_write), .cpu_slot(address[5:2]),
        .cpu_data(write_data), .host_data(spi_data));

    logic busy, done;
    fft_peripheral accelerator(.clk(CLOCK_50), .reset(reset), .selected(cs_fft),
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
