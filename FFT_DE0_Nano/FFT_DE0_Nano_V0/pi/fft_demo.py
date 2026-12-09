"""Run two 32-point transforms on the course Pi 3 / DE0-Nano connection."""
import math
import cmath
import time

N = 32
LOAD, RUN, READ, REARM = 1, 2, 3, 4


def pack(re, im):
    return ((re & 0xFFFF) << 16) | (im & 0xFFFF)


def signed16(x):
    return (x & 0x7FFF) - (x & 0x8000)


class FFTBoard:
    def __init__(self, spi):
        self.spi = spi
        self.sequence = self.read_slot(0)

    def write_slot(self, slot, value):
        self.spi.xfer2([0x80 | slot, *value.to_bytes(4, 'big')])

    def read_slot(self, slot):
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
                raise TimeoutError(f'No acknowledgement for operation {operation}, index {index}')

    def transform(self, samples):
        if len(samples) != N:
            raise ValueError('Expected exactly 32 complex samples')
        self.request(REARM)
        for i, (re, im) in enumerate(samples):
            self.request(LOAD, i, pack(re, im))
        self.request(RUN)
        bins = []
        for k in range(N):
            self.request(READ, k)
            word = self.read_slot(3)
            bins.append(complex(signed16(word >> 16), signed16(word)))
        return bins


def demo_frames():
    impulse = [(0, 0)] * N
    impulse[1] = (512, -64)
    mixed = [((i * 19) % 97 - 48, (i * 13) % 71 - 35) for i in range(N)]
    return [('shifted impulse', impulse), ('mixed complex samples', mixed)]


def verify(name, samples, bins):
    # Compare in integer LSB units; the core rounds each real multiplication.
    expected = [sum(complex(*s) * cmath.exp(-2j * cmath.pi * k * n / N)
                    for n, s in enumerate(samples)) for k in range(N)]
    errors = [max(abs((b - e).real), abs((b - e).imag)) for b, e in zip(bins, expected)]
    worst = max(range(N), key=errors.__getitem__)
    if errors[worst] > 8:
        raise ValueError(f'{name}, bin {worst}: FPGA {bins[worst]}, reference {expected[worst]}')
    print(f'{name}: all 32 bins passed, maximum component error {errors[worst]:.2f} LSB')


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
    args = parser.parse_args()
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
        for name, samples in tests:
            bins = board.transform(samples)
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
