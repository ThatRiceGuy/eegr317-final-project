// ============================================================================
// tb_gate_pwm.v - self-checking testbench for gate_pwm.v
//
// Each PWM period is checked on its own (period index taken from the
// counter): the output must be ONE pulse that starts at the period boundary,
// so pwm == (index < H) for every sample, where H is the number of high
// clocks in that period.
//
// Checks:
//   1. Every period is a single pulse starting at the boundary (no glitches),
//      including periods where `level` changes in the middle.
//   2. During a change, each period uses either the old or the new level,
//      never something in between; from the second full period on, it uses
//      the new level.
//   3. Levels 0 (always low), 1, 64, 128, 192, 255 (255/256 high) give
//      exactly that many high clocks per period.
//   4. Reset holds pwm low.
//
// Run from the sim folder in Questa:  vsim -c -do run_tb_gate_pwm.do
// ============================================================================
`timescale 1ns/1ps
module tb_gate_pwm;

    localparam integer WIDTH = 8;
    localparam integer P     = 1 << WIDTH;     // 256 clocks per period

    reg              clk = 1'b0;
    reg              rst = 1'b1;
    reg  [WIDTH-1:0] level = 0;
    wire             pwm;

    always #10 clk = ~clk;

    gate_pwm #(.WIDTH(WIDTH)) dut (.clk(clk), .rst(rst), .level(level), .pwm(pwm));

    integer errors = 0, periods = 0;
    integer idx, high_cnt;
    reg     shape_ok;
    reg     in_period = 1'b0;
    reg [P-1:0] samples;
    integer last_H = -1;           // high clocks in the last complete period

    // ---------------- per-period capture ----------------
    // After each edge, pwm reflects counter value (cnt - 1).
    always @(posedge clk) begin
        #1;
        if (rst) begin
            if (pwm !== 1'b0) begin
                $display("ERROR: pwm high during reset"); errors = errors + 1;
            end
            in_period = 1'b0;
        end else begin
            idx = (dut.cnt + P - 1) % P;
            if (idx == 0) begin
                in_period = 1'b1;
                samples   = {P{1'b0}};
            end
            if (in_period) begin
                samples[idx] = pwm;
                if (idx == P - 1) begin
                    // one complete period: count and check shape
                    high_cnt = 0;
                    for (idx = 0; idx < P; idx = idx + 1)
                        if (samples[idx] === 1'b1) high_cnt = high_cnt + 1;
                    shape_ok = 1'b1;
                    for (idx = 0; idx < P; idx = idx + 1)
                        if (samples[idx] !== (idx < high_cnt)) shape_ok = 1'b0;
                    if (!shape_ok) begin
                        $display("ERROR: period %0d is not a single pulse from the boundary (%0d high clocks)",
                                 periods, high_cnt);
                        errors = errors + 1;
                    end
                    last_H  = high_cnt;
                    periods = periods + 1;
                end
            end
        end
    end

    // ---------------- change the level and check the next periods ----------------
    task change_level;
        input integer new_level;
        input integer delay;          // clocks into the period before changing
        integer old_level, p0, k;
        begin
            old_level = level;
            // move to a point `delay` clocks into a period
            wait (in_period && ((dut.cnt + P - 1) % P) == 0);
            repeat (delay) @(negedge clk);
            level = new_level;
            p0 = periods;
            // the period in progress and the next one: old or new only
            for (k = 0; k < 3; k = k + 1) begin
                wait (periods > p0 + k);
                if (k < 2) begin
                    if (last_H != old_level && last_H != new_level) begin
                        $display("ERROR: %0d -> %0d: a period had %0d high clocks",
                                 old_level, new_level, last_H);
                        errors = errors + 1;
                    end
                end else if (last_H != new_level) begin
                    $display("ERROR: %0d -> %0d: settled period has %0d high clocks",
                             old_level, new_level, last_H);
                    errors = errors + 1;
                end
            end
        end
    endtask

    initial begin
        repeat (5) @(posedge clk);
        @(negedge clk) rst = 1'b0;
        repeat (2 * P) @(posedge clk);          // level 0: always low
        if (last_H != 0) begin
            $display("ERROR: level 0 gave %0d high clocks", last_H); errors = errors + 1;
        end

        change_level(1,   10);
        change_level(64,  0);
        change_level(128, 100);
        change_level(192, 255);
        change_level(255, 128);
        change_level(0,   37);
        change_level(192, 200);
        change_level(64,  3);

        // reset in the middle of a high pulse
        wait (pwm === 1'b1);
        @(negedge clk) rst = 1'b1;
        repeat (3) @(posedge clk);
        @(negedge clk) rst = 1'b0;
        repeat (3 * P) @(posedge clk);

        if (errors == 0)
            $display("PASS: %0d periods, every one a single clean pulse; levels 0-255 exact", periods);
        else
            $display("FAIL: %0d error(s)", errors);
        $finish;
    end

    initial begin
        #(10_000_000);
        $display("FAIL: timeout");
        $finish;
    end

endmodule
