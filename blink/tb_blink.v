// ============================================================================
// tb_blink.v - self-checking testbench for blink.v
//
// Overrides the parameters so a half period is 50 clocks instead of 25 million,
// which keeps the simulation to a few microseconds.
//
// Checks:
//   1. led is low on every clock edge while rst is high.
//   2. The first toggle after reset comes exactly HALF + 1 clocks after the
//      last edge with rst high.
//   3. Every later toggle comes exactly HALF clocks after the previous one.
//   4. A reset in the middle of a half period clears led and restarts timing.
//   5. The LED actually keeps toggling (watchdog).
//
// Run in Questa:  vsim -c -do run_tb_blink.do
// ============================================================================
`timescale 1ns/1ps
module tb_blink;

    localparam integer CLK_HZ   = 1000;
    localparam integer BLINK_HZ = 10;
    localparam integer HALF     = CLK_HZ / (2 * BLINK_HZ);   // 50 clocks
    localparam integer NTOGGLE  = 8;                         // toggles per run

    reg  clk = 1'b0;
    reg  rst = 1'b1;
    wire led;

    always #10 clk = ~clk;   // 20 ns period; the absolute value doesn't matter

    blink #(.CLK_HZ(CLK_HZ), .BLINK_HZ(BLINK_HZ)) dut (
        .clk(clk), .rst(rst), .led(led)
    );

    integer errors   = 0;
    integer cyc      = 0;   // clock edges seen
    integer last     = 0;   // edge of the previous toggle, or of the last reset edge
    integer toggles  = 0;
    integer expected;
    reg     first    = 1'b1;  // next toggle is the first one after a reset
    reg     led_prev = 1'b0;

    // ---------------- monitor: runs just after every rising edge ----------------
    always @(posedge clk) begin
        #1;
        cyc = cyc + 1;
        if (rst) begin
            if (led !== 1'b0) begin
                $display("ERROR: led is %b while rst is high (edge %0d)", led, cyc);
                errors = errors + 1;
            end
            first = 1'b1;
            last  = cyc;
        end else if (led !== led_prev) begin
            expected = first ? HALF + 1 : HALF;
            if (cyc - last != expected) begin
                $display("ERROR: toggle %0d came %0d clocks after the %s, expected %0d",
                         toggles + 1, cyc - last,
                         first ? "reset" : "previous toggle", expected);
                errors = errors + 1;
            end
            first   = 1'b0;
            last    = cyc;
            toggles = toggles + 1;
        end
        led_prev = led;
    end

    // ---------------- stimulus ----------------
    initial begin
        repeat (3) @(posedge clk);
        @(negedge clk) rst = 1'b0;

        wait (toggles == NTOGGLE);

        // reset in the middle of a half period
        repeat (HALF / 3) @(negedge clk);
        rst = 1'b1;
        repeat (2) @(negedge clk);
        rst = 1'b0;

        wait (toggles == 2 * NTOGGLE);
        repeat (2) @(posedge clk);

        if (errors == 0)
            $display("PASS: %0d toggles, %0d clocks apart, reset checked", toggles, HALF);
        else
            $display("FAIL: %0d error(s)", errors);
        $finish;
    end

    // ---------------- watchdog ----------------
    initial begin
        #(4 * 2 * NTOGGLE * HALF * 20);   // about 4x the time the test needs
        $display("FAIL: timeout, only %0d of %0d toggles seen", toggles, 2 * NTOGGLE);
        $finish;
    end

endmodule
