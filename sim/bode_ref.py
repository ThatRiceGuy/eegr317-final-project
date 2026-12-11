"""bode_ref.py - Python reference for the DFT + CORDIC Bode measurement

Writes sim/bode_vectors.txt for tb_bode_core.v and, for every test case,
runs a bit-accurate model of the FPGA algorithm (ADC frame timing, DDS
phase latched at each sample, sine-ROM sin/cos, 48-bit sums, CORDIC,
rounded gain and phase) to show how close the fixed-point result is to the
exact answer.

Each case is two sampled sines with a known amplitude ratio and phase shift:
    ch0 = 2048 + D0 + A0 sin(th + phi0)          (attenuator input)
    ch1 = 2048 + D1 + A1 sin(th + phi0 + theta)  (amplifier output)
Exact answers:  gain_x1000 = round(1000 * KATT/1000 * A1/A0),
                phase_x10  = round(10 * theta) wrapped to (-1800, 1800].

Run from sim/:  py bode_ref.py
"""
import math
import os

CLK = 50e6
FRAME = 272            # clocks per ADC frame (adc_spi, HALF_SCLK = 8)
STB = 56               # hold instant within the frame (4th falling SCLK edge)
NMIN = 4096
KATT = 101000          # 1000 * (470k + 4.7k) / 4.7k

# f_Hz, A0, A1, theta_deg, phi0_deg, D0, D1
CASES = [
    (1000,  1225,  95,  180.0,   -2.8, -8,  6),
    (10,    1221,  22,  101.3,    0.0, -8,  6),
    (50,    1225,  67,  137.0,   -0.1, -8,  6),
    (200,   1225, 300, -179.9, -100.0,  3, -3),
    (500,   1000, 1000,   0.0,  170.0,  0,  0),
    (3162,  1210, 900,  -45.0,   10.0,  0,  0),
    (6000,  1183,  70,  135.0,  -16.5,  0,  0),
    (15849,  950,  40,  179.9,   60.0,  0,  0),
    (19953,  882,  18, -120.0,  -45.8, -8,  6),
]

HERE = os.path.dirname(os.path.abspath(__file__))
ROM = [round(32767 * math.sin(2 * math.pi * (i + 0.5) / 4096)) for i in range(4096)]
ATAN = [round(math.atan(2.0 ** -i) / (2 * math.pi) * 2**32) for i in range(30)]


def ftw_of(f):
    return round(f * 2**32 / CLK)


def wrap3600(p):
    p = ((p + 1800) % 3600) - 1800          # -1800 .. 1799
    return 1800 if p == -1800 else p        # report (-1800, 1800]


def expected(a0, a1, theta):
    return round(KATT * a1 / a0), wrap3600(round(theta * 10))


def sample(ph, a, phi, d):
    v = 2048 + d + a * math.sin(2 * math.pi * ph / 2**32 + phi)
    return max(0, min(4095, int(math.floor(v + 0.5))))


def cordic(x, y):
    z = 0
    if x < 0:
        x, y, z = -x, -y, 2**31
    for i in range(30):
        xs, ys = x >> i, y >> i
        if y >= 0:
            x, y, z = x + ys, y - xs, z + ATAN[i]
        else:
            x, y, z = x - ys, y + xs, z - ATAN[i]
    return x, z % 2**32


def fpga_model(f, a0, a1, theta, phi0, d0, d1, start_clk=12345):
    """Bit-accurate model of dft_meas + bode_calc."""
    ftw = ftw_of(f)
    p0, p1 = math.radians(phi0), math.radians(phi0 + theta)
    # window: first wrap after start_clk, stop at first wrap with both n >= NMIN
    t_on = ((start_clk * ftw) // 2**32 + 1) * 2**32 // ftw + 1
    s = [0, 0]; c = [0, 0]; n = [0, 0]
    k = start_clk // FRAME + 1
    t_off = None
    while True:
        t = k * FRAME + STB                     # hold instant of frame k
        ch = k & 1
        if t_off is None and n[0] >= NMIN and n[1] >= NMIN:
            # next wrap after the count condition is met
            t_off = ((t * ftw) // 2**32 + 1) * 2**32 // ftw + 1
        if t_off is not None and t >= t_off:
            break
        if t >= t_on:
            ph = (t * ftw) % 2**32
            x = (sample(ph, a0, p0, d0) if ch == 0 else sample(ph, a1, p1, d1)) - 2048
            a = ph >> 20
            s[ch] += x * ROM[a]
            c[ch] += x * ROM[(a + 1024) % 4096]
            n[ch] += 1
        k += 1
    m0, ang0 = cordic(s[0], c[0])
    m1, ang1 = cordic(s[1], c[1])
    gain = (m1 * KATT + (m0 >> 1)) // m0
    d = (ang1 - ang0) % 2**32
    d = d - 2**32 if d >= 2**31 else d
    phase = (d * 3600 + 2**31) >> 32
    return gain, phase, n


def main():
    path = os.path.join(HERE, "bode_vectors.txt")
    with open(path, "w", newline="\n") as fv:
        print(f"{'f_Hz':>6} {'exp gain':>9} {'model':>7} {'err %':>7} | {'exp ph':>6} {'model':>6} {'err deg':>7} | n0, n1")
        for f, a0, a1, th, p0, d0, d1 in CASES:
            g, p = expected(a0, a1, th)
            mg, mp, n = fpga_model(f, a0, a1, th, p0, d0, d1)
            perr = wrap3600(mp - p) / 10
            print(f"{f:6d} {g:9d} {mg:7d} {100*(mg-g)/g:7.3f} | {p:6d} {mp:6d} {perr:7.1f} | {n[0]}, {n[1]}")
            fv.write(f"{ftw_of(f)} {a0} {a1} {round(p0*1000)} {round((p0+th)*1000)} {d0} {d1} {g} {p}\n")
    print(f"wrote {path} ({len(CASES)} cases)")


if __name__ == "__main__":
    main()
