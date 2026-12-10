vlib work
vlog ../rtl/adc_spi.v ../rtl/line_fmt.v ../rtl/adc_bench.v ../rtl/debounce.v ../rtl/bench_top.v ../uart_tx.v ../blink/blink.v adc128s022_model.v tb_bench_top.v
vsim -c tb_bench_top
run -all
quit -f
