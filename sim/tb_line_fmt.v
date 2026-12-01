// ============================================================================
// tb_line_fmt.v - self-checking testbench for line_fmt.v
//
// Reference: the expected line is built here with integer division by 10,
// a different algorithm from the hardware's double dabble, so a bug in one
// can't hide in the other.
//
// Checks:
//   1. Every line matches the reference byte for byte: tag, commas, sign,
//      digits with no leading zeros, "\r\n".
//   2. Valid/ready rule: once tx_valid is high, it stays high with the same
//      tx_data until the byte is taken.
//   3. The receiver stalls at random (and, in the second half, for long
//      stretches), the way uart_tx's ready does.
//   4. Inputs are copied on start: they are scrambled right after start, and
//      a second start is pulsed while busy; neither may change the line.
//   5. busy is low and done has pulsed once at the end of every line.
// Cases: the project's record types (IV, FIT, BODE, DONE, ADC), edge values
// (0, +-1, 9/10, 99/100, the most positive and most negative 24-bit values),
// 0-3 fields, tags of 1-4 characters, then 400 random lines.
//
// Run from the sim folder in Questa:  vsim -c -do run_tb_line_fmt.do
// ============================================================================
`timescale 1ns/1ps
module tb_line_fmt;

    localparam integer W      = 24;
    localparam integer N_RAND = 400;

    reg               clk = 1'b0;
    reg               rst = 1'b1;
    reg               start = 1'b0;
    reg  [31:0]       tag = 32'd0;
    reg  [2:0]        tag_len = 3'd1;
    reg  [1:0]        nfields = 2'd0;
    reg  signed [W-1:0] f0 = 0, f1 = 0, f2 = 0;
    reg               tx_ready = 1'b0;
    wire [7:0]        tx_data;
    wire              tx_valid, busy, done;

    always #10 clk = ~clk;

    line_fmt #(.W(W)) dut (
        .clk(clk), .rst(rst), .start(start),
        .tag(tag), .tag_len(tag_len), .nfields(nfields),
        .f0(f0), .f1(f1), .f2(f2),
        .tx_data(tx_data), .tx_valid(tx_valid), .tx_ready(tx_ready),
        .busy(busy), .done(done)
    );

    reg  [7:0] exp_b [0:63];
    reg  [7:0] got_b [0:63];
    reg  [7:0] dbuf  [0:11];
    integer    exp_len, got_len, done_cnt;
    integer    errors = 0, lines = 0;
    integer    seed = 317;
    integer    k, n, m, r;
    reg        long_stalls = 1'b0;
    reg        pending = 1'b0;
    reg  [7:0] pending_data;

    // ---------------- receiver: random ready ----------------
    always @(negedge clk) begin
        if (long_stalls)
            tx_ready <= (($random(seed) & 15) == 0);    // ready 1 cycle in 16
        else
            tx_ready <= (($random(seed) & 3) != 0);     // ready 3 cycles in 4
    end

    // ---------------- capture and protocol check ----------------
    always @(posedge clk) begin
        if (pending && (tx_valid !== 1'b1 || tx_data !== pending_data)) begin
            $display("ERROR: line %0d: tx_valid/tx_data changed before the byte was taken", lines + 1);
            errors = errors + 1;
        end
        if (tx_valid === 1'b1 && tx_ready === 1'b1) begin
            if (got_len < 64) got_b[got_len] = tx_data;
            got_len = got_len + 1;
        end
        pending      = (tx_valid === 1'b1) && (tx_ready !== 1'b1);
        pending_data = tx_data;
        if (done === 1'b1) done_cnt = done_cnt + 1;
    end

    // ---------------- reference line ----------------
    task push;
        input [7:0] b;
        begin
            exp_b[exp_len] = b;
            exp_len = exp_len + 1;
        end
    endtask

    task push_num;
        input integer v;
        begin
            m = v;
            if (m < 0) begin
                push("-");
                m = -m;
            end
            n = 0;
            if (m == 0) begin
                dbuf[0] = "0";
                n = 1;
            end
            while (m > 0) begin
                dbuf[n] = 8'h30 + (m % 10);
                m = m / 10;
                n = n + 1;
            end
            for (k = n - 1; k >= 0; k = k - 1)
                push(dbuf[k]);
        end
    endtask

    task show;   // print a captured or expected line readably
        input integer which;   // 0 = expected, 1 = got
        integer j, len;
        reg [7:0] c;
        begin
            len = which ? got_len : exp_len;
            if (len > 64) len = 64;
            for (j = 0; j < len; j = j + 1) begin
                c = which ? got_b[j] : exp_b[j];
                if (c == 8'h0D)      $write("\\r");
                else if (c == 8'h0A) $write("\\n");
                else                 $write("%c", c);
            end
            $write("\n");
        end
    endtask

    // ---------------- send one line and check it ----------------
    task send_line;
        input [31:0]  t;
        input [2:0]   tl;
        input [1:0]   nf;
        input integer a, b, c;
        integer j, ok;
        begin
            // expected bytes
            exp_len = 0;
            for (j = 0; j < tl; j = j + 1)
                push(t >> (8 * (3 - j)));
            if (nf > 0) begin push(","); push_num(a); end
            if (nf > 1) begin push(","); push_num(b); end
            if (nf > 2) begin push(","); push_num(c); end
            push(8'h0D);
            push(8'h0A);

            got_len  = 0;
            done_cnt = 0;

            @(negedge clk);
            tag = t; tag_len = tl; nfields = nf; f0 = a; f1 = b; f2 = c;
            start = 1'b1;
            @(negedge clk);
            start = 1'b0;
            // scramble the inputs, then try to start again while busy
            tag = 32'h21212121; tag_len = 3'd4; nfields = 2'd3;
            f0 = $random(seed); f1 = $random(seed); f2 = $random(seed);
            @(negedge clk);
            if (busy !== 1'b1) begin
                $display("ERROR: line %0d: not busy 2 cycles after start", lines + 1);
                errors = errors + 1;
            end
            start = 1'b1;
            @(negedge clk);
            start = 1'b0;

            wait (done_cnt > 0);
            repeat (3) @(negedge clk);

            ok = (got_len == exp_len);
            for (j = 0; j < exp_len && j < got_len && j < 64; j = j + 1)
                if (got_b[j] !== exp_b[j]) ok = 0;
            if (!ok) begin
                $display("ERROR: line %0d mismatch", lines + 1);
                $write("  expected: "); show(0);
                $write("  got:      "); show(1);
                errors = errors + 1;
            end
            if (busy !== 1'b0 || done_cnt != 1) begin
                $display("ERROR: line %0d: busy = %b, done pulsed %0d times", lines + 1, busy, done_cnt);
                errors = errors + 1;
            end
            lines = lines + 1;
        end
    endtask

    // ---------------- stimulus ----------------
    integer d, lim, nf_r, tl_r;
    reg [31:0] t_r;

    initial begin
        repeat (4) @(posedge clk);
        @(negedge clk) rst = 1'b0;

        // the project's record types
        send_line({"IV", 16'h0},  3'd2, 2'd3, 0,     0,      1);
        send_line({"IV", 16'h0},  3'd2, 2'd3, 2833,  33318,  0);
        send_line({"FIT", 8'h0},   3'd3, 2'd2, 2079,  111550, 0);
        send_line("BODE",    3'd4, 2'd3, 10,    613,    -547);
        send_line("BODE",    3'd4, 2'd3, 19953, 2324,   999);
        send_line("BODE",    3'd4, 2'd3, 1000,  13382,  -1800);
        send_line("DONE",    3'd4, 2'd0, 0,     0,      0);
        send_line({"ADC", 8'h0},   3'd3, 2'd2, 2,     1650,   0);

        // edge values
        send_line({"X", 24'h0}, 3'd1, 2'd3, 8388607, -8388608, -1);
        send_line({"X", 24'h0}, 3'd1, 2'd3, 9,       10,       99);
        send_line({"X", 24'h0}, 3'd1, 2'd3, 100,     999,      1000);
        send_line({"X", 24'h0}, 3'd1, 2'd3, -9,      -10,      -100000);
        send_line({"AB", 16'h0},  3'd2, 2'd1, 1,       0,        0);
        send_line({"AB", 16'h0},  3'd2, 2'd1, -1,      0,        0);
        send_line({"AB", 16'h0},  3'd2, 2'd1, 0,       0,        0);

        // random lines; second half with long receiver stalls
        for (r = 0; r < N_RAND; r = r + 1) begin
            if (r == N_RAND / 2) long_stalls = 1'b1;
            tl_r = 1 + (($random(seed) & 32'h7fffffff) % 4);
            nf_r = ($random(seed) & 32'h7fffffff) % 4;
            t_r  = { 8'h41 + (($random(seed) & 32'h7fffffff) % 26),
                     8'h41 + (($random(seed) & 32'h7fffffff) % 26),
                     8'h41 + (($random(seed) & 32'h7fffffff) % 26),
                     8'h41 + (($random(seed) & 32'h7fffffff) % 26) };
            d    = 1 + (($random(seed) & 32'h7fffffff) % 6);       // 1-6 digits
            lim  = (d == 1) ? 10 : (d == 2) ? 100 : (d == 3) ? 1000 :
                   (d == 4) ? 10000 : (d == 5) ? 100000 : 1000000;
            send_line(t_r, tl_r[2:0], nf_r[1:0],
                      $random(seed) % lim, $random(seed) % lim, $random(seed) % lim);
        end

        if (errors == 0)
            $display("PASS: %0d lines match the reference, handshake rules held", lines);
        else
            $display("FAIL: %0d error(s) in %0d lines", errors, lines);
        $finish;
    end

    // ---------------- watchdog ----------------
    initial begin
        #(50_000_000);   // 50 ms; the test needs a few ms
        $display("FAIL: timeout at line %0d", lines + 1);
        $finish;
    end

endmodule
