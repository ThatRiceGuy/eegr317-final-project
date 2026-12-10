# EEGR317 Checkpoint 2 — Set C Common-Source Amplifier Design

Targets (Set C): I_D = 1.5 mA, |A_v,mid| = 8, f_L = 50 Hz, f_H = 6 kHz, R_sig = 4.7 kΩ.
Supply V_DD = 5 V rail (measured 4.999 V). Device: the **same numbered 2N7000** characterized by the curve tracer.
Reproduce every number below with `py design/amp_calc.py`.

## 1. Schematic

```
                         V_DD = 5 V
                 ┌──────────┴───────────┐
               R_G1 220k              R_D 560
                 │                      │ drain (≈4.17 V)
 v_sig ─R_sig─┤├─┼──────────── G  ┌─────┴────┐    C_C2 10µ (+ at drain)
  (DDS)  4.7k C_C1│  gate       ─┤ 2N7000   ├────┤├────┬──────► ADC IN3
            1 µF │  (≈2.61 V)     └─────┬────┘          │   (bias 1.65 V)
               R_G2 240k   C_G          │ source       R_B1 10k to 3.3 V
                 │        5.6 nF        │ (≈1.01 V)    R_B2 10k to GND
                GND        to GND     R_S 680 ║ C_S 56 µF (+ at source)
                                        │
                                       GND
```

- C_G (5.6 nF) is from gate to ground. It sets f_H.
- R_B1/R_B2 bias the ADC input at mid-scale. Their Thevenin equivalent is the load: R_L = 10k‖10k = 5 kΩ to 1.65 V.
- Electrolytic polarity: C_S + at the source (1.01 V DC). C_C2 + at the drain (4.17 V > 1.65 V). Use a film or ceramic part for C_C1.

| Part | Value | Part | Value |
|---|---|---|---|
| R_G1 | 220 kΩ | C_C1 | 1 µF |
| R_G2 | 240 kΩ | C_C2 | 10 µF |
| R_S | 680 Ω | C_S | 56 µF (or 47 µF ‖ 10 µF) |
| R_D | 560 Ω | C_G | 5.6 nF |
| R_B1, R_B2 | 10 kΩ, 10 kΩ | R_sig | 4.7 kΩ |

## 2. Device model at the bias point

Full-range square-law fit (sweep_fast/run2): V_t = 1.495 V, K_n = 0.227 A/V².

**The square law gets this bias point wrong.** At 1.5 mA it predicts V_GS = V_t + √(2I_D/K_n) = 1.610 V and g_m = √(2K_nI_D) = 26.1 mS. Measured data near 1.5 mA, from a local quadratic fit of I_D(V_GS) to the five sweep points from 0.40 to 2.52 mA, give:

- V_GS(1.5 mA) = 1.598 V
- g_m = dI_D/dV_GS = **16.5 mS**
- g_m/I_D = 11 V⁻¹. The square law would give 2/V_ov = 17.4 V⁻¹.

At V_ov ≈ 0.1 V the 2N7000 is in moderate inversion. Its I–V curve bends toward exponential, so the straight √I_D line fitted over 0.5–30 mA overstates the slope at low current. The fitted K_n depends on the range: 0.144 A/V² for 0.5–10 mA and 0.333 A/V² for 10–30 mA. A design based on 26 mS would give |A_v| ≈ 5 instead of 8. **The design therefore uses the measured local g_m.**

## 3. DC bias

V_G = V_DD·R_G2/(R_G1+R_G2) = 4.999·240/460 = **2.608 V**, and R_G = 220k‖240k = 114.8 kΩ.

I chose V_S ≈ 1.0 V so that variation in V_t is small compared with V_S: R_S = 680 Ω. Solving V_G = V_GS + I_D·R_S with the measured I_D(V_GS) gives:

- V_GS = 1.597 V, **I_D = 1.487 mA** (−0.9 % from target), V_S = 1.011 V
- V_D = 4.999 − 1.487 m·560 = 4.167 V
- V_DS = 3.16 V ≫ V_ov ≈ 0.1 V, so the device is in saturation with a large margin.

Sensitivity: ΔI_D = ΔV_G/(R_S + 1/g_m) = ΔV/741 Ω.
- A 10 mV error in V_G shifts I_D by 13.5 µA (0.9 %).
- A ±50 mV shift in V_t shifts I_D by ±67 µA (±4.5 %).
- Both are well inside the ±10 % sign-off window.

## 4. Midband gain

C_S shorts the source. C_C1 and C_C2 are shorts. C_G is open.

A_v,mid = −[R_G/(R_G+R_sig)] · g_m · (R_D‖R_L)

The required load is R_D‖R_L = 8/(0.9607·16.44 mS) = 506 Ω. Solving for R_D gives 1/(1/506 − 1/5000) = 563 Ω, so I used **R_D = 560 Ω** (R_D‖R_L = 503.6 Ω).

A_v,mid = −0.9607 · 16.44 mS · 503.6 Ω = **−7.95** (|A_v| = 7.95, −0.6 %).

r_o is not included. If r_o is 50 kΩ, the gain drops about 1 % (7.77 in the AC simulation).

## 5. Low-frequency cutoff (short-circuit time constants)

| Capacitor | Resistance it sees | Pole |
|---|---|---|
| C_C1 = 1 µF | R_sig + R_G = 119.5 kΩ | 1.33 Hz |
| C_C2 = 10 µF | R_D + R_L = 5.56 kΩ | 2.86 Hz |
| C_S = 56 µF | R_S ‖ 1/g_m = 680 ‖ 60.8 = 55.8 Ω | **50.9 Hz** |

- f_L ≈ Σ = 55.1 Hz. This sum is an upper bound.
- C_S is dominant: the next-highest pole is 2.86 Hz, a factor of 17.8, which beats the required 4×.
- C_S also creates a zero at 1/(2πR_S·C_S) = 4.2 Hz. The exact nodal AC solution gives **f_L = 49.9 Hz**.
- Electrolytic tolerance of ±20 % moves f_L between 42 and 62 Hz. Measure C_S on the LCR meter before building.

## 6. High-frequency cutoff (gate node)

The input node sees R_sig‖R_G = 4.7k‖114.8k = 4.515 kΩ. f_H = 6 kHz therefore needs C_in = 1/(2π·4515·6000) = 5.88 nF.

C_in = C_G + C_gs + C_gd(1 + g_m·R_L′). Using 2N7000 typical values C_gs ≈ 16 pF and C_gd ≈ C_rss ≈ 4 pF, the intrinsic part is 16 + 4·9.3 = 53 pF.

With **C_G = 5.6 nF**, C_in = 5.653 nF:
- f_H = 1/(2π·4515·5.653 nF) = **6.24 kHz** (+4 %)
- Exact AC solution: 6.37 kHz
- If C_gd is 10 pF: 6.31 kHz

The drain-node pole, at about R_L′·C_gd, is in the MHz range and can be ignored.

I used a gate-to-ground capacitor instead of a Miller capacitor so that f_H depends only on R_sig‖R_G and C_G, not on the gain. The Miller alternative is C_gd,ext ≈ 620 pF from gate to drain.

## 7. Predicted performance

| | Target | Hand calc | AC solve | Error (AC) |
|---|---|---|---|---|
| I_D | 1.5 mA | 1.487 mA | — | −0.9 % |
| \|A_v,mid\| | 8 | 7.95 | 7.85 | −1.9 % |
| f_L | 50 Hz | 55.1 Hz (bound) | 49.9 Hz | −0.2 % |
| f_H | 6 kHz | 6.24 kHz | 6.37 kHz | +6 % |

**Signal-level limit:** keep v_sig ≤ about 20 mV pk. This keeps v_gs ≪ V_ov, so the amplifier stays small-signal, and gives v_out ≈ 160 mV pk around 1.65 V at the ADC. Larger inputs will produce visible 2nd-harmonic distortion.

## 8. DC bias check (Checkpoint 2 item 4)

1. Measure R_S and R_D with the DMM before inserting them.
2. Power up with no signal and C_C1 open.
3. Measure V_G, V_S and V_D to ground.
4. Calculate I_D = V_S/R_S(measured). As a cross-check, calculate (V_DD − V_D)/R_D(measured). The two should agree within about 1 %.
5. Pass if I_D is between 1.35 and 1.65 mA. Predicted values: V_G 2.61 V, V_S 1.01 V, V_D 4.17 V.
