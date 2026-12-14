// fft_peripheral.sv is the hardware interface between the ARM processor and the FFT core.
// It lets the ARM’s assembly program control the FFT using ordinary memory reads and writes.
// The FFT core does the calculations. This file tells it which sample to load, when to start, and which result to return.
//
// To load a frame, the ARM writes INDEX, then INPUT, for each of the 32 samples.
// It writes 1 to CONTROL to start the FFT and reads STATUS until done = 1.
// To read a result, it writes the desired bin number to INDEX, then reads OUTPUT.
//
// ARM address   word_addr   Register         Purpose
// 0x600         0           INPUT            One complex sample: 16-bit real + 16-bit imaginary.
// 0x604         1           INDEX            Input sample index or output bin index (0 to 31).
// 0x608         2           CONTROL/STATUS   Write: 1 = start, 2 = rearm. Read: bit 0 = done, bit 1 = busy.
// 0x60C         3           OUTPUT           Result saved by the most recent INDEX write while done = 1.

module fft_peripheral(
    input logic clk, reset, selected, write_enable,
    input logic [1:0] word_addr,     // Selects one of the four registers above.
    input logic [31:0] write_data,   // Word sent by the ARM during a store.
    output logic [31:0] read_data,   // Word returned to the ARM during a load.
    output logic busy, done
);
    logic [31:0] input_reg, output_reg, core_result;
    logic [7:0] index_reg, control_reg;
    logic load_pending;  // High when input_reg holds a sample for the core to load.

    // A store is an ARM write addressed to this peripheral.
    // select_bin is high on every INDEX write, including during input loading.
    wire store = selected && write_enable;
    wire select_bin = store && word_addr == 1;

    // CONTROL bit 0 requests a start. Bit 1 rearms the core for a new frame.
    // A start is accepted only when the core is idle and rearm is low.
    wire start = control_reg[0] && !control_reg[1] && !busy && !done;
    wire rearm = control_reg[1];

    // A 32-point FFT needs only 5 index bits (0 to 31).
    // During readout, use the new index directly from the ARM bus. This lets
    // output_reg capture the requested bin on the same edge that saves the index.
    wire [4:0] core_index = (done && select_bin) ? write_data[4:0] : index_reg[4:0];

    // INDEXED_OUTPUT lets the ARM read the finished bins in any order.
    fft #(.INDEXED_OUTPUT(1)) core(
        .clk(clk),
        .reset(reset || rearm),
        .start(start),
        .load(load_pending),   // Load one sample on the next rising edge.
        .rd_adr(core_index),   // Index used for loading a sample or reading a bin.
        .rd(input_reg),        // Packed complex sample going into the core.
        .wd(core_result),      // Packed complex result coming out of the core.
        .done(done)            // The core raises done when the FFT is complete.
    );

    always_ff @(posedge clk) begin
        if (reset || rearm) begin
            // Clear the interface for a new frame. The core also receives reset.
            input_reg <= 0;
            output_reg <= 0;
            index_reg <= 0;
            control_reg <= 0;
            load_pending <= 0;
            busy <= 0;
        end else begin
            // Clear the previous command and load request. A new ARM write
            // below can set them again for the next clock cycle.
            control_reg <= 0;
            load_pending <= 0;

            if (start) busy <= 1;
            if (done) busy <= 0;

            // INDEX write: remember the index. If the FFT has finished,
            // also save that bin so the ARM can read it from OUTPUT later.
            if (select_bin) begin
                index_reg <= write_data[7:0];
                if (done) output_reg <= core_result;
            end

            // INPUT write: accept a sample while the core is ready for loading.
            // This edge saves the sample; the next edge loads it into the core.
            if (store && word_addr == 0 && !busy && !done && !start) begin
                input_reg <= write_data;
                load_pending <= 1;
            end

            // CONTROL write: save the command bits that drive start and rearm.
            if (store && word_addr == 2) control_reg <= write_data[7:0];
        end
    end

    // ARM read: the address selects which value appears on read_data.
    // This selection is combinational, so it needs no clock edge.
    always_comb
        case (word_addr)
            0: read_data = input_reg;               // Last accepted input sample.
            1: read_data = {24'b0, index_reg};      // Saved 8-bit index, extended to 32 bits.
            2: read_data = {30'b0, busy, done};     // STATUS: bit 1 = busy, bit 0 = done.
            3: read_data = output_reg;              // Saved FFT bin.
        endcase
endmodule