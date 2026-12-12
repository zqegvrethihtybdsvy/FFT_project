"""Run 32-point transforms with single or batched SPI requests on the course Pi 3 / DE0-Nano connection."""
import math
import cmath
import time
import random
import statistics

N = 32
BATCH_SIZE = 8
FIRST_SLOT = 4
LOAD_BATCH, READ_BATCH = 5, 6
LOAD, RUN, READ, REARM = 1, 2, 3, 4


def pack(re, im):
    return ((re & 0xFFFF) << 16) | (im & 0xFFFF)


def signed16(x):
    return (x & 0x7FFF) - (x & 0x8000)


class FFTBoard:
    def __init__(self, spi):
        self.spi = spi
        self.packets = 0
        self.sequence = self.read_slot(0)

    def write_slot(self, slot, value):
        self.packets += 1
        self.spi.xfer2([0x80 | slot, *value.to_bytes(4, 'big')])

    def read_slot(self, slot):
        self.packets += 1
        reply = self.spi.xfer2([slot, 0, 0, 0, 0])
        return int.from_bytes(bytes(reply[1:]), 'big')

    def request(self, operation, index=None, sample=None):
        if index is not None:
            self.write_slot(2, index)
        if sample is not None:
            self.write_slot(3, sample)
        self.write_slot(1, operation)
        self.sequence = (self.sequence + 1) & 0xFFFFFFFF
        self.write_slot(0, self.sequence)
        deadline = time.monotonic() + 1
        while self.read_slot(0) != self.sequence:
            if time.monotonic() >= deadline:
                raise TimeoutError(f'No acknowledgement for operation {operation}, index {index}. '
                                   'Check the programmed firmware. Batch mode needs a V1, V2 or V3 .sof.')

    def transform(self, samples, *, batch=True):
        if len(samples) != N:
            raise ValueError('Expected exactly 32 complex samples')
        self.request(REARM)
        if batch:
            for start in range(0, N, BATCH_SIZE):
                for offset in range(BATCH_SIZE):
                    self.write_slot(FIRST_SLOT + offset, pack(*samples[start + offset]))
                self.request(LOAD_BATCH, start)
        else:
            for index, sample in enumerate(samples):
                self.request(LOAD, index, pack(*sample))
        self.request(RUN)
        words = []
        if batch:
            for start in range(0, N, BATCH_SIZE):
                self.request(READ_BATCH, start)
                for offset in range(BATCH_SIZE):
                    words.append(self.read_slot(FIRST_SLOT + offset))
        else:
            for index in range(N):
                self.request(READ, index)
                words.append(self.read_slot(3))
        return [complex(signed16(w >> 16), signed16(w)) for w in words]


def demo_frames():
    impulse = [(0, 0)] * N
    impulse[1] = (512, -64)
    mixed = [((i * 19) % 97 - 48, (i * 13) % 71 - 35) for i in range(N)]
    return [('shifted impulse', impulse), ('mixed complex samples', mixed)]


def check_accuracy(name, samples, bins):
    # Compare in integer LSB units; V2 and V3 round each reconstructed complex component.
    expected = [sum(complex(*s) * cmath.exp(-2j * cmath.pi * k * n / N)
                    for n, s in enumerate(samples)) for k in range(N)]
    errors = [max(abs((b - e).real), abs((b - e).imag)) for b, e in zip(bins, expected)]
    worst = max(range(N), key=errors.__getitem__)
    if errors[worst] > 8:
        raise ValueError(f'{name}, bin {worst}: FPGA {bins[worst]}, reference {expected[worst]}')
    return errors[worst]


def verify(name, samples, bins):
    error = check_accuracy(name, samples, bins)
    print(f'{name}: all 32 bins passed, maximum component error {error:.2f} LSB')


def benchmark(board, mode, count):
    rng = random.Random(2531)
    modes = ['single', 'batch'] if mode == 'compare' else [mode]
    timings = {m: [] for m in modes}
    packets = {m: [] for m in modes}
    worst = {m: 0.0 for m in modes}
    for i in range(count):
        samples = [(rng.randint(-128, 127), rng.randint(-128, 127)) for _ in range(N)]
        results = {}
        # Alternate order to distribute warm-up and system-load effects.
        for m in (modes if i % 2 == 0 else modes[::-1]):
            before = board.packets
            start = time.perf_counter()
            bins = board.transform(samples, batch=(m == 'batch'))
            elapsed = time.perf_counter() - start
            timings[m].append(elapsed)
            packets[m].append(board.packets - before)
            results[m] = bins
            worst[m] = max(worst[m], check_accuracy(f'{m} frame {i}', samples, bins))
        if mode == 'compare' and results['single'] != results['batch']:
            for k, (single, batch) in enumerate(zip(results['single'], results['batch'])):
                if single != batch:
                    raise ValueError(f'Frame {i}, bin {k}: single {single}, batch {batch}')
    for m in modes:
        print(f'{m}: {count} frames, median {1000*statistics.median(timings[m]):.3f} ms/frame, '
              f'{count/sum(timings[m]):.2f} frames/s, median {statistics.median(packets[m]):g} '
              f'packets/frame, worst error {worst[m]:.2f} LSB')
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
        spi.max_speed_hz = 500_000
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
