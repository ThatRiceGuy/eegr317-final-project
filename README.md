# EEGR317 final project: MOSFET curve tracer and Bode analyzer

This is a Verilog instrument on a Terasic DE0-Nano (Cyclone IV E, EP4CE22F17C6), Team parameter Set C. It has two parts:

- **Curve tracer (Phase 1).** It sweeps the gate of a 2N7000 and measures the drain current with the onboard ADC. Then it fits the square-law model on the FPGA and prints `IV` and `FIT` lines over UART.
- **Bode analyzer (Phase 2).** It drives a common-source amplifier from a DDS and a delta-sigma DAC. It measures input and output with a single-bin DFT and CORDIC, and prints gain and phase from 10 Hz to 19.95 kHz.

All measurement, fitting and signal processing run on the FPGA. The PC only logs and plots what the board sends.

The full write-up is `EEGR 317 final report MOSFET curve tracer and Bode analyzer.docx`.

## Results (Set C)

| | Target | Locked prediction | Measured |
|---|---|---|---|
| Vt / Kn (numbered 2N7000) | – | – | 1.495 V / 0.227 A/V² (FPGA fit) |
| I_D (DC bias) | 1.5 mA | 1.463 mA | 1.462 mA |
| Midband gain | 8 | 7.81 | 6.96 (−10.9 %) |
| f_L | 50 Hz | 48.9 Hz | 51.1 Hz (+4.5 %) |
| f_H | 6 kHz | 5.62 kHz | 6.11 kHz (+8.7 %) |
| 1 kHz check vs. scope | within 5 % / 5° | – | −1.1 % / 0.5° |

The measured values are within the acceptance limits of ±15 % for gain and ±25 % for the corners. With C_gd,ext removed (the Miller comparison), the gain stays flat to 20 kHz.

## Repository layout

```
Final_Project.qpf            Quartus project (revisions: analyzer, curveTracer, sigTest)
analyzer.qsf                 final design: curve trace + Bode analyzer   (top: rtl/analyzer_top.v)
curveTracer.qsf              Phase 1 curve tracer on its own             (top: rtl/curve_top.v)
sigTest.qsf                  Checkpoint 3 bring-up: DDS sine on the DAC  (top: rtl/sig_test_top.v)
uart_tx.v, tb_uart_tx.v      UART transmitter and its testbench (provided by the course)
serial_log.py                logs the board's UART lines to a plain-text file
fpga_plot.py                 TA plotting script: reads, saves CSVs, plots IV and Bode
example_run.log              TA sample log of the UART line format (not our data)
rtl/                         all synthesizable Verilog, timing constraints, pin assignments
sim/                         testbenches, ADC model, Python reference models, Questa scripts
blink/                       first bring-up design; blink.v is the heartbeat LED in every top
design/                      amplifier and front-end calculations, schematic, block diagram
logs/                        raw UART logs, CSVs and plots from every bench run
```

### rtl/

| File | Purpose |
|---|---|
| analyzer_top.v | Final top. KEY0 runs the curve trace and KEY1 the Bode sweep; SW0 repeats the 1 kHz point. It holds the measured component values as parameters. |
| curve_top.v | Phase 1 top: curve trace only. |
| bench_top.v, adc_bench.v | Checkpoint 1 bench check: prints IN0–IN2 readings for comparison with a DMM. |
| sig_test_top.v | Checkpoint 3 bring-up: fixed-frequency sine for the scope FFT. |
| adc_spi.v | ADC128S022 SPI controller with channel sequencing. The Bode order is IN0 → IN2 → IN1 to stop ADC kickback. |
| adc_avg.v | 16-sample averaging per channel. |
| gate_pwm.v, step_gen.v | 8-bit gate PWM DAC, and the step generator for the settling-time capture. |
| iv_sweep.v | Gate sweep: settle, average, fixed-point V_GS / I_D / V_DS, I_max stop, saturation flag. |
| iv_fit.v, isqrt.v, udiv.v | Two-pass least-squares fit of √I_D against V_GS, with integer square root and divider. |
| dds.v, sine_rom.v, sine_rom.hex | 32-bit DDS and 4096 × 16-bit dual-port sine ROM. |
| dsm_dac.v, sig_gen.v | First-order delta-sigma DAC, and the generator wrapper. |
| dft_meas.v | Single-bin DFT of both channels against the DDS phase latched for each sample. |
| cordic_vec.v, bode_calc.v | CORDIC vectoring to magnitude and phase; gain ×1000 and phase ×10. |
| bode_sweep.v | 34-point log sweep (10 points per decade), settling and the 1 kHz repeat mode. |
| line_fmt.v, debounce.v | ASCII line formatter for the UART, and key debounce. |
| *_pins.qsf, *.sdc | Pin assignments and 50 MHz timing constraints for each top. |

### sim/

Run each script from inside `sim/` with `vsim -c -do <script>`. Every testbench prints PASS or FAIL.

| Script | Checks |
|---|---|
| run_tb_adc_spi.do | ADC controller against `adc128s022_model.v` (written from the datasheet timing) |
| run_tb_gate_pwm.do | gate PWM DAC and step |
| run_tb_line_fmt.do | UART line formatter |
| run_tb_bench_top.do | Checkpoint 1 bench top |
| run_tb_sqrt_div.do | integer square root and divider |
| run_tb_iv_fit.do | fit against `fit_vectors.txt`, made by the Python reference `fit_ref.py` |
| run_tb_curve_top.do | full curve tracer with the ADC model |
| run_tb_sig_gen.do | DDS, sine ROM and delta-sigma DAC |
| run_tb_bode_core.do | DFT and CORDIC against `bode_vectors.txt`, made by `bode_ref.py` |
| run_tb_analyzer_top.do | full analyzer |

`gen_sine_rom.py` regenerates `rtl/sine_rom.hex`.

### design/

| File | Contents |
|---|---|
| amp_design.md, amp_calc.py | Checkpoint 2 amplifier design: device model, bias, gain, f_L, the Miller calculation for f_H, locked predictions and the DC check. `py design/amp_calc.py` reproduces every number. |
| bode_frontend.md, frontend_calc.py | Checkpoint 3 front end: DAC choice, reconstruction filter, attenuator, distortion and the ADC sample budget. |
| 2N7000 Amplifier Schematic.png | The amplifier and attenuator as built. |
| system_block_diagram.png | Block diagram of the whole system. |

### logs/

| Folder / file | Run |
|---|---|
| cp1_sweep.* | first IV sweep (Checkpoint 1 sign-off) |
| sweep_fast/, sweep_slow/ | 60 ms and 600 ms per point; fast run2 is the design fit |
| curve_part2/ | curve trace of a second 2N7000 |
| cp3/signoff_1khz.log | 1 kHz gain and phase sign-off against the scope |
| cp3/bode_sweep_before_fix.*, after_fix.* | full sweep before and after the ADC channel-order fix |
| cp3/bode_sweep_no_cgd.*, miller_comparison.png | sweep with C_gd,ext removed (Miller comparison) |

## Building and running

1. **Compile.** Open `Final_Project.qpf` in Quartus Prime Lite 25.1, pick the `analyzer` revision, and compile. The output is `output_files/analyzer.sof`; build files are not tracked in Git.
2. **Program.** In Quartus Programmer, select USB-Blaster, add `output_files/analyzer.sof`, and click Start.
3. **Log.** Connect a CP2102 USB-UART adapter at 115200 baud, then run:
   ```
   py serial_log.py logs\run1.log --port COM8 --stop-at-done
   ```
   Change `COM8` to the adapter's port.
4. **Run.** Press KEY0 for a curve trace or KEY1 for a Bode sweep.
5. **Plot.**
   ```
   py fpga_plot.py --replay logs\run1.log --predict Av=7.81,fL=48.9,fH=5620
   ```

The Python scripts need `pip install pyserial matplotlib numpy`.

LEDs:
- LED0: heartbeat
- LED1: curve trace running
- LED2: ADC running
- LED3: Bode sweep running
- LED4: 1 kHz repeat mode

The design resets only at power-up or programming.

### Wiring (JP1 header)

| Signal | FPGA pin | Connection |
|---|---|---|
| UART_TXD | D3 | JP1 pin 2 → CP2102 RXD |
| GATE_PWM | C3 | JP1 pin 4 → gate filter (10 kΩ, 1 µF) |
| SIG_DAC | A3 | JP1 pin 6 → DAC filter (1 kΩ/1 nF, then 470 Ω/4.7 nF) |
| 5 V / 3.3 V / GND | – | JP1 pins 11 / 29 / 12 |

| ADC channel | Curve trace | Bode sweep |
|---|---|---|
| IN0 | V_G | DAC node (attenuator input) |
| IN1 | V_S across R_sense (21.98 Ω) | amplifier output after the 10k/10k level shift |
| IN2 | V_D through the 9.848k/14.785k divider | keep the fixture's V_D divider connected (never floating) |

The measured component values are parameters in `rtl/analyzer_top.v`:
- VREF = 3290 mV
- R_sense
- the drain divider
- the attenuator (460.9 kΩ / 4.657 kΩ)

If you change any of those parts, update the parameters and recompile.

### UART format (115200 8N1)

```
IV,<vgs_mV>,<id_uA>,<sat 0|1>
FIT,<vt_mV>,<kn_uA_per_V2>
BODE,<f_Hz>,<gain_x1000>,<phase_deg_x10>
DONE
```

## Tags

| Tag | Milestone |
|---|---|
| checkpoint-1 | curve tracer, ADC bench check, first IV sweep |
| checkpoint-2 | on-FPGA fit and the locked amplifier predictions |
| checkpoint-2-amp | Checkpoint 2 amplifier build |
| checkpoint-3 | Bode analyzer core, 1 kHz sign-off |
| checkpoint-3-final | ADC channel-order fix, with before and after sweeps |
| final | submitted design, data and report |
