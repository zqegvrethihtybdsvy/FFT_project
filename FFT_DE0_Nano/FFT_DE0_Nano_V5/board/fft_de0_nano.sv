// Top-level module for the DE0-Nano FPGA.
// The ARM runs the firmware that moves samples from the SPI mailbox to the FFT
// and copies the results back. This module connects those blocks and routes
// each ARM memory access to the block selected by its address.

module fft_de0_nano(
    input logic CLOCK_50,   // 50 MHz clock from the DE0-Nano board.
    input logic PI_RESET,   // Active-high reset requested by the Raspberry Pi.
    input logic SPI_CS_N,   // The Pi selects the mailbox by driving this pin low.
    input logic SPI_SCLK,   // SPI clock supplied by the Pi during a transfer.
    input logic SPI_MOSI,   // Serial data from the Pi to the FPGA.
    output wire SPI_MISO,   // Serial data from the FPGA to the Pi.
    output wire [7:0] LED
);

    // --- 1. System clock and reset ---

    // In V5, the PLL is configured to generate 94 MHz from CLOCK_50.
    // sys_clk drives the ARM, the mailbox logic, and the FFT accelerator.
    wire sys_clk, pll_locked;
    system_pll system_clock(.ref_clk(CLOCK_50), .reset(PI_RESET),
                            .sys_clk(sys_clk), .locked(pll_locked));

    // Assert reset immediately if the Pi requests it or the PLL loses lock.
    wire reset_request = PI_RESET || !pll_locked;
    logic [2:0] reset_pipe = 3'b111;

    // Once reset_request goes low, each rising edge shifts in one zero:
    // 111 -> 110 -> 100 -> 000. The system leaves reset on the third edge.
    always_ff @(posedge sys_clk or posedge reset_request)
        if (reset_request) reset_pipe <= 3'b111;
        else reset_pipe <= {reset_pipe[1:0], 1'b0};

    wire reset = reset_pipe[2];

    // --- 2. ARM processor and program ROM ---

    // pc is the byte address of an instruction. address is the byte address
    // of a data access. Both come from the ARM and serve different purposes.
    logic [31:0] pc, instruction, address, write_data, read_data;
    logic mem_write;  // High when the ARM executes a store on its data bus.

    arm cpu(sys_clk, reset, pc, instruction, mem_write, address, write_data, read_data);

    // The ROM holds 256 instruction words assembled from fft_service.s.
    logic [31:0] program_rom[0:255];
    initial $readmemh("firmware/fft_service.hex", program_rom);

    // Each instruction occupies 4 bytes. Dropping pc[1:0] gives the word index.
    // Example: pc = 0x08 selects program_rom[2].
    assign instruction = program_rom[pc[9:2]];

    // --- 3. ARM data address decoding ---

    // cs means "chip select". The upper address bits select a block;
    // the lower bits select a word or register inside that block.
    wire cs_ram = address[31:10] == 0;                  // 0x000 to 0x3FF: data RAM
    wire cs_spi = address[31:6] == (32'h400 >> 6);      // 0x400 to 0x43F: SPI mailbox
    wire cs_fft = address[31:4] == (32'h600 >> 4)       // FFT register block
                  && address[1:0] == 0;                 // Accept 0x600, 0x604, 0x608, 0x60C.

    logic [31:0] ram[0:255], spi_data, fft_data;

    // The ARM has 256 words of data RAM, separate from its instruction ROM.
    // A store to this address range writes one word on the rising clock edge.
    always_ff @(posedge sys_clk)
        if (cs_ram && mem_write) ram[address[9:2]] <= write_data;

    // --- 4. SPI mailbox: Raspberry Pi <-> ARM ---

    // The Pi accesses the mailbox through the four SPI pins. The ARM accesses
    // it one 32-bit word at a time. address[5:2] selects one of its 16 slots.
    // Example: an ARM read at 0x410 reads slot 4, since 0x410 = 0x400 + 4*4.
    spi_mailbox spi(
        .clk(sys_clk), .reset(reset),
        .spi_cs_n(SPI_CS_N), .spi_sclk(SPI_SCLK),
        .spi_mosi(SPI_MOSI), .spi_miso(SPI_MISO),
        .cpu_store(cs_spi && mem_write),  // Store only when the ARM writes to the mailbox.
        .cpu_slot(address[5:2]),
        .cpu_data(write_data),            // Word the ARM writes for the Pi to retrieve.
        .host_data(spi_data)              // Word from the Pi that the ARM can read.
    );

    // --- 5. FFT peripheral: ARM <-> FFT core ---

    // address[3:2] selects one of four registers:
    // 0 = INPUT, 1 = INDEX, 2 = CONTROL (write) / STATUS (read), 3 = OUTPUT.
    // Example: writing 1 to 0x608 selects register 2 and requests an FFT start.
    logic busy, done;
    fft_peripheral accelerator(
        .clk(sys_clk), .reset(reset), .selected(cs_fft),
        .write_enable(mem_write), .word_addr(address[3:2]),
        .write_data(write_data), .read_data(fft_data),
        .busy(busy), .done(done)
    );

    // --- 6. Status LEDs and ARM read data ---

    assign LED = {6'b0, busy, done};  // LED[1] = busy, LED[0] = done.

    // On an ARM load, return the value from the addressed block.
    // This selection is combinational: read_data follows the selected source.
    always_comb begin
        if (cs_ram)      read_data = ram[address[9:2]];
        else if (cs_spi) read_data = spi_data;
        else if (cs_fft) read_data = fft_data;
        else             read_data = 0;  // No block is mapped to this address.
    end

endmodule