// ============================================================================
// gate_pwm.v - PWM DAC for the MOSFET gate (followed by an external RC filter)
//
// Duty cycle = level / 2^WIDTH, so after the RC filter
//     VG = level / 2^WIDTH * VCCIO        (VCCIO = 3.3 V header I/O)
// WIDTH = 8 at 50 MHz: period 256 clocks -> 195.3 kHz, 12.9 mV per step.
// Highest output is 255/256 of VCCIO (100% duty is not reachable).
//
// `level` is copied only at the end of a PWM period, so a change never
// produces a cut-short or doubled pulse: every period is a single pulse
// that starts at the period boundary and lasts exactly its level in clocks.
//
// RC filter used with it (see the design notes):
//   R = 10 kOhm, C = 1 uF -> tau = 10 ms
//   ripple (worst, 50% duty) ~ VCCIO * 0.25 / (f_pwm * tau) = 0.42 mV p-p
//   settling to 1%: 4.6 tau = 46 ms
// ============================================================================
module gate_pwm #(
    parameter WIDTH = 8
)(
    input  wire             clk,
    input  wire             rst,      // synchronous, active high
    input  wire [WIDTH-1:0] level,
    output reg              pwm
);

    reg [WIDTH-1:0] cnt;
    reg [WIDTH-1:0] level_r;          // level used for the current period

    always @(posedge clk) begin
        if (rst) begin
            cnt     <= {WIDTH{1'b0}};
            level_r <= {WIDTH{1'b0}};
            pwm     <= 1'b0;
        end else begin
            cnt <= cnt + 1'b1;
            if (cnt == {WIDTH{1'b1}})
                level_r <= level;     // takes effect when cnt wraps to 0
            pwm <= (cnt < level_r);
        end
    end

endmodule
