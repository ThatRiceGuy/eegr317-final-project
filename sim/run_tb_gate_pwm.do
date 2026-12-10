vlib work
vlog ../rtl/gate_pwm.v tb_gate_pwm.v
vsim -c tb_gate_pwm
run -all
quit -f
