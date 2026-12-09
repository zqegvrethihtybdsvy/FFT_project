"""V2 integer reference. Run from the project root with Python 3."""
import argparse
import math
import random
from pathlib import Path

ROOT = Path(__file__).resolve().parent
BOARD = ROOT / 'simulation' / 'board'


def signed(x):
    return ((x + 32768) & 65535) - 32768


def unpack(word):
    return signed(word >> 16), signed(word)


def encode(value):
    return f'{int(value.real) & 65535:04x}{int(value.imag) & 65535:04x}'


TWIDDLES = [unpack(int(v, 2)) for v in
            (ROOT / 'rom/twiddle.vectors').read_text().split()]


def quantize(x):
    return signed((x + 16384) >> 15)


def multiply(sample, twiddle):
    a, b = sample
    c, d = twiddle
    p, q = a*c, b*d
    r = (a+b)*(c+d)
    return quantize(p-q), quantize(r-p-q)


def fft32(samples):
    """32 pairs of signed integers in, 32 complex bins in natural order out."""
    if len(samples) != 32:
        raise ValueError('Expected 32 samples')
    data = [(int(a), int(b)) for a, b in samples]
    if any(not -32768 <= n <= 32767 for pair in data for n in pair):
        raise ValueError('Component outside signed 16-bit range')
    data = [data[int(f'{n:05b}'[::-1], 2)] for n in range(32)]
    for half in (1, 2, 4, 8, 16):
        for base in range(0, 32, 2*half):
            for i in range(half):
                j = base+i
                a, b = data[j]
                u, v = multiply(data[j+half], TWIDDLES[i*(16//half)])
                data[j] = signed(a+u), signed(b+v)
                data[j+half] = signed(a-u), signed(b-v)
    return [complex(*pair) for pair in data]


def main():
    from pi.fft_demo import check_accuracy, demo_frames
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--write', action='store_true', help='Regenerate board and core test vectors')
    args = parser.parse_args()
    words = [unpack(int(w, 16)) for w in (BOARD/'samples.hex').read_text().split()]
    frames = demo_frames()
    if words != frames[0][1] + frames[1][1]:
        raise ValueError('Board stimulus differs from the two Pi demos')
    expected = [encode(v) for _, data in frames for v in fft32(data)]
    path = BOARD/'bins.hex'
    if args.write:
        path.write_text(''.join(w+'\n' for w in expected))
    if path.read_text().split() != expected:
        raise ValueError('bins.hex differs from the V2 reference')
    print('PASS: 64 reference bins match bins.hex')
    frames.append(('cosine', [(int(1023*math.cos(2*math.pi*i/32)), 0) for i in range(32)]))
    for name, data in frames:
        print(f'{name}: {check_accuracy(name, data, fft32(data)):.2f} LSB')
    rng = random.Random(2531)
    worst = 0
    for i in range(100):
        data = [(rng.randint(-128, 127), rng.randint(-128, 127)) for _ in range(32)]
        frames.append((str(i), data))
        worst = max(worst, check_accuracy(str(i), data, fft32(data)))
    for filename, values in [
        ('core_inputs.hex', (complex(*pair) for _, data in frames for pair in data)),
        ('core_bins.hex', (v for _, data in frames for v in fft32(data))),
    ]:
        path = BOARD/filename
        lines = [encode(v) for v in values]
        if args.write:
            path.write_text(''.join(w+'\n' for w in lines))
        if path.read_text().split() != lines:
            raise ValueError(f'{filename} differs from the V2 reference')
    print(f'100 seeded frames: worst component error {worst:.2f} LSB')


if __name__ == '__main__':
    main()
