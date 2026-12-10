// ============================================================================
// tb_bench_top.v - system test of bench_top.v, pin to pin
//
// The ADC model sits on the ADC pins and returns a fixed code per channel
// (plus 1 on every other conversion). A UART receiver on UART_TXD decodes
// the bytes. Each KEY[0] press must print exactly:
//     ADC,0,<mV>,<code>\r\n   ADC,1,...   ADC,2,...
// Expected values are computed here independently:
//     sum = 16*code + 8   (8 of the 16 samples carry the +1)
//     mV  = round(sum * VREF / 65536),  average code = floor(sum / 16) = code
//
// Checks:
//   1. All three lines match, for two presses with different inputs
//      (mid-range values like your divider, then 0 and full scale).
//   2. A bouncing KEY[0] press gives exactly one measurement.
//   3. No ADC datasheet timing violations.
//   4. LED[1] (busy) is high while working and low afterwards.
//
// Run from the sim folder in Questa:  vsim -c -do run_tb_bench_top.do
// ============================================================================
`timescale 1ns/1ps
module tb_bench_top;

    localparam integer VREF = 3290;
    localparam integer CPB  = 434;          // 50 MHz / 115200, clocks per UART bit

    reg        clk = 1'b0;
    reg  [1:0] key = 2'b11;                 // buttons released
    wire [7:0] led;
    wire       cs_n, saddr, sclk, sdat, txd, gate_pwm, step_sync;

    always #10 clk = ~clk;

    bench_top #(.VREF_MV(VREF), .DB_N(4)) dut (
        .CLOCK_50(clk), .KEY(key), .LED(led),
        .ADC_CS_N(cs_n), .ADC_SADDR(saddr), .ADC_SCLK(sclk), .ADC_SDAT(sdat),
        .UART_TXD(txd), .GATE_PWM(gate_pwm), .STEP_SYNC(step_sync)
    );

    adc128s022_model adc (.cs_n(cs_n), .sclk(sclk), .din(saddr), .dout(sdat));

    integer    errors = 0, lines = 0, presses_seen = 0;
    reg  [7:0] exp_b [0:63];
    reg  [7:0] got_b [0:63];
    reg  [7:0] dbuf  [0:11];
    integer    exp_len, got_len, m, n, k;

    // count accepted presses inside the design
    always @(posedge clk) if (dut.go === 1'b1) presses_seen = presses_seen + 1;

    // ---------------- expected line ----------------
    task push;
        input [7:0] b;
        begin exp_b[exp_len] = b; exp_len = exp_len + 1; end
    endtask

    task push_num;
        input integer v;
        begin
            m = v; n = 0;
            if (m == 0) begin dbuf[0] = "0"; n = 1; end
            while (m > 0) begin dbuf[n] = 8'h30 + (m % 10); m = m / 10; n = n + 1; end
            for (k = n - 1; k >= 0; k = k - 1) push(dbuf[k]);
        end
    endtask

    task build_expected;
        input integer ch, code;
        integer sum, mv;
        begin
            sum = 16 * code + 8;
            mv  = (sum * VREF + 32768) / 65536;
            exp_len = 0;
            push("A"); push("D"); push("C"); push(",");
            push_num(ch);   push(",");
            push_num(mv);   push(",");
            push_num(sum / 16);
            push(8'h0D); push(8'h0A);
        end
    endtask

    // ---------------- UART receiver ----------------
    task rx_byte;
        output [7:0] b;
        integer i;
        begin
            @(negedge txd);
            repeat (CPB / 2) @(posedge clk);
            if (txd !== 1'b0) begin
                $display("ERROR: UART start bit not low at mid-bit"); errors = errors + 1;
            end
            for (i = 0; i < 8; i = i + 1) begin
                repeat (CPB) @(posedge clk);
                b[i] = txd;
            end
            repeat (CPB) @(posedge clk);
            if (txd !== 1'b1) begin
                $display("ERROR: UART stop bit not high"); errors = errors + 1;
            end
        end
    endtask

    task rx_and_check_line;
        input integer ch, code;
        reg [7:0] b;
        integer j, ok;
        begin
            build_expected(ch, code);
            got_len = 0;
            b = 8'h00;
            while (b != 8'h0A && got_len < 60) begin
                rx_byte(b);
                got_b[got_len] = b;
                got_len = got_len + 1;
            end
            ok = (got_len == exp_len);
            for (j = 0; j < exp_len && j < got_len; j = j + 1)
                if (got_b[j] !== exp_b[j]) ok = 0;
            $write("  line: ");
            for (j = 0; j < got_len - 2 && j < 60; j = j + 1) $write("%c", got_b[j]);
            if (ok)
                $write("   ok\n");
            else begin
                $write("   MISMATCH, expected: ");
                for (j = 0; j < exp_len - 2; j = j + 1) $write("%c", exp_b[j]);
                $write("\n");
                errors = errors + 1;
            end
            lines = lines + 1;
        end
    endtask

    // ---------------- a bouncy button press ----------------
    task press_key0;
        begin
            key[0] = 1'b0; #(5 * 20);  key[0] = 1'b1; #(3 * 20);   // bounce
            key[0] = 1'b0; #(4 * 20);  key[0] = 1'b1; #(6 * 20);   // bounce
            key[0] = 1'b0; #(200 * 20);                            // held
            key[0] = 1'b1; #(2 * 20);  key[0] = 1'b0; #(3 * 20);   // release bounce
            key[0] = 1'b1;
        end
    endtask

    // ---------------- one measurement ----------------
    task measure;
        input integer c0, c1, c2;
        integer before;
        begin
            adc.fixed_code[0] = c0;
            adc.fixed_code[1] = c1;
            adc.fixed_code[2] = c2;
            before = presses_seen;
            fork
                press_key0;
                begin
                    rx_and_check_line(0, c0);
                    rx_and_check_line(1, c1);
                    rx_and_check_line(2, c2);
                end
            join
            repeat (20) @(posedge clk);
            if (presses_seen - before != 1) begin
                $display("ERROR: one bouncy press gave %0d measurements", presses_seen - before);
                errors = errors + 1;
            end
            if (led[1] !== 1'b0) begin
                $display("ERROR: LED[1] (busy) still on after printing");
                errors = errors + 1;
            end
        end
    endtask

    // busy LED must come on during a measurement
    reg saw_busy = 1'b0;
    always @(posedge clk) if (led[1] === 1'b1) saw_busy = 1'b1;

    // ---------------- stimulus ----------------
    initial begin
        adc.use_fixed = 1'b1;
        repeat (50) @(posedge clk);

        $display("Press 1: divider-like inputs");
        measure(1029, 2048, 3071);      // about 0.83 V, 1.65 V, 2.47 V at 3.29 V full scale
        repeat (2000) @(posedge clk);

        $display("Press 2: bottom and top of the range");
        measure(0, 4094, 1);            // 4094/4095 alternate: full scale

        if (adc.errors != 0) begin
            $display("ERROR: ADC model reported %0d timing violation(s)", adc.errors);
            errors = errors + 1;
        end
        if (!saw_busy) begin
            $display("ERROR: LED[1] never showed busy");
            errors = errors + 1;
        end

        if (errors == 0)
            $display("PASS: %0d lines correct, one measurement per press, no ADC timing errors", lines);
        else
            $display("FAIL: %0d error(s)", errors);
        $finish;
    end

    initial begin
        #(60_000_000);   // 60 ms; the test needs about 10 ms
        $display("FAIL: timeout after %0d lines", lines);
        $finish;
    end

endmodule
