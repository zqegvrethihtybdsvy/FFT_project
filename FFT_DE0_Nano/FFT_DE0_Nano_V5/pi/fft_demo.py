"""Run 32-point transforms with single or batched SPI requests on the course Pi 3 / DE0-Nano connection."""
import math
import cmath
import time
import random
import statistics



#Slot 0 : doorbell sequence,   A counter used to synchronize both sides → Pi writes a new number to say "I just left a command, go execute it," and the FPGA echoes that same number back when it is "Done."
#Slot 1 : command,             The Pi writes a command number to tell the FPGA what to do next → A number telling the FPGA what to do: 1 = Load 1 sample, 2 = Run FFT, 3 = Read 1 output, 4 = Reset/Rearm, 5 = Load 8 samples, 6 = Read 8 outputs.
#Slot 2 : starting index,      Tells the FPGA where in the 32-element array to read/write → Exact index (0..31) when batch = false, or the starting offset of the 8-sample block: 0 (0..7), 8 (8..15), 16 (16..23), 24 (24..31) when batch = true (the ARM firmware adds +0..7 automatically as it loops through slots 4-11).
#Slot 3 : 32 bit sample        Used when batch = false
#slot 4 to BATCH_SIZE-1 : BATCH_SIZE word buffer:    Used when batch = true, the Pi writes 8 samples to slots 4-11, then tells the FPGA to load them all at once. The FPGA will write 8 outputs to slots 4-11, then the Pi reads them all at once.

N = 32
BATCH_SIZE = 8
FIRST_SLOT = 4
LOAD_BATCH, READ_BATCH = 5, 6
LOAD, RUN, READ, REARM = 1, 2, 3, 4



def pack(re, im):
    # Pack two signed 16-bit integers into a single 32-bit unsigned integer, first 16 bits are the real part and last 16 bits are the imaginary part.
    return ((re & 0xFFFF) << 16) | (im & 0xFFFF)


def signed16(x):
    # onverts an unsigned 16-bit integer back into a Python signed two's-complement integer
    return (x & 0x7FFF) - (x & 0x8000)


class FFTBoard: # Manages the SPI communication handshake and data transfers between the Raspberry Pi and the FPGA's soft-core ARM processor
    def __init__(self, spi):
        self.spi = spi                     
        self.packets = 0                    # Count of SPI packets sent since the object was created
        self.sequence = self.read_slot(0)   #dorrbell sequence

    def write_slot(self, slot, value): #Write One 32-Bit Register
        # Send 5 bytes over SPI:
        #   Byte 0:   0x80 | slot  → MSB = 1 (Write mode) + target slot index (0..11)
        #   Bytes 1-4: 32-bit value split into 4 bytes (big-endian: most significant byte first)
        self.packets += 1
        self.spi.xfer2([0x80 | slot, *value.to_bytes(4, 'big')])

    def read_slot(self, slot): #Read One 32-Bit Register
        # Send 5 bytes over SPI:
        #   Byte 0:   slot         → MSB = 0 (Read mode) + target slot index (0..11)
        #   Bytes 1-4: four dummy 0s to generate 32 SPI clock pulses so the FPGA can shift out its 32-bit reply
        self.packets += 1
        reply = self.spi.xfer2([slot, 0, 0, 0, 0])
        # Ignore reply[0] (received while sending Byte 0) and rebuild the 32-bit integer from reply[1..4]
        return int.from_bytes(bytes(reply[1:]), 'big')

    def request(self, operation, index=None, sample=None): # Execute One Command Handshake
        # 1. Load optional arguments into their dedicated mailbox slots
        if index is not None:
            self.write_slot(2, index) # Slot 2: sample index (0..31) or batch start offset (0, 8, 16, 24)
        if sample is not None:
            self.write_slot(3, sample) # Slot 3: single 32-bit packed sample (used when batch=False)
        
        # 2. Write the command opcode (LOAD, RUN, READ, REARM, LOAD_BATCH, or READ_BATCH) into Slot 1
        self.write_slot(1, operation)

        # 3. Ring the doorbell: increment sequence (wrapping at 32 bits) and write it to Slot 0
        #    This signals the soft-core ARM CPU that a new command is ready to execute
        self.sequence = (self.sequence + 1) & 0xFFFFFFFF
        self.write_slot(0, self.sequence)

        # 4. Poll Slot 0 until the ARM CPU finishes the command and echoes self.sequence back
        deadline = time.monotonic() + 1
        while self.read_slot(0) != self.sequence:
            # Raise a TimeoutError if no reply arrives within 1 second
            if time.monotonic() >= deadline:
                raise TimeoutError(f'No acknowledgement for operation {operation}, index {index}. '
                                   'Check the programmed firmware. Batch mode needs a V1, V2 or V3 .sof.')

    def transform(self, samples, *, batch=True): # Run a Full 32-Point FFT
        if len(samples) != N:
            raise ValueError('Expected exactly 32 complex samples')

        # Reset/rearm the FFT coprocessor before loading a new 32-sample frame
        self.request(REARM)

        # --- PHASE 1: Load all 32 input samples into the FPGA's internal RAM ---
        if batch:
            # Send 32 samples in 4 chunks of 8 (start = 0, 8, 16, 24)
            for start in range(0, N, BATCH_SIZE):
                # Fill Slots 4..11 with 8 packed complex samples
                for offset in range(BATCH_SIZE):  
                    self.write_slot(FIRST_SLOT + offset, pack(*samples[start + offset]))
                # Trigger 1 handshake so the ARM CPU copies Slots 4..11 into RAM[start .. start+7]
                self.request(LOAD_BATCH, start)
        else:
            # Single mode: load all 32 samples one by one (1 handshake per sample)
            for index, sample in enumerate(samples):
                self.request(LOAD, index, pack(*sample))

        # --- PHASE 2: Run the 5-stage 32-point FFT on the FPGA ---
        self.request(RUN)

        # --- PHASE 3: Read all 32 output frequency bins back from the FPGA ---
        words = []
        if batch:
            # Read 32 bins in 4 chunks of 8 (start = 0, 8, 16, 24)
            for start in range(0, N, BATCH_SIZE):

                # Ask the ARM CPU to copy RAM[start .. start+7] into Slots 4..11
                self.request(READ_BATCH, start)

                # Read all 8 output words from Slots 4..11
                for offset in range(BATCH_SIZE):
                    words.append(self.read_slot(FIRST_SLOT + offset))
        else:
            # Single mode: request and read each of the 32 bins individually via Slot 3
            for index in range(N):
                self.request(READ, index)
                words.append(self.read_slot(3))

        # Unpack each 32-bit word into complex(Real = upper 16 bits, Imag = lower 16 bits)
        return [complex(signed16(w >> 16), signed16(w)) for w in words]


def demo_frames():
    impulse = [(0, 0)] * N
    impulse[1] = (512, -64)
    mixed = [((i * 19) % 97 - 48, (i * 13) % 71 - 35) for i in range(N)]
    return [('shifted impulse', impulse), ('mixed complex samples', mixed)]


def check_accuracy(name, samples, bins):
    # Compare in integer LSB units; V2 and V3 round each reconstructed complex component.
    # 1. Compute the exact floating-point 32-point DFT in Python as a mathematical reference
    expected = [sum(complex(*s) * cmath.exp(-2j * cmath.pi * k * n / N)
                    for n, s in enumerate(samples)) for k in range(N)]

    # 2. For each of the 32 bins, find the larger of the Real error or Imaginary error (in LSBs)
    errors = [max(abs((b - e).real), abs((b - e).imag)) for b, e in zip(bins, expected)]

    # 3. Find the bin index (0..31) that had the largest error
    worst = max(range(N), key=errors.__getitem__)

    # 4. Fail if the error exceeds 8 LSBs (small errors <= 8 LSBs are normal due to fixed-point rounding)
    if errors[worst] > 8:
        raise ValueError(f'{name}, bin {worst}: FPGA {bins[worst]}, reference {expected[worst]}')
    return errors[worst]


def verify(name, samples, bins):
    # Run the accuracy check (raises ValueError if > 8 LSB) and print the worst-case error
    error = check_accuracy(name, samples, bins)
    print(f'{name}: all 32 bins passed, maximum component error {error:.2f} LSB')


def benchmark(board, mode, count):
    # Use a fixed seed (2531) so every benchmark run tests the exact same random frames
    rng = random.Random(2531)

    # Select which mode(s) to measure: just 'single', just 'batch', or both ('compare')
    modes = ['single', 'batch'] if mode == 'compare' else [mode]

    # Lists/trackers to record latency, SPI packet count, and max LSB error per mode
    timings = {m: [] for m in modes}
    packets = {m: [] for m in modes}
    worst = {m: 0.0 for m in modes}

    for i in range(count):
        # Generate 32 random complex samples with Re, Im in [-128, 127]
        samples = [(rng.randint(-128, 127), rng.randint(-128, 127)) for _ in range(N)]
        results = {}

        # Alternate order to distribute warm-up and system-load effects.
        # (Even frames run single → batch; odd frames run batch → single)
        for m in (modes if i % 2 == 0 else modes[::-1]):
            before = board.packets                          # Snapshot total SPI packets sent so far
            start = time.perf_counter()                     # Start high-resolution timer
            bins = board.transform(samples, batch=(m == 'batch'))
            elapsed = time.perf_counter() - start           # Measure total frame round-trip time

            timings[m].append(elapsed)
            packets[m].append(board.packets - before)       # Packets used for this single frame
            results[m] = bins
            worst[m] = max(worst[m], check_accuracy(f'{m} frame {i}', samples, bins))

        # In compare mode, verify that batching produces the exact same bits as single mode
        if mode == 'compare' and results['single'] != results['batch']:
            for k, (single, batch) in enumerate(zip(results['single'], results['batch'])):
                if single != batch:
                    raise ValueError(f'Frame {i}, bin {k}: single {single}, batch {batch}')

    # Print median latency (ms/frame), throughput (frames/s), median SPI packets, and worst LSB error
    for m in modes:
        print(f'{m}: {count} frames, median {1000*statistics.median(timings[m]):.3f} ms/frame, '
              f'{count/sum(timings[m]):.2f} frames/s, median {statistics.median(packets[m]):g} '
              f'packets/frame, worst error {worst[m]:.2f} LSB')

    # Calculate and print how many times faster batch mode is compared to single mode
    if mode == 'compare':
        speedup = statistics.median(timings['single']) / statistics.median(timings['batch'])
        print(f'PASS: {N*count} bins bit-identical. Median speedup {speedup:.2f}x.')

def save_plot(frames):
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt

    fig, axes = plt.subplots(2, len(frames), figsize=(11, 6), sharex=True, squeeze=False)
    for col, (name, bins) in enumerate(frames):
        top, bottom = axes[:, col]
        top.set_title(name)
        top.plot([v.real for v in bins], "o-", markersize=3, label="Real")
        top.plot([v.imag for v in bins], "s--", markersize=3, label="Imaginary")
        top.legend()
        bottom.bar(range(len(bins)), [abs(v) for v in bins], color="teal")
        bottom.set_title("Spectre d’amplitude |X[k]|")
        for ax in (top, bottom):
            ax.set_xlabel("Indice de fréquence k")
            ax.set_xticks([0, 4, 8, 12, 16, 20, 24, 28, 31])
            ax.tick_params(axis="x", labelbottom=True)
    axes[0, 0].set_ylabel("Component (LSB)")
    axes[1, 0].set_ylabel("Magnitude (LSB)")
    fig.tight_layout()
    fig.savefig("fft_results.png", dpi=180)
    plt.close(fig)
    print("Saved fft_results.png")


def save_cosine_plot(samples, bins):
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt

    fig, (left, right) = plt.subplots(1, 2, figsize=(10, 4))
    left.plot([re for re, im in samples], "x-")
    left.set(title="Cosinus envoyé au FPGA", xlabel="Indice temporel n", ylabel="Amplitude (LSB)")
    right.plot([v.real for v in bins], "x-", label="Partie réelle")
    right.plot([v.imag for v in bins], "+--", label="Partie imaginaire")
    right.set(title="FFT lue sur le FPGA", xlabel="Indice de fréquence k", ylabel="Composante (LSB)")
    right.legend()
    for ax in (left, right):
        ax.set_xticks([0, 1, 8, 16, 24, 31] if ax is right else [0, 8, 16, 24, 31])
    fig.tight_layout()
    fig.savefig("fft_cosine.png", dpi=180)
    plt.close(fig)
    print("Saved fft_cosine.png")


def main():
    import argparse
    parser = argparse.ArgumentParser()
    parser.add_argument("--plot", action="store_true", help="Save the measured FFTs to fft_results.png")
    parser.add_argument("--cosine", action="store_true", help="Run the notebook cosine test (with --plot: save fft_cosine.png)")
    parser.add_argument("--mode", choices=["batch", "single", "compare"], default="batch",
                        help="Default batch. Use single on V0, or compare on V1, V2 or V3 with --benchmark.")
    parser.add_argument("--benchmark", type=int, metavar="FRAMES",
                        help="Time seeded random frames and count SPI packets.")
    args = parser.parse_args()
    if args.benchmark is not None and (args.benchmark < 1 or args.plot or args.cosine):
        parser.error("--benchmark requires a positive frame count and runs without --plot or --cosine")
    if args.mode == "compare" and args.benchmark is None:
        parser.error("--mode compare requires --benchmark FRAMES")
    tests = demo_frames()
    if args.cosine:
        cosine = [(int(1023 * math.cos(2 * math.pi * n / N)), 0) for n in range(N)]
        tests = [("Cosinus du notebook", cosine)]
    frames = []
    import spidev
    import RPi.GPIO as GPIO
    spi = spidev.SpiDev()
    GPIO.setmode(GPIO.BCM)
    try:
        spi.open(0, 0)
        spi.mode = 0
        spi.max_speed_hz = 15_000_000
        GPIO.setup(19, GPIO.OUT, initial=GPIO.HIGH)
        time.sleep(0.01)
        GPIO.output(19, GPIO.LOW)
        time.sleep(0.01)
        board = FFTBoard(spi)
        if args.benchmark:
            benchmark(board, args.mode, args.benchmark)
            return
        for name, samples in tests:
            before = board.packets
            bins = board.transform(samples, batch=(args.mode == "batch"))
            print(f'{args.mode}: {board.packets - before} SPI packets')
            print(f'\n{name}')
            print('bin     real     imag')
            for k, value in enumerate(bins):
                print(f'{k:3d} {int(value.real):8d} {int(value.imag):8d}')
            verify(name, samples, bins)
            if args.plot:
                frames.append((name, bins))
    finally:
        spi.close()
        GPIO.cleanup(19)
    if args.plot:
        if args.cosine:
            save_cosine_plot(cosine, frames[0][1])
        else:
            save_plot(frames)


if __name__ == '__main__':
    main()
