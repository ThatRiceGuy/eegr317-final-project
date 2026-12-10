#!/usr/bin/env python3
"""
fit_ref.py - Python reference for the FPGA square-law fit (iv_fit.v)

The fit (same rules as the hardware):
    sqrt(ID) = m * VGS + b,   Vt = -b/m,   Kn = 2 m^2   (ID = Kn/2 (VGS - Vt)^2)
    points used: ID in [IMIN, IMAX]  and  VDS > VGS - Vt  (saturated)
    pass 1 selects with the provisional Vt, pass 2 with the pass-1 Vt
    (rounded to whole mV, as the FPGA stores it)

This file does three things:
  1. reference_fit()  - the fit in floating point (the reference)
  2. fpga_model()     - a bit-accurate copy of the FPGA's integer math,
                        to show how close fixed point gets
  3. writes fit_vectors.txt for tb_iv_fit.v, or fits a real sweep log

Usage:
    python fit_ref.py                        # write fit_vectors.txt, print a summary
    python fit_ref.py --log ..\\logs\\cp1_sweep.log
          fit a real IV log; VDS is rebuilt from the measured fixture values
"""
import argparse
import math
import random

IMIN_UA = 500       # Set C minimum fit current
IMAX_UA = 30000     # Set C I_max

# measured fixture (for rebuilding VDS from an IV log)
V5_MV, RD, RS, RTOP, RBOT = 4999.0, 98.75, 21.98, 9848.0, 14785.0


def select(points, vt):
    return [(v, i) for v, i, d in points
            if IMIN_UA <= i <= IMAX_UA and v > 0 and d > v - vt]


def line_fit(sel):
    n = len(sel)
    xs = [v for v, _ in sel]
    ys = [math.sqrt(i) for _, i in sel]
    mx, my = sum(xs) / n, sum(ys) / n
    sxx = sum((x - mx) ** 2 for x in xs)
    sxy = sum((x - mx) * (y - my) for x, y in zip(xs, ys))
    if sxx <= 0 or sxy <= 0:
        return None
    m = sxy / sxx                      # sqrt(uA) per mV
    b = my - m * mx
    return -b / m, 2 * m * m * 1e6     # Vt (mV), Kn (uA/V^2)


def reference_fit(points, vt_prov):
    """Floating-point reference. Returns (ok, vt_mV, kn_uAV2, n_used, vt_pass1_int)."""
    s1 = select(points, vt_prov)
    if len(s1) < 2 or line_fit(s1) is None:
        return (0, 0.0, 0.0, len(s1), None)
    vt1 = round(line_fit(s1)[0])       # FPGA keeps Vt in whole mV between passes
    s2 = select(points, vt1)
    if len(s2) < 2 or line_fit(s2) is None:
        return (0, 0.0, 0.0, len(s2), vt1)
    vt, kn = line_fit(s2)
    return (1, vt, kn, len(s2), vt1)


def isqrt(x):
    return math.isqrt(x)


def fpga_model(points, vt_prov):
    """Bit-accurate copy of iv_fit.v."""
    vt_use = vt_prov
    res = None
    for _ in range(2):
        n = sx = sy = sxy = sxx = 0
        for v, i, d in points:
            if IMIN_UA <= i <= IMAX_UA and v > 0 and d > v - vt_use:
                y = isqrt(i << 16)
                n += 1; sx += v; sy += y; sxy += v * y; sxx += v * v
        dxx = n * sxx - sx * sx
        dxy = n * sxy - sx * sy
        if n < 2 or dxx <= 0 or dxy <= 0:
            return (0, 0, 0, n)
        mq = (dxy << 16) // dxx
        vnum = mq * sx - (sy << 16)
        vden = mq * n
        if vnum <= 0 or vden == 0:
            return (0, 0, 0, n)
        vt = (vnum + (vden >> 1)) // vden
        kn = (((mq * mq) >> 20) * 2000000 + (1 << 27)) >> 28
        res = (1, vt, kn, n)
        vt_use = vt
    return res


# ---------------------------------------------------------------- test sets
def fixture_point(vgs_true_mv, kn, vt, rd=RD, rs=RS, noise=0.0, rng=None):
    """One operating point for a gate-to-ground voltage, square law + triode."""
    vg = vgs_true_mv
    lo, hi = 0.0, V5_MV / (rd + rs)                    # mA
    for _ in range(80):
        idm = 0.5 * (lo + hi)
        vs = idm * rs
        vgs = vg - vs
        vd = (V5_MV - rd * idm) / (1 + rd / (RTOP + RBOT))
        vds = vd - vs
        vov = vgs - vt
        if vov <= 0 or vds <= 0:
            f = 0.0
        elif vds >= vov:
            f = 0.5 * kn * vov * vov
        else:
            f = kn * (vov * vds - 0.5 * vds * vds)
        lo, hi = (idm, hi) if f > idm else (lo, idm)
    idm = 0.5 * (lo + hi)
    vs = idm * rs
    vgs = vg - vs
    vd = (V5_MV - rd * idm) / (1 + rd / (RTOP + RBOT))
    i_ua = idm * 1000.0
    if rng and noise:
        i_ua *= 1 + rng.gauss(0, noise)
        vgs += rng.gauss(0, 0.5)
    return int(round(vgs)), max(0, int(round(i_ua))), int(round(vd - vs))


def sweep(kn_av2, vt, rd=RD, noise=0.0, seed=1, step_mv=51.4, imax=IMAX_UA):
    """Points like the hardware sweep: stop after the first point above I_max."""
    rng = random.Random(seed)
    kn = kn_av2 * 1e-3                                 # A/V^2 -> mA/mV^2
    pts = []
    for k in range(64):
        p = fixture_point(k * step_mv, kn, vt, rd=rd, noise=noise, rng=rng)
        pts.append(p)
        if p[1] > imax:
            break
    return pts


def test_sets():
    sets = []
    # 1. your Checkpoint 1 sweep (VDS rebuilt from the fixture values)
    cp1 = [(1291, 9), (1342, 34), (1392, 102), (1442, 216), (1489, 404), (1534, 717),
           (1576, 1160), (1615, 1752), (1650, 2516), (1681, 3432), (1710, 4473),
           (1736, 5630), (1760, 6893), (1783, 8223), (1803, 9645), (1822, 11127),
           (1841, 12651), (1858, 14217), (1874, 15835), (1889, 17490), (1904, 19151),
           (1919, 20857), (1933, 22572), (1946, 24301), (1960, 26044), (1973, 27792),
           (1987, 29527), (2000, 31281)]
    low = [(v, 0) for v in range(1, 1291, 52)]
    sets.append(("cp1 hardware sweep", with_vds(low + cp1), 1400))
    # 2. ideal square law like the testbench fixture
    sets.append(("square law Kn=0.10 Vt=1450", sweep(0.10, 1450.0), 1400))
    # 3. stronger part, noisy
    sets.append(("square law Kn=0.25 Vt=1500, 1% noise", sweep(0.25, 1500.0, noise=0.01, seed=7), 1400))
    # 4. big R_D: the top points fall into triode and must be left out
    sets.append(("triode points, R_D=680", sweep(0.10, 1450.0, rd=680.0), 1400))
    # 5. provisional Vt far off (1.0 V): pass 2 must fix the selection
    sets.append(("bad provisional Vt (1000 mV), R_D=680", sweep(0.10, 1450.0, rd=680.0), 1000))
    # 6. high threshold
    sets.append(("square law Kn=0.15 Vt=2100", sweep(0.15, 2100.0), 1800))
    # 7. too few points above the minimum fit current -> fit must fail
    sets.append(("too few points", with_vds([(0, 0), (800, 0), (1500, 450), (1550, 520)]), 1400))
    return sets


def with_vds(vi):
    out = []
    for v, i in vi:
        idm = i / 1000.0
        vs = idm * RS
        vd = (V5_MV - RD * idm) / (1 + RD / (RTOP + RBOT))
        out.append((v, i, int(round(vd - vs))))
    return out


def write_vectors(path):
    sets = test_sets()
    with open(path, "w") as f:
        f.write(f"{len(sets)}\n")
        for name, pts, vtp in sets:
            ok, vt, kn, n, _ = reference_fit(pts, vtp)
            f.write(f"{len(pts)} {vtp} {ok} {int(round(vt * 1000))} {int(round(kn))} {n}\n")
            for v, i, d in pts:
                f.write(f"{v} {i} {d}\n")
    return sets


def summary(sets):
    print(f"{'test':42s} {'pts':>4s} {'used':>4s}  {'ref Vt':>9s} {'ref Kn':>10s}   "
          f"{'FPGA Vt':>7s} {'FPGA Kn':>8s}")
    for name, pts, vtp in sets:
        ok, vt, kn, n, _ = reference_fit(pts, vtp)
        fok, fvt, fkn, fn = fpga_model(pts, vtp)
        if ok:
            print(f"{name:42s} {len(pts):4d} {n:4d}  {vt:8.2f}  {kn:10.0f}   "
                  f"{fvt:7d} {fkn:8d}   (dVt {fvt - vt:+.2f} mV, dKn {100 * (fkn - kn) / kn:+.3f}%)")
        else:
            print(f"{name:42s} {len(pts):4d} {n:4d}  {'fit fails':>21s}   "
                  f"{'fails' if not fok else 'DIFFERS'}")


def fit_log(path):
    vi = []
    with open(path, encoding="ascii", errors="replace") as f:
        for line in f:
            p = line.strip().split(",")
            if p[0] == "IV" and len(p) == 4:
                vi.append((int(p[1]), int(p[2])))
    pts = with_vds(vi)
    ok, vt, kn, n, vt1 = reference_fit(pts, 1400)
    fok, fvt, fkn, fn = fpga_model(pts, 1400)
    print(f"{path}: {len(pts)} points, {n} used in the fit")
    if ok:
        print(f"  Python reference: Vt = {vt:.1f} mV, Kn = {kn:.0f} uA/V^2  (pass 1 Vt = {vt1} mV)")
        print(f"  FPGA will print:  FIT,{fvt},{fkn}")
    else:
        print("  fit fails (fewer than 2 usable points)")


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--log", help="fit a real IV sweep log instead of writing vectors")
    ap.add_argument("--out", default="fit_vectors.txt")
    a = ap.parse_args()
    if a.log:
        fit_log(a.log)
    else:
        sets = write_vectors(a.out)
        print(f"wrote {a.out} ({len(sets)} test sets)\n")
        summary(sets)
