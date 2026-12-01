vlib work
vlog ../rtl/adc_spi.v adc128s022_model.v tb_adc_spi.v
vsim -c tb_adc_spi
run -all
quit -f
