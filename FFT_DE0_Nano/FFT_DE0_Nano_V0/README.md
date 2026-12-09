# Alec Vercruysse FFT for the DE0-Nano

Open **fft.qpf** in the extracted project root. This project targets the DE0-Nano Cyclone IV E **EP4CE22F17C6**. It uses the 50 MHz oscillator and the course Raspberry Pi 3 adapter. The supplied 32-point core computes an unscaled forward FFT with signed 16-bit real and imaginary lanes. The board top is `board/fft_de0_nano.sv`.

## Build and run

1. Use Quartus with Cyclone IV E device support. Open **fft.qpf**, check that **fft_de0_nano** is the top-level entity, and run **Processing → Start Compilation**. From a Quartus command prompt in this directory the equivalent is `quartus_sh --flow compile fft`. The twiddle table and processor instruction ROM ship in the ZIP.
2. Check the Fitter pin-out against the table below and inspect setup and hold slack for **CLOCK_50** in TimeQuest. Compilation generates **output_files/fft.sof**. Use **Tools → Programmer**, USB-Blaster, JTAG, select that file, enable **Program/Configure**, and click **Start**.
3. With the course adapter connected, enable SPI0 on the Pi and provide Python 3, `spidev`, and `RPi.GPIO`. From the extracted project run `python3 pi/fft_demo.py` on the Pi. The script resets the board once using BCM19 and runs a shifted impulse and a mixed complex frame back to back. Each run should report that all 32 bins passed. LED0 stays on after completion until the next rearm. LED1 indicates the brief compute interval.
4. To process your own samples, use `FFTBoard.transform(samples)` in the Pi script. Supply 32 pairs of signed integer component values in FFT input order. Results are complex numbers in raw integer LSB units and natural bin order. For initial tests keep both components within ±511 for growth headroom. There is no stage scaling or overflow flag.

## Data path

The Pi writes a command through SPI. The Lab 5 pipelined ARM core runs **firmware/fft_service.hex**, transfers each sample into the FFT registers, starts the transform and polls completion. For each requested bin the processor selects its index and writes the result back to the SPI mailbox. The Pi driver waits for acknowledgement before reusing the mailbox.

| ARM byte address | Write | Read |
|---|---|---|
| 0x600 | Capture a packed sample and load it at INDEX on the following clock | Last input word |
| 0x604 | Set 8-bit INDEX. After DONE, capture the selected result into OUTPUT on this store. Bits 4..0 select one of 32 entries. | Current index |
| 0x608 | Write 1 to start, 2 to rearm. Command bits clear after one clock. | Bit 0 DONE, bit 1 BUSY |
| 0x60C | Ignored | Stable 32-bit OUTPUT |

The real component occupies bits 31..16 and the imaginary component bits 15..0. To compute another frame, rearm, write all 32 samples and then start. The standalone FFT defaults to its original sequential bin readout. The board wrapper enables indexed output. Both frame memories use registered words with combinational reads to preserve the original one-butterfly-per-cycle schedule.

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
| 1 | Operation: 1 load, 2 run and wait, 3 read bin, 4 rearm | Unused |
| 2 | Sample or bin index | Unused |
| 3 | Packed complex input | Packed result after read-bin acknowledgement |

In **Tools → Signal Tap Logic Analyzer**, create an instance, select **CLOCK_50** as the acquisition clock, and add **SPI_CS_N**, **SPI_SCLK**, **SPI_MOSI**, and **SPI_MISO** using Node Finder. Use at least 8192 samples to see a whole 500 kHz packet at 50 MHz. Trigger on the falling edge of **SPI_CS_N**, with most samples after the trigger. Save the .stp, enable it for this project, recompile, program the new .sof, arm SignalTap, and run the Pi demo. Sample data bits on rising SCLK edges. For the shifted impulse, the slot-3 write for sample 1 is **83 02 00 FF C0** on MOSI. A slot-3 result read begins with **03** on MOSI and returns the four data bytes on MISO. For the connection to the FFT, use a second acquisition triggered on **cs_fft** and **mem_write** with **address = 0x600**, and inspect **write_data**. Internal names can acquire hierarchy suffixes after synthesis.

## Simulation and verification

From this project root run `vsim -c -do simulation/board/run.do` in a ModelSim/Questa command prompt. The board testbench drives the SPI pins and reset, boots the included CPU ROM, executes two frames, and reads all 64 bins out of order against fixed-point reference vectors. Success prints **PASS: 2 SPI frames, 64 bit-exact complex bins**. It uses no vendor primitive libraries. The original notebook/core simulation remains available via **tutorial_readme.md**.

The packaged firmware was assembled for ARMv4T in ARM mode. Its instruction-level behavior and the Pi driver were checked with an MMIO/FFT software model. Against a direct floating-point DFT, the maximum real-or-imaginary component errors were 0.73 and 2.26 LSB for the two demo inputs. RTL simulation, Quartus fit and timing closure, FPGA programming, and physical SignalTap capture still require verification with the tools and hardware.

**Firmware rebuild** (only after editing the assembly): assemble with `arm-none-eabi-as -march=armv4t -o fft_service.o firmware/fft_service.s` and extract the text with `arm-none-eabi-objcopy -O binary -j .text fft_service.o fft_service.bin`. Convert each four bytes to a little-endian 32-bit instruction and save one eight-digit hex word per line in `firmware/fft_service.hex`, padding to 256 words with zeros. Recompile Quartus after changing either ROM.
