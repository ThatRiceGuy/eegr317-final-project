# EEGR317 Checkpoint 2 — Set C Common-Source Amplifier Design

Targets (Set C): I_D = 1.5 mA, |A_v,mid| = 8, f_L = 50 Hz, f_H = 6 kHz, R_sig = 4.7 kΩ.

Supply: V_DD = DE0-Nano 5 V header rail (JP1 pin 11), **measured 4.82 V under load**. With no load it read 4.999 V. The ADC level shift uses 3.3 V (JP1 pin 29). All grounds are common with the DE0-Nano.

Device: the **numbered 2N7000 issued by the TA**, the same part characterized by the curve tracer.

Reproduce every number below with `py design/amp_calc.py`.

## 1. Schematic

```
                              V_DD = 4.82 V (JP1 pin 11)                +3.3 V (JP1 pin 29)
                    ┌─────────────────┴──────────────────┐                     │
                  R_G1 220k                            R_D 560               R_B1 10k
                    │              C_gd,ext 680 pF       │ D (≈4.00 V)         │
                    │           ┌───────┤├───────────────┤                     │
 Attenuator (R_sig = 4.66 kΩ)   │                        │        C_C2 10 µF   │
 DAC ─R_A1 470k─┬─R_A3 47─┤├────┼──── G ─────────────────┤ 2N7000 ──┤├────────┼────► ADC IN1
 node        R_A2 4.7k   C_C1   │   (≈2.515 V)           │ (+ at drain)        │     (channel 1,
 (ADC IN0)      │        1 µF   │                        │ S (≈0.919 V)        │      bias 1.65 V)
               GND            R_G2 240k        ┌─────────┼──────────┐        R_B2 10k
                                │            R_S 628   C_S1 47 µF  C_S2 10 µF  │
                               GND           (meas.    electrolytic ceramic   GND
                                              626 Ω)   (+ at source) (106)
                                               └─────────┴──────────┘
                                                        GND
```

- **Attenuator:** R_A1 = 470 kΩ from the DAC filter node (also ADC IN0, the reference) to the tap, R_A2 = 4.7 kΩ from the tap to ground, and R_A3 = 47 Ω in series from the tap to C_C1. Measured values are 460.9 kΩ, 4.657 kΩ and 46.66 Ω: a ratio of 1/99.97 and a Thevenin resistance R_sig = 4.657 kΩ (target 4.7 kΩ, −0.9 %). The 2 V p-p DAC signal becomes about 10 mV pk at the amplifier input.
- **C_gd,ext (680 pF, film) connects gate to drain**, as the spec requires. The final sweep is repeated with it removed to show the Miller effect.
- R_B1/R_B2 form the level-shift network. Its Thevenin equivalent is the load R_L = 10k‖10k = 5 kΩ to 1.65 V.
- C_S is a 47 µF electrolytic in parallel with a 10 µF ceramic (code 106), 57 µF total.
- Electrolytic polarity: C_S1 + at the source. C_C2 + at the drain (4.00 V > 1.65 V). C_C1 is a film capacitor.
- ADC channels during the Bode sweep: IN0 = attenuator input (reference), IN1 = amplifier output. IN2 stays on the curve-trace fixture's drain divider. The ADC reads them in the order IN0 → IN2 → IN1.
- Node voltages on the drawing are model predictions at V_DD = 4.82 V. The measured values are V_G 2.478 V (with the DMM attached), V_S 0.915 V and V_D 3.994 V (Section 8).

| Part | Value as built |
|---|---|
| R_A1 / R_A2 / R_A3 (attenuator) | 470 kΩ / 4.7 kΩ / 47 Ω (measured 460.9 kΩ / 4.657 kΩ / 46.66 Ω) |
| R_sig | 4.657 kΩ (attenuator Thevenin resistance) |
| R_G1 / R_G2 | 220 kΩ / 240 kΩ |
| R_S | 628 Ω (measured 626 Ω) |
| R_D | 560 Ω |
| R_B1, R_B2 | 10 kΩ, 10 kΩ |
| C_C1 | 1 µF film |
| C_C2 | 10 µF electrolytic |
| C_S | 57 µF (47 µF electrolytic ‖ 10 µF ceramic) |
| C_gd,ext | 680 pF film |

## 2. Device model at the bias point (square-law misfit)

Full-range square-law fit (sweep_fast/run2): V_t = 1.495 V, K_n = 0.227 A/V².

The spec's formula g_m = √(2K_nI_D) gives **26.1 mS** at 1.5 mA, with V_GS = V_t + √(2I_D/K_n) = 1.610 V.

The measured data disagree. A local quadratic fit of I_D(V_GS) to the five sweep points from 0.40 to 2.52 mA gives V_GS(1.5 mA) = 1.598 V and **g_m = 16.5 mS**. That is g_m/I_D = 11 V⁻¹, where the square law would give 2/V_ov = 17.4 V⁻¹.

**The square law is a poor fit at this bias current.** At V_ov ≈ 0.1 V the 2N7000 is in moderate inversion, and I_D(V_GS) bends toward exponential. The straight √I_D line fitted over 0.5–30 mA is pulled by the high-current points, which leaves the extrapolated V_t too low and the slope too high near 1.5 mA. The fitted K_n depends on the range: 0.144 A/V² for 0.5–10 mA and 0.333 A/V² for 10–30 mA.

**Adjustment** (per the Set C rule): the components and the predictions use the measured local I_D(V_GS) model.

**Validation:** with the first build (R_S = 680 Ω, V_DD = 4.82 V), the model predicted I_D = 1.361 mA, V_S = 0.925 V, V_D = 4.058 V, and V_G = 2.486 V with the DMM attached. The DMM measured 1.365 mA, 0.928 V, 4.051 V and 2.488 V.

For comparison, the spec formulas with K_n = 0.227 predict:

| | Spec formulas (K_n = 0.227) | This design |
|---|---|---|
| \|A_v,mid\| | 12.6 | 7.87 |
| f_H | 3.64 kHz | 5.59 kHz |
| f_L | 81.6 Hz | 54.1 Hz bound / 48.9 Hz exact |

## 3. DC bias

V_G = V_DD·R_G2/(R_G1+R_G2) = 4.82·240/460 = **2.515 V**, and R_G = 220k‖240k = 114.8 kΩ.

The design originally used R_S = 680 Ω, sized for a 4.999 V supply. Under load the rail sags to 4.82 V, which put I_D at 1.365 mA (−9 %). I lowered R_S to **628 Ω** to re-center the bias.

Solving V_G = V_GS + I_D·R_S with the measured I_D(V_GS) gives:

- V_GS = 1.596 V, **I_D = 1.463 mA** (−2.4 %), V_S = 0.919 V
- V_D = 4.82 − 1.463 m·560 = 4.000 V
- V_DS = 3.08 V ≫ V_ov ≈ 0.1 V, so the device is in saturation.

Power dissipated in the transistor: P_D = 1.463 mA · 3.08 V = 4.5 mW.

Sensitivity: ΔI_D = ΔV_G/(R_S + 1/g_m) = ΔV_G/690 Ω.
- A ±50 mV shift in V_t shifts I_D by ±73 µA (±5 %).
- A 0.1 V change in V_DD shifts I_D by 76 µA (5.2 %). Use the same USB port and cable, and record V_DD with every measurement.

## 4. Midband gain

A_v,mid = −g_m·(R_D‖R_L)·R_G/(R_G+R_sig)

The required load is R_D‖R_L = 8/(0.9607·16.5 mS) ≈ 505 Ω. Solving for R_D gives 1/(1/505 − 1/5000) ≈ 562 Ω, so I used **R_D = 560 Ω** (R_D‖R_L = 503.6 Ω).

At the final bias, g_m = 16.26 mS:

A_v,mid = −16.26 mS · 503.6 Ω · 0.9607 = **−7.87**

r_o is not included. If r_o is 50 kΩ, the gain drops about 1 %.

## 5. Low-frequency cutoff (short-circuit time constants)

| Capacitor | Resistance it sees | Pole |
|---|---|---|
| C_C1 = 1 µF | R_sig + R_G = 119.5 kΩ | 1.33 Hz |
| C_C2 = 10 µF | R_D + R_L = 5.56 kΩ | 2.86 Hz |
| C_S = 57 µF | R_S ‖ 1/g_m = 628 ‖ 61.5 = 56.0 Ω | **49.9 Hz** |

- f_L ≈ Σ = 1.33 + 2.86 + 49.9 = 54.1 Hz. This sum is an upper bound.
- C_S is dominant: the next-highest pole is 2.86 Hz, a factor of 17.4, which beats the required 4×.
- C_S also creates a zero at 1/(2πR_S·C_S) = 4.4 Hz. The exact nodal solution gives **f_L = 48.9 Hz**.
- Electrolytic tolerance of ±20 % moves f_L between 41 and 61 Hz.

## 6. High-frequency cutoff (Miller calculation)

f_H ≈ 1 / {2π·(R_sig‖R_G)·[C_gs + C_gd,tot·(1 + g_m·(R_D‖R_L))]}

- R_sig‖R_G = 4.7k‖114.8k = 4.515 kΩ
- Miller factor: 1 + g_m·R_L′ = 1 + 16.26 mS·503.6 Ω = 9.19
- f_H = 6 kHz therefore needs C_in = 1/(2π·4515·6000) = 5.875 nF.

Using 2N7000 typical values C_gs ≈ 16 pF and intrinsic C_gd ≈ C_rss ≈ 4 pF:

C_gd,tot = (5.875 nF − 16 pF)/9.19 = 637.5 pF → the exact value would be C_gd,ext = 634 pF. **I used the standard 680 pF.**

With 680 pF: C_gd,tot = 684 pF, so C_in = 16 pF + 684 pF·9.19 = 6.302 nF, and **f_H = 1/(2π·4515·6.302 nF) = 5.59 kHz** (−6.8 %). The exact nodal solution gives 5.62 kHz. If the intrinsic C_gd is 10 pF, f_H = 5.58 kHz.

Other effects of C_gd,ext:
- It also loads the drain. That pole is near 1/(2π·R_L′·C_gd,ext·(1+1/A_v)) ≈ 410 kHz.
- It creates a right-half-plane zero at g_m/(2πC_gd,ext) = 3.8 MHz.
- Both are far above 20 kHz and can be ignored.

**With C_gd,ext removed** (the Miller-comparison sweep): C_in = 16 + 4·9.19 = 53 pF, so f_H ≈ 670 kHz. The gain stays flat at about 7.8 out to 20 kHz. With the capacitor in place, the gain at 20 kHz is about 2.1.

## 7. Predicted performance (locked)

| | Target | Hand calc | Nodal solve | Design vs target |
|---|---|---|---|---|
| I_D | 1.5 mA | 1.463 mA | — | −2.4 % |
| \|A_v,mid\| | 8 | 7.87 | 7.81 | −2.4 % |
| f_L | 50 Hz | 54.1 Hz (bound) | 48.9 Hz | −2.2 % |
| f_H | 6 kHz | 5.59 kHz | 5.62 kHz | −6.3 % |

**Signal-level limit:** keep v_sig ≤ about 20 mV pk, which keeps v_gs ≪ V_ov ≈ 0.1 V. The output at the ADC is then about 160 mV pk around 1.65 V. A distortion estimate is due with the attenuator design in Checkpoint 3.

## 8. DC bias check (Checkpoint 2 item 4)

1. Measure R_S and R_D on the DMM before inserting them.
2. Power the circuit from the DE0-Nano, with no signal and the free end of R_sig grounded. Record V_DD.
3. Measure V_G, V_S and V_D to ground.
4. Calculate I_D = V_S/R_S(measured). As a cross-check, calculate (V_DD − V_D)/R_D(measured).
5. Pass if I_D is between 1.35 and 1.65 mA.

Predicted values at V_DD = 4.82 V: V_G 2.49 V (with the DMM attached), V_S 0.919 V, V_D 4.00 V.

| Build | V_DD | V_G | V_S | V_D | I_D = V_S/R_S | Result |
|---|---|---|---|---|---|---|
| R_S = 680 Ω | 4.82 V | 2.488 V | 0.928 V | 4.051 V | 1.365 mA (−9.0 %) | pass, small margin |
| R_S = 628 Ω (measured 626 Ω) | 4.82 V | 2.478 V | 0.915 V | 3.994 V | **1.462 mA (−2.6 %)** | **pass** |

Final build cross-checks:
- The drain side gives (4.82 − 3.994)/560 = 1.475 mA, which agrees with the source side within 0.9 %.
- With the measured R_S = 626 Ω, the model predicts I_D = 1.468 mA, V_S = 0.919 V and V_D = 3.998 V. The measured I_D is within 0.4 % of that.
- The predicted gain, f_L and f_H for 626 Ω are the same as the locked values to within 0.2 %.
