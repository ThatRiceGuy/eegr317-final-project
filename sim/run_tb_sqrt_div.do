vlib work
vlog ../rtl/isqrt.v ../rtl/udiv.v tb_sqrt_div.v
vsim -c tb_sqrt_div
run -all
quit -f
