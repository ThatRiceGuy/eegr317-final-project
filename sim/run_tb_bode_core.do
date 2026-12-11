vlib work
vlog ../rtl/sine_rom.v ../rtl/dds.v ../rtl/dsm_dac.v ../rtl/sig_gen.v ../rtl/dft_meas.v ../rtl/cordic_vec.v ../rtl/udiv.v ../rtl/bode_calc.v tb_bode_core.v
vsim -c tb_bode_core
run -all
quit -f
