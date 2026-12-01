// ============================================================================
// de0_nano_top.v - top level for the LED blink test on the DE0-Nano
//
// LED[0] blinks at 1 Hz. Holding KEY[0] resets the blinker (LED[0] goes off).
// The other LEDs stay off. Top level is wires and instances only, plus the
// two-flop synchronizer the pushbutton needs.
// ============================================================================
module de0_nano_top (
    input  wire       CLOCK_50,
    input  wire [1:0] KEY,       // active low
    output wire [7:0] LED
);

    // KEY[0] is asynchronous and active low: synchronize it before use.
    // Both flops power up high, so the design starts in reset.
    reg rst_meta = 1'b1;
    reg rst_sync = 1'b1;
    always @(posedge CLOCK_50) begin
        rst_meta <= ~KEY[0];
        rst_sync <= rst_meta;
    end

    wire led0;

    blink #(.CLK_HZ(50_000_000), .BLINK_HZ(1)) u_blink (
        .clk(CLOCK_50),
        .rst(rst_sync),
        .led(led0)
    );

    assign LED = {7'b0000000, led0};

endmodule
