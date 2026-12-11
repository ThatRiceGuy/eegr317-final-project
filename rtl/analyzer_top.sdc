# 50 MHz board clock
create_clock -name CLOCK_50 -period 20.000 [get_ports CLOCK_50]
derive_clock_uncertainty

# Buttons, switches and LEDs: slow, asynchronous to the clock.
set_false_path -from [get_ports {KEY[*] SW[*]}]
set_false_path -to   [get_ports {LED[*]}]

# UART: one bit lasts 434 clocks, so pin timing is irrelevant.
set_false_path -to   [get_ports UART_TXD]

# ADC: adc_spi makes SCLK itself from registers and spaces every edge
# 8 clocks (160 ns) apart, so setup/hold at the pins is met by design
# (datasheet needs 10 ns). Not timed against CLOCK_50.
set_false_path -to   [get_ports {ADC_CS_N ADC_SADDR ADC_SCLK}]
set_false_path -from [get_ports ADC_SDAT]

# Gate PWM and the delta-sigma DAC both go straight into RC filters.
set_false_path -to   [get_ports {GATE_PWM SIG_DAC}]
