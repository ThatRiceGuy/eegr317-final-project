# EEGR317 Checkpoint 3 — Signal Generator, DAC, Attenuator and Sampling

Reproduce the numbers with `py design/frontend_calc.py`.

## 1. Signal path

```
 FPGA SIG_DAC ──1k──┬──470Ω──┬──────────────┬── 470k ──┬── 47Ω ──► C_C1 (amplifier input)
 (JP1 pin 6)        │        │ DAC node      │         │ v_sig node
                   1 nF    4.7 nF            │        4.7k
                    │        │        ADC IN0 ◄┘          │
                   GND      GND    (channel 0, reference)  GND

 amplifier output ─► C_C2 ─► R_B1/R_B2 level shift ─► ADC IN1 (channel 1)
```

- The DAC node is the attenuator input. It is measured on channel 0.
- The amplifier output is measured on channel 1.
- Gain is the output amplitude divided by v_sig, the attenuator's open-circuit output: G = |Y1| / (|Y0| · R_A2/(R_A1+R_A2)).
- The DAC filter's response, including its phase, appears in both channels and divides out.

## 2. DAC choice: first-order delta-sigma, not R-2R

| | 1-bit delta-sigma (chosen) | 6–8 bit R-2R |
|---|---|---|
| FPGA pins | 1 | 6–8 |
| Parts | 2 R + 2 C | 13–17 matched 1 % resistors |
| Resolution in band | about 16 bits (noise 39 µV rms to 20 kHz) | 6–8 bits; 1 % mismatch gives about −40 to −50 dBc spurs |
| Linearity | set by the duty cycle, inherently linear | set by resistor matching |

**In-band noise:** the modulator runs at f_s = 50 MHz. First-order shaping gives in-band noise of

N = (Δ²/12)·(π²/3)·(2f_B/f_s)³ = (3.29²/12)·3.29·(40k/50M)³ = 1.5 × 10⁻⁹ V².

That is **39 µV rms** up to 20 kHz, compared with the ADC LSB of 0.80 mV.

**Bit-accurate check** (`tb_sig_gen` and the Python model): fundamental amplitude error 0.004 %, harmonics below −88 dBc at 1 kHz and below −68 dBc at 20 kHz, before the analog filter.

## 3. Reconstruction filter (2-pole RC)

Stage 1 is 1 kΩ / 1 nF (159 kHz). Stage 2 is 470 Ω / 4.7 nF (72 kHz). Both stages together, loaded by the 474.7 kΩ attenuator:

| f | 10 Hz | 1 kHz | 10 kHz | 20 kHz | 1 MHz | 10 MHz |
|---|---|---|---|---|---|---|
| \|H\| | 0.997 | 0.996 | 0.900 | 0.721 | 0.010 | 1 × 10⁻⁴ |

- **Ripple:** the sine keeps the DAC code between 0.2 and 0.8 of full scale, so the bit stream toggles at 10 MHz or faster. The remaining ripple is about 0.4 mV p-p, half an ADC LSB.
- **Level at the DAC node:** amp = 19661/32768 = 0.6 of full scale, so the DAC node carries 1.640 V DC ± **0.984 V pk**. Its full range of 0.66–2.62 V stays inside 0–3.3 V.
- **ADC kickback:** each ADC conversion connects the ADC's small internal sampling capacitor (tens of pF) to IN0. The 4.7 nF stage-2 capacitor is about 150 times larger, so the charge sharing is under 1 %. It acts as a nearly constant scale error on the reference channel, well inside the 5 % sign-off tolerance. Channel 1 is driven through C_C2 (10 µF) from R_D‖R_L ≈ 500 Ω, so kickback there is negligible.

## 4. Attenuator and R_sig

The amplifier needs v_gs ≪ V_ov ≈ 0.10 V. Aim for v_sig ≈ 10 mV pk.

- R_A1 = 470 kΩ, R_A2 = 4.7 kΩ. Ratio = 4.7/474.7 = **1/101.0**.
- v_sig = 0.984 V / 101.0 = **9.74 mV pk** at low frequency.
- Thevenin resistance: R_A1‖R_A2 = 4.654 kΩ. A 47 Ω series resistor makes **R_sig = 4.701 kΩ**, matching the locked design value of 4.7 kΩ.
- The DAC filter's output impedance (about 1.5 kΩ) is in series with the 470 kΩ, so it changes the ratio by only 0.3 %. It doesn't affect the ratio as measured from the DAC node.

## 5. Distortion estimate

v_gs = v_sig · R_G/(R_G + R_sig) = 9.74 mV · 0.961 = **9.36 mV pk**, so v_gs/V_ov ≈ 0.09.

- **Square law:** HD2 = v_gs/(4V_ov) = 9.36/(4·101) = **2.3 %** (−33 dBc).
- **From the measured I_D(V_GS) near 1.5 mA** (cubic fit): HD2 = 2.3 %, HD3 = 0.03 %.
- A single-bin DFT at the fundamental rejects HD2. HD3 shifts the measured gain by about 0.03 %, so it is negligible.
- **Output level:** 9.74 mV × 7.87 = 77 mV pk at the ADC, about 95 LSB.
  - At 20 kHz the output is 0.72 · 9.74 mV · 2.1 ≈ 15 mV pk, about 18 LSB. The DFT averages over 4096 or more samples, which brings the noise well below that.
- For comparison, 20 mV of drive would give HD2 ≈ 4.7 %.

## 6. Sample budget and ADC channel order

- One ADC frame is 16 SCLK cycles at 3.125 MHz, plus chip-select timing: 272 clocks = 5.44 µs.
- **The channel order is IN0 → IN2 → IN1.** IN2 is any steady DC node; here it's the curve fixture's VD divider, which sits at about 3.0 V with the transistor removed and has a 100 nF capacitor on it.
- **Why IN2 goes in between:** the ADC's sampling capacitor arrives at each new channel still charged to the previous channel's voltage, and dumps that charge into the new node.
  - With the order IN0 → IN1, it dumped the input sine into the amplifier output 92,000 times a second, cancelling part of the inverted output.
  - **Measured effect:** the 1 kHz output was 142 mV with the ADC idle and 135 mV with it sampling, a −4 % gain error.
  - Sampling the steady IN2 node first leaves only a DC charge to dump into IN1, which doesn't follow the signal.
  - Results from IN2 are ignored.
- **Rate:** each channel is sampled every 3 frames (16.32 µs), or **61.3 kS/s per channel**. At 20 kHz that is **3.06 samples per signal cycle per channel**. That's above the Nyquist minimum of 2, and the DFT doesn't need samples locked to the signal.
- **Window:** a measurement window of at least 4096 samples per channel lasts at least 67 ms.

## 7. Wiring summary

| From | To |
|---|---|
| JP1 pin 6 (SIG_DAC) | 1 kΩ → stage-1 node (1 nF to GND) → 470 Ω → DAC node (4.7 nF to GND) |
| DAC node | ADC IN0; also 470 kΩ → v_sig node |
| v_sig node | 4.7 kΩ to GND; 47 Ω → C_C1 (replaces the separate 4.7 kΩ R_sig) |
| Level-shift node (R_B1/R_B2) | ADC IN1 |
| Curve fixture VD divider (steady DC, 100 nF) | ADC IN2: keep it connected, never floating |

Disconnect the curve-trace fixture from IN0 and IN1 while the Bode analyzer is wired, but leave its VD divider on IN2.
