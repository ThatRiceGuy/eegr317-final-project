// ============================================================================
// cordic_vec.v - iterative CORDIC in vectoring mode: magnitude and angle
//
//   mag = K * sqrt(x^2 + y^2),  K = 1.6467602 (cancels in a ratio of two mags)
//   ang = atan2(y, x), 32-bit turns: 2^32 = 360 deg (wraps naturally)
//
// Quadrant handling: CORDIC only converges for |angle| < 99.9 deg, so a
// vector with x < 0 is first rotated by 180 deg (x, y negated, ang = 2^31).
// Then 30 micro-rotations, one per clock, drive y to 0:
//   y >= 0: x += y>>i, y -= x>>i, z += atan(2^-i)
//   y <  0: x -= y>>i, y += x>>i, z -= atan(2^-i)
// Angle error after 30 steps: < 2 LSB of 2^-32 turn (~2e-7 deg), far below
// what the inputs' own resolution allows.
// Width: inputs < 2^47 -> |mag| < 2^47 * 1.414 * 1.647 < 2^49, so W = 50.
// ============================================================================
module cordic_vec #(
    parameter W = 50
)(
    input  wire                clk,
    input  wire                rst,
    input  wire                start,      // one-cycle pulse; xin, yin copied
    input  wire signed [W-1:0] xin,
    input  wire signed [W-1:0] yin,
    output reg  [W-1:0]        mag,
    output reg  [31:0]         ang,
    output reg                 done,
    output wire                busy
);
    localparam integer ITER = 30;

    function [31:0] atan_tab;           // round(atan(2^-i) / (2*pi) * 2^32)
        input [4:0] i;
        case (i)
            5'd0:  atan_tab = 32'd536870912;  5'd1:  atan_tab = 32'd316933406;
            5'd2:  atan_tab = 32'd167458907;  5'd3:  atan_tab = 32'd85004756;
            5'd4:  atan_tab = 32'd42667331;   5'd5:  atan_tab = 32'd21354465;
            5'd6:  atan_tab = 32'd10679838;   5'd7:  atan_tab = 32'd5340245;
            5'd8:  atan_tab = 32'd2670163;    5'd9:  atan_tab = 32'd1335087;
            5'd10: atan_tab = 32'd667544;     5'd11: atan_tab = 32'd333772;
            5'd12: atan_tab = 32'd166886;     5'd13: atan_tab = 32'd83443;
            5'd14: atan_tab = 32'd41722;      5'd15: atan_tab = 32'd20861;
            5'd16: atan_tab = 32'd10430;      5'd17: atan_tab = 32'd5215;
            5'd18: atan_tab = 32'd2608;       5'd19: atan_tab = 32'd1304;
            5'd20: atan_tab = 32'd652;        5'd21: atan_tab = 32'd326;
            5'd22: atan_tab = 32'd163;        5'd23: atan_tab = 32'd81;
            5'd24: atan_tab = 32'd41;         5'd25: atan_tab = 32'd20;
            5'd26: atan_tab = 32'd10;         5'd27: atan_tab = 32'd5;
            5'd28: atan_tab = 32'd3;          5'd29: atan_tab = 32'd1;
            default: atan_tab = 32'd0;
        endcase
    endfunction

    reg signed [W-1:0] x, y;
    reg        [31:0]  z;
    reg        [4:0]   i;
    reg                run;

    wire signed [W-1:0] xs = x >>> i;
    wire signed [W-1:0] ys = y >>> i;

    assign busy = run;

    always @(posedge clk) begin
        done <= 1'b0;
        if (rst) begin
            run <= 1'b0; x <= 0; y <= 0; z <= 32'd0; i <= 5'd0;
            mag <= 0; ang <= 32'd0;
        end else if (start && !run) begin
            run <= 1'b1;
            i   <= 5'd0;
            if (xin < 0) begin
                x <= -xin; y <= -yin; z <= 32'h8000_0000;
            end else begin
                x <=  xin; y <=  yin; z <= 32'd0;
            end
        end else if (run) begin
            if (y >= 0) begin
                x <= x + ys; y <= y - xs; z <= z + atan_tab(i);
            end else begin
                x <= x - ys; y <= y + xs; z <= z - atan_tab(i);
            end
            if (i == ITER - 1) begin
                run <= 1'b0;
            end
            i <= i + 5'd1;
        end
        // results one clock after the last micro-rotation
        if (run && i == ITER - 1) begin
            // x, y, z still hold the pre-update values here; finish this step
            if (y >= 0) begin
                mag <= x + ys; ang <= z + atan_tab(i);
            end else begin
                mag <= x - ys; ang <= z - atan_tab(i);
            end
            done <= 1'b1;
        end
    end
endmodule
