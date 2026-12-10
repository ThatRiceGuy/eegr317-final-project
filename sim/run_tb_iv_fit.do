vlib work
vlog ../rtl/isqrt.v ../rtl/udiv.v ../rtl/iv_fit.v tb_iv_fit.v
vsim -c tb_iv_fit
run -all
quit -f
