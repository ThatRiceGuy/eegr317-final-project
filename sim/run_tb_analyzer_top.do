vlib work
vlog ../rtl/adc_spi.v ../rtl/adc_avg.v ../rtl/isqrt.v ../rtl/udiv.v ../rtl/iv_fit.v ../rtl/iv_sweep.v ../rtl/line_fmt.v ../rtl/debounce.v ../rtl/gate_pwm.v ../rtl/sine_rom.v ../rtl/dds.v ../rtl/dsm_dac.v ../rtl/sig_gen.v ../rtl/dft_meas.v ../rtl/cordic_vec.v ../rtl/bode_calc.v ../rtl/bode_sweep.v ../rtl/analyzer_top.v ../uart_tx.v ../blink/blink.v adc128s022_model.v tb_analyzer_top.v
vsim -c tb_analyzer_top
run -all
quit -f
