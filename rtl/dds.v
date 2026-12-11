// ============================================================================
// dds.v - 32-bit phase accumulator
//
//   f_out = ftw * 50 MHz / 2^32   (resolution 0.0116 Hz)
//   ftw   = round(f_Hz * 2^32 / 50e6)  e.g. 1 kHz -> 85899
//   phase: full 32-bit phase, 0 .. 2^32-1 = 0 .. 360 deg
//   wrap:  one-cycle pulse when the accumulator rolls over (start of a cycle)
//   clr:   sets the phase to 0 (used when the sweep changes frequency)
// ============================================================================
module dds (
    input  wire        clk,
    input  wire        rst,
    input  wire        clr,
    input  wire [31:0] ftw,
    output reg  [31:0] phase,
    output reg         wrap
);
    always @(posedge clk) begin
        if (rst | clr) begin
            phase <= 32'd0;
            wrap  <= 1'b0;
        end else begin
            {wrap, phase} <= {1'b0, phase} + {1'b0, ftw};
        end
    end
endmodule
