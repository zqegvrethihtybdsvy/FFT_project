// Fixed 50 MHz reference on the DE0-Nano. Recompile after changing the target.
module system_pll (
    input  wire ref_clk,
    input  wire reset,
    output wire sys_clk,
    output wire locked
);
    localparam integer SYSTEM_CLOCK_MHZ = 90;  
    wire [4:0] pll_clocks;

    altpll #(
        .intended_device_family("Cyclone IV E"),
        .operation_mode("NORMAL"),
        .pll_type("AUTO"),
        .compensate_clock("CLK0"),
        .inclk0_input_frequency(20000),  // 50 MHz period in ps
        .clk0_multiply_by(SYSTEM_CLOCK_MHZ),
        .clk0_divide_by(50),
        .clk0_duty_cycle(50),
        .clk0_phase_shift("0"),
        .width_clock(5),
        .port_inclk0("PORT_USED"),
        .port_clk0("PORT_USED"),
        .port_areset("PORT_USED"),
        .port_locked("PORT_USED")
    ) pll (
        .inclk({1'b0, ref_clk}),
        .areset(reset),
        .pllena(1'b1),
        .pfdena(1'b1),
        .clkena(6'b111111),
        .extclkena(4'b1111),
        .clkswitch(1'b0),
        .clk(pll_clocks),
        .locked(locked)
    );
    assign sys_clk = pll_clocks[0];
endmodule
