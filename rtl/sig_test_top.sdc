# 50 MHz board clock
create_clock -name CLOCK_50 -period 20.000 [get_ports CLOCK_50]
derive_clock_uncertainty

# Switches and LEDs: slow, asynchronous to the clock.
set_false_path -from [get_ports {SW[*]}]
set_false_path -to   [get_ports {LED[*]}]

# Delta-sigma bit stream: goes straight into an RC filter (corners 34 and 72 kHz),
# so output pin timing is irrelevant.
set_false_path -to   [get_ports SIG_DAC]
