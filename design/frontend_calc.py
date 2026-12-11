# Checkpoint 3 front-end numbers: DAC filter, attenuator, distortion, sample budget.
# Run: py design/frontend_calc.py
import math
import numpy as np

VFS = 3.29                    # DAC rail (3.3 V VCCIO, measured 3.29 V)
AMP = 19661 / 32768           # sine amplitude, fraction of half scale
R1, C1, R2, C2 = 1e3, 1e-9, 470.0, 4.7e-9
RA1, RA2, RSER = 470e3, 4.7e3, 47.0
RG = 220e3 * 240e3 / 460e3
AV = 7.87

def filt(f):
    s = 2j * math.pi * f
    z2 = 1 / (s * C2 + 1 / (RA1 + RA2)); zb = R2 + z2; zp = 1 / (s * C1 + 1 / zb)
    return zp / (R1 + zp) * z2 / zb

fs, fb = 50e6, 20e3
print("DS in-band noise: %.1f uV rms" % (math.sqrt((VFS**2 / 12) * (math.pi**2 / 3) * (2 * fb / fs) ** 3) * 1e6))
for f in (10, 1e3, 10e3, 20e3, 1e6, 10e6):
    h = filt(f); print("filter f=%9.0f |H|=%.4f phase=%6.1f deg" % (f, abs(h), math.degrees(np.angle(h))))
h0 = abs(filt(1))
v0 = VFS / 2 * AMP * h0
r = RA2 / (RA1 + RA2); rth = RA1 * RA2 / (RA1 + RA2) + RSER
vsig = v0 * r; vgs = vsig * RG / (RG + rth)
print("DAC node: %.3f V DC +- %.3f V pk" % (VFS / 2 * h0, v0))
print("attenuator 1/%.1f, R_sig = %.1f ohm, v_sig = %.2f mV pk, v_gs = %.2f mV pk" % (1 / r, rth, vsig * 1e3, vgs * 1e3))
# measured device near 1.5 mA (sweep_fast/run2), cubic fit
v = np.array([1489, 1534, 1576, 1614, 1649]) / 1e3
i = np.array([404, 719, 1160, 1752, 2516]) / 1e6
p = np.poly1d(np.polyfit(v, i, 3)); x = 1.5961
d1, d2, d3 = p.deriv(1)(x), p.deriv(2)(x), p.deriv(3)(x)
print("HD2 square law = %.2f %%; measured-curve HD2 = %.2f %%, HD3 = %.3f %%"
      % (vgs / (4 * 0.101) * 100, d2 / 4 * vgs / d1 * 100, d3 / 24 * vgs**2 / d1 * 100))
lsb = VFS / 4096
print("output: %.1f mV pk (%.0f LSB); at 20 kHz ~%.1f mV pk" % (vsig * AV * 1e3, vsig * AV / lsb, vsig * abs(filt(20e3)) / h0 * 2.1e3))
frame = 272 / 50e6
print("per-channel rate %.1f kS/s, %.2f samples/cycle at 20 kHz" % (1 / (2 * frame) / 1e3, 1 / (2 * frame) / 20e3))
