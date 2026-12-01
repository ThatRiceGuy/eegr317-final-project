// ============================================================================
// blink.v - toggles an LED at BLINK_HZ using a one-cycle enable (no divided clock)
//
// One clock domain: a counter makes a one-cycle `tick` every HALF clocks, and
// the LED flip-flop toggles only on that tick. At 50 MHz and BLINK_HZ = 1,
// HALF = 25,000,000, so the LED is on for 0.5 s and off for 0.5 s.
//
// Timing (checked by tb_blink.v):
//   - rst holds led low and clears the counter.
//   - The first toggle comes HALF + 1 clocks after the last clock edge with rst
//     high (HALF clocks to reach the tick, one more for the LED flip-flop).
//   - After that, toggles are exactly HALF clocks apart.
//
// HALF must be at least 2.
// ============================================================================
module blink #(
    parameter CLK_HZ   = 50_000_000,
    parameter BLINK_HZ = 1
)(
    input  wire clk,
    input  wire rst,    // synchronous, active high
    output reg  led
);

    localparam integer HALF = CLK_HZ / (2 * BLINK_HZ);   // clocks per half period
    localparam integer W    = $clog2(HALF);              // counter holds 0 .. HALF-1

    reg [W-1:0] cnt;
    reg         tick;   // one-cycle enable pulse every HALF clocks

    always @(posedge clk) begin
        if (rst) begin
            cnt  <= {W{1'b0}};
            tick <= 1'b0;
        end else if (cnt == HALF - 1) begin
            cnt  <= {W{1'b0}};
            tick <= 1'b1;
        end else begin
            cnt  <= cnt + 1'b1;
            tick <= 1'b0;
        end
    end

    always @(posedge clk) begin
        if (rst)
            led <= 1'b0;
        else if (tick)
            led <= ~led;
    end

endmodule
