// ============================================================================
// debounce.v - synchronizer + debouncer for an active-low pushbutton
//
// The button is asynchronous, so it goes through two flip-flops first
// (slide 13). Then the debounced level only changes after the synchronized
// input has held a new value for 2^N clocks without a bounce
// (N = 20: 2^20 / 50 MHz = 21 ms).
//
//   pressed  debounced level, 1 while the button is held
//   press    one-clock pulse when a press is accepted
// ============================================================================
module debounce #(
    parameter N = 20
)(
    input  wire clk,
    input  wire btn_n,          // raw pin, active low (KEY[x])
    output reg  pressed = 1'b0,
    output reg  press   = 1'b0
);

    reg         s0 = 1'b1, s1 = 1'b1;   // synchronizer, button released at power-up
    reg [N-1:0] cnt = {N{1'b0}};

    always @(posedge clk) begin
        s0    <= btn_n;
        s1    <= s0;
        press <= 1'b0;
        if (~s1 == pressed) begin
            cnt <= {N{1'b0}};               // no change, or it bounced back
        end else if (&cnt) begin
            pressed <= ~s1;                 // held long enough: accept it
            press   <= ~s1;
            cnt     <= {N{1'b0}};
        end else begin
            cnt <= cnt + 1'b1;
        end
    end

endmodule
