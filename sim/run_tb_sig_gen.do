vlib work
vlog ../rtl/sine_rom.v ../rtl/dds.v ../rtl/dsm_dac.v ../rtl/sig_gen.v tb_sig_gen.v
vsim -c tb_sig_gen
run -all
quit -f
