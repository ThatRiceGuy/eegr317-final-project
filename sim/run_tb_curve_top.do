vlib work
vlog ../rtl/adc_spi.v ../rtl/adc_avg.v ../rtl/isqrt.v ../rtl/udiv.v ../rtl/iv_fit.v ../rtl/iv_sweep.v ../rtl/line_fmt.v ../rtl/debounce.v ../rtl/gate_pwm.v ../rtl/curve_top.v ../uart_tx.v ../blink/blink.v adc128s022_model.v tb_curve_top.v
vsim -c tb_curve_top
run -all
quit -f
