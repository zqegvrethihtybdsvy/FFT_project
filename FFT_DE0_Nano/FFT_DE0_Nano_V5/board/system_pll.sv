// Fixed 50 MHz reference on the DE0-Nano. Recompile after changing the target.
// Wraps Intel's hardware Phase-Locked Loop (altpll) to step up the onboard 50 MHz
// crystal clock into a clean, phase-aligned 90 MHz system clock for the CPU and FFT core.
module system_pll (
    input  wire ref_clk,
    input  wire reset,
    output wire sys_clk,
    output wire locked //Status flag: 0 while the PLL is starting up or unstable, and 1 once sys_clk has stabilized at 90 MHz.
);
    localparam integer SYSTEM_CLOCK_MHZ = 90;  

    // altpll outputs a 5-bit clock bus (CLK0..CLK4); we only use bit 0 (CLK0)
    wire [4:0] pll_clocks;

    // Instantiate Intel's Cyclone IV hardware PLL function
    altpll #(
        // --- Target FPGA & Clock Skew Compensation ---
        .intended_device_family("Cyclone IV E"),    // Target chip family on the DE0-Nano (EP4CE22)
        .operation_mode("NORMAL"),                  // Compensates internal routing delay for standard logic
        .pll_type("AUTO"),                          // Lets Quartus pick an available hardware PLL block
        .compensate_clock("CLK0"),                  // Aligns CLK0 phase with the global clock network

        // --- Frequency Multiplication Math: f_out = 50 MHz * (90 / 50) = 90 MHz ---
        .inclk0_input_frequency(20000),             // Input period in picoseconds: 20,000 ps = 20 ns = 50 MHz
        .clk0_multiply_by(SYSTEM_CLOCK_MHZ),        // Multiplier factor (90)
        .clk0_divide_by(50),                        // Divider factor (50) — cancels out the 50 MHz input

        // --- Output Waveform Shaping ---
        .clk0_duty_cycle(50),                       // 50% duty cycle (symmetric square wave: half high, half low)
        .clk0_phase_shift("0"),                     // 0 ps phase shift relative to ref_clk

        // --- Bus Width & Active Port Declarations ---
        .width_clock(5),                            // Width of the output clock bus (5 clock outputs)
        .port_inclk0("PORT_USED"),                  // Primary clock input (inclk[0]) is active
        .port_clk0("PORT_USED"),                    // Primary clock output (clk[0]) is active
        .port_areset("PORT_USED"),                  // Asynchronous reset port is active
        .port_locked("PORT_USED")                   // Lock status indicator port is active
    ) pll (
        // --- Clock Input & Reset ---
        .inclk({1'b0, ref_clk}),                    // Dual-clock input bus: bit 1 unused (0), bit 0 = 50 MHz ref_clk
        .areset(reset),                             // Connects module reset to the PLL's asynchronous reset

        // --- Control Signals (Tied to Permanent Active/Default States) ---
        .pllena(1'b1),                              // Keep the PLL permanently enabled
        .pfdena(1'b1),                              // Keep the Phase-Frequency Detector permanently enabled
        .clkena(6'b111111),                         // Enable all internal clock output counters
        .extclkena(4'b1111),                        // Enable all external clock output counters
        .clkswitch(1'b0),                           // Disable dynamic clock switching (always use inclk[0])

        // --- Outputs ---
        .clk(pll_clocks),                           // 5-bit output clock bus from the PLL
        .locked(locked)                             // Goes high (1) once the 90 MHz clock is phase-locked
    );

    // Route primary PLL output (CLK0) to the module's sys_clk output port
    assign sys_clk = pll_clocks[0];
endmodule