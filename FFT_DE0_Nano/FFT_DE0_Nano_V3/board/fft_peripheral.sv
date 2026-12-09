module fft_peripheral(
    input logic clk, reset, selected, write_enable,
    input logic [1:0] word_addr,
    input logic [31:0] write_data,
    output logic [31:0] read_data,
    output logic busy, done
);
    logic [31:0] input_reg, output_reg, core_result;
    logic [7:0] index_reg, control_reg;
    logic load_pending;
    wire store = selected && write_enable;
    wire select_bin = store && word_addr == 1;
    wire start = control_reg[0] && !control_reg[1] && !busy && !done;
    wire rearm = control_reg[1];
    // Capture the new result on the edge that accepts an INDEX store.
    wire [4:0] core_index = (done && select_bin) ? write_data[4:0] : index_reg[4:0];

    fft #(.INDEXED_OUTPUT(1)) core(
        .clk(clk), .reset(reset || rearm), .start(start),
        .load(load_pending), .rd_adr(core_index), .rd(input_reg),
        .wd(core_result), .done(done)
    );

    always_ff @(posedge clk) begin
        if (reset || rearm) begin
            input_reg <= 0;
            output_reg <= 0;
            index_reg <= 0;
            control_reg <= 0;
            load_pending <= 0;
            busy <= 0;
        end else begin
            control_reg <= 0;
            load_pending <= 0;
            if (start) busy <= 1;
            if (done) busy <= 0;
            if (select_bin) begin
                index_reg <= write_data[7:0];
                if (done) output_reg <= core_result;
            end
            if (store && word_addr == 0 && !busy && !done && !start) begin
                input_reg <= write_data;
                load_pending <= 1;
            end
            if (store && word_addr == 2) control_reg <= write_data[7:0];
        end
    end

    always_comb
        case (word_addr)
            0: read_data = input_reg;
            1: read_data = {24'b0, index_reg};
            2: read_data = {30'b0, busy, done};
            3: read_data = output_reg;
        endcase
endmodule
