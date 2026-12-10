// ============================================================================
// step_gen.v - repeating step for the gate DAC settling measurement
//
// Alternates `level` between LO and HI every HALF clocks and drives `hi`
// with the current state, which goes to a header pin as a scope trigger.
// HALF = 10,000,000 at 50 MHz = 200 ms per level: 20 time constants of the
// 10 ms RC filter, so every step settles fully before the next one.
// ============================================================================
module step_gen #(
    parameter       HALF = 10_000_000,
    parameter [7:0] LO   = 8'd64,      // 64/256 * 3.3 V = 0.82 V
    parameter [7:0] HI   = 8'd192      // 192/256 * 3.3 V = 2.47 V
)(
    input  wire       clk,
    input  wire       rst,
    output reg        hi,
    output wire [7:0] level
);

    localparam integer CW = $clog2(HALF);

    reg [CW-1:0] cnt;

    always @(posedge clk) begin
        if (rst) begin
            cnt <= {CW{1'b0}};
            hi  <= 1'b0;
        end else if (cnt == HALF - 1) begin
            cnt <= {CW{1'b0}};
            hi  <= ~hi;
        end else begin
            cnt <= cnt + 1'b1;
        end
    end

    assign level = hi ? HI : LO;

endmodule
