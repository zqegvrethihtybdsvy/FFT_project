# V3 — Simple butterfly pipeline for the DE0-Nano FFT

Open **fft.qpf** in the extracted project root. This project targets the DE0-Nano Cyclone IV E **EP4CE22F17C6**. It uses the 50 MHz oscillator and the course Raspberry Pi 3 adapter. The supplied 32-point core computes an unscaled forward FFT with signed 16-bit real and imaginary lanes. The board top is `board/fft_de0_nano.sv`.

## Build and run

1. Use Quartus with Cyclone IV E device support. Open **fft.qpf**, check that **fft_de0_nano** is the top-level entity, and run **Processing → Start Compilation**. From a Quartus command prompt in this directory the equivalent is `quartus_sh --flow compile fft`. The twiddle table and processor instruction ROM ship in the ZIP.
2. Check the Fitter pin-out against the table below and inspect setup and hold slack for **CLOCK_50** in TimeQuest. Compilation generates **output_files/fft.sof**. Use **Tools → Programmer**, USB-Blaster, JTAG, select that file, enable **Program/Configure**, and click **Start**.
3. With the course adapter connected, enable SPI0 on the Pi and provide Python 3, `spidev`, and `RPi.GPIO`. From the extracted project run `python3 pi/fft_demo.py` on the Pi. The script resets the board once using BCM19 and runs a shifted impulse and a mixed complex frame back to back. Each run should report that all 32 bins passed. LED0 stays on after completion until the next rearm. LED1 indicates the brief compute interval.
4. To process your own samples, use `FFTBoard.transform(samples)` in the Pi script. Supply 32 pairs of signed integer component values in FFT input order. Results are complex numbers in raw integer LSB units and natural bin order. For initial tests keep both components within ±511 for growth headroom. There is no stage scaling or overflow flag.

## What changed in V3

Only two synthesis sources changed relative to V2. The ARM interface, firmware, SPI batching, arithmetic, RAM modules, pin assignments and 20 ns clock constraint are the same. The V2 Python driver remains compatible.

- **src/fft.sv** registers the 32-bit operand A and the rounded 32-bit complex product W×B on the same rising edge. The next stage computes A + W×B and A − W×B. The register boundary is after the complete complex multiplier.
- **src/fft_control.sv** delays the two destination addresses and the bank write enables one clock. The read bank uses the current addresses. Reset clears the pending writes, so stale data cannot reach RAM. Loading and indexed result reads bypass the pipeline.

| Clock within each FFT stage | New butterfly | Result written |
|---|---|---|
| 1 | 0 | None |
| 2–16 | 1–15 | 0–14 |
| 17 | None | 15 |

The RAM banks swap only after the final write. On the fifth stage that edge also asserts done. From the rising edge that accepts start to the rising edge that asserts done, V3 takes 5 × 17 = 85 clock periods. At 50 MHz this is 1.70 microseconds versus 1.60 for V2, excluding sample loading and result reads. Simulation checks all 85 clocks. Use simulation/modelsim/debug.do to see the registered operands, write addresses and drain cycle.

## Measuring V3 against V2

V2 reported 47.43 MHz Fmax and −1.082 ns worst setup slack. The V3 objective is to meet the 50 MHz clock. Inspect setup and hold slack at all available corners and record the worst paths. The original ARM-to-RAM paths may still limit timing. A successful SPI benchmark alone cannot establish timing closure. At maximum frequency V3 needs more than 50.39 MHz to beat V2's theoretical minimum compute time. The board clock stays at 50 MHz.

Program each build separately and run the first command on the Pi from the directory containing fft_demo.py. Keep SPI at 500 kHz, SignalTap off and the same compiler settings. The second command checks single and batch on the currently programmed build. It cannot identify which build is loaded.

    python3 fft_demo.py --mode batch --benchmark 100
    python3 fft_demo.py --mode compare --benchmark 100
    python3 fft_demo.py --cosine --plot

In the Quartus Fitter report, record embedded multiplier use in the same units for both versions, logic elements and registers. Check TimeQuest setup and hold slack and maximum clock frequency. If comparing estimated power, use the same activity assumptions. Compare with V2’s 9,351 logic elements, 4,119 registers and six 9-bit multiplier elements. Report the power estimation confidence. SPI traffic is unchanged, so similar Pi frame times are expected.

The benchmark uses a fixed seed (2531) and 32 complex samples per frame, each component in [-128,127]. It times transform() from rearm through unpacking the last bin, counting all mailbox calls including repeated polls. The initial synchronization read, input generation, DFT check, printing and plotting are outside the timed interval. Record median ms/frame, frames per second, median packets/frame and worst component error. A timeout on command 5 or 6 is a reason to check that the new .sof was loaded.

V1, V2 and V3 use four groups starting at indices 0, 8, 16 and 24. Each group takes eight data transactions plus a starting index, opcode, request ID and at least one acknowledgement read. With one poll per request, a whole frame costs 102 five-byte transfers instead of 326 (including RUN and REARM). Extra polls count toward the measured totals.

The V0 archive referenced an absent output_files/fft_spi.stp. SignalTap is disabled here. Use the same setting in the V0 comparison build. For a debug build, select your local .stp in Quartus, enable SignalTap and recompile.

## Data path

The Pi writes a command through SPI. The Lab 5 pipelined ARM core runs **firmware/fft_service.hex**, transfers each sample into the FFT registers, starts the transform and polls completion. For each requested bin the processor selects its index and writes the result back to the SPI mailbox. The Pi driver waits for acknowledgement before reusing the mailbox.

| ARM byte address | Write | Read |
|---|---|---|
| 0x600 | Capture a packed sample and load it at INDEX on the following clock | Last input word |
| 0x604 | Set 8-bit INDEX. After DONE, capture the selected result into OUTPUT on this store. Bits 4..0 select one of 32 entries. | Current index |
| 0x608 | Write 1 to start, 2 to rearm. Command bits clear after one clock. | Bit 0 DONE, bit 1 BUSY |
| 0x60C | Ignored | Stable 32-bit OUTPUT |

The real component occupies bits 31..16 and the imaginary component bits 15..0. To compute another frame, rearm, write all 32 samples and then start. The standalone FFT defaults to its original sequential bin readout. The board wrapper enables indexed output. Both frame memories use registered words with combinational reads to preserve the one butterfly issue per clock within each 16-cycle group.

## Raspberry Pi SPI and SignalTap

The signal mapping comes from the Lab 5 SystemVerilog top and Quartus assignments. Header contacts below are on the **DE0-Nano GPIO header used by the course adapter**, not physical Pi connector numbers. For separate wiring, use the matching 3.3 V signals and a common ground.

| Function | Pi BCM | Course FPGA header contact | FPGA package pin |
|---|---:|---:|---|
| Active-high reset | 19 | 4 | C3 |
| SPI0 CE0, active low | 8 | 14 | D5 |
| SPI0 SCLK | 11 | 16 | A6 |
| SPI0 MISO | 9 | 18 | D6 |
| SPI0 MOSI | 10 | 20 | C6 |

Use mode 0, MSB first, 500 kHz. Keep chip select low for all five bytes of a packet. Set header bit 7 for a write, clear it for a read, and put the slot number in bits 3..0. The remaining four bytes carry a big-endian word. Pi slot numbers 0, 1, 2, 3 correspond to ARM addresses 0x400, 0x404, 0x408, 0x40C. The two directions have separate storage at each slot.

| Slot | Pi writes | Pi reads |
|---:|---|---|
| 0 | New request ID, **last**, after the arguments and operation | Last completed request ID |
| 1 | Operation: 1 load, 2 run and wait, 3 read bin, 4 rearm, 5 load eight, 6 read eight | Unused |
| 2 | Sample or bin index | Unused |
| 3 | Single-mode sample | Single-mode bin |
| 4–11 | Eight packed inputs before op 5 | Eight bins after op 6 acknowledgement |

Slots 4–11 map to CPU addresses 0x410 through 0x42C. For LOAD_BATCH the Pi writes all eight inputs, then the starting index in slot 2, opcode 5 in slot 1 and a new ID in slot 0. For READ_BATCH it sends the starting index, opcode 6 and the ID. The CPU acknowledges after copying all eight results. Only then does the Pi read slots 4–11. The last bin of the final group is in slot 11 (read header 0x0B).

In **Tools → Signal Tap Logic Analyzer**, create an instance, select **CLOCK_50** as the acquisition clock, and add **SPI_CS_N**, **SPI_SCLK**, **SPI_MOSI**, and **SPI_MISO** using Node Finder. Use at least 8192 samples to see a whole 500 kHz packet at 50 MHz. Trigger on the falling edge of **SPI_CS_N**, with most samples after the trigger. Save the .stp, enable it for this project, recompile, program the new .sof, arm SignalTap, and run the Pi demo. Sample data bits on rising SCLK edges. For the shifted impulse in batch mode, the slot-5 write for sample 1 is **85 02 00 FF C0** on MOSI. A slot-5 result read begins with **05** on MOSI and returns the four data bytes on MISO. For the connection to the FFT, use a second acquisition triggered on **cs_fft** and **mem_write** with **address = 0x600**, and inspect **write_data**. Internal names can acquire hierarchy suffixes after synthesis.

## Simulation and verification

From this project root run `vsim -c -do simulation/board/run.do` in a ModelSim/Questa command prompt. The board testbench drives the SPI pins and reset, boots the included CPU ROM, runs two frames in each mode, and checks reverse-ordered batch read requests against fixed-point reference vectors. Success prints **PASS: single and batch SPI, 128 bit-exact complex bins**. It uses no vendor primitive libraries. The original notebook/core simulation remains available via **tutorial_readme.md**.

### V3 regression tests

Run the following from the project root. The Python check uses the standard library and does not access the Pi. Use the optional --write flag only to regenerate the test vectors after a deliberate reference change. The notebook imports fft_reference.py from the project root.

    python3 fft_reference.py

In the ModelSim console from the project root, run these additional tests in sequence (create the work library with vlib work first if missing).

    vlog -sv src/math.sv src/memory.sv src/fft_control.sv src/fft.sv simulation/board/complex_mult_tb.sv simulation/board/fft_core_v3_tb.sv
    vsim -onfinish stop work.complex_mult_tb
    run -all
    quit -sim
    vsim -onfinish stop work.fft_core_v3_tb
    run -all
    quit -sim

Verilator simulation passed 12,401 multiplier cases against a direct four-product expression with wide intermediates and final rounding. The core matched all 3,296 bins over 103 frames, with 85 compute cycles each, including checks of the bank schedule and a separate mid-transform reset test. The SPI board test passed 128 bin checks across both modes. The V2 integer model compared with the floating-point DFT gives maximum component errors of 0.52 LSB for the impulse, 1.23 for the mixed input, 2.00 for the cosine and 2.53 across the 100 seeded random frames. These are simulation and model results. Quartus fit, timing and physical board measurements remain to be collected.

**Firmware rebuild** (only after editing the assembly): assemble with `arm-none-eabi-as -march=armv4t -o fft_service.o firmware/fft_service.s` and extract the text with `arm-none-eabi-objcopy -O binary -j .text fft_service.o fft_service.bin`. Convert each four bytes to a little-endian 32-bit instruction and save one eight-digit hex word per line in `firmware/fft_service.hex`, padding to 256 words with zeros. Recompile Quartus after changing either ROM.
