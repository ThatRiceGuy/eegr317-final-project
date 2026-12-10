// ============================================================================
// tb_sqrt_div.v - self-checking testbench for isqrt.v and udiv.v
//
// isqrt: r must satisfy r^2 <= x < (r+1)^2 (the definition of floor(sqrt)),
//        checked on edge values (0, 1, 2, 3, 4, squares and squares - 1,
//        2^32 - 1) and 3000 random inputs, including the fit's range
//        (ID_uA << 16 for ID up to 30 mA).
// udiv:  q*den <= num < (q+1)*den, on edge values and 3000 random pairs.
//
// Run from the sim folder:  vsim -c -do run_tb_sqrt_div.do
// ============================================================================
`timescale 1ns/1ps
module tb_sqrt_div;

    reg clk = 1'b0, rst = 1'b1;
    always #10 clk = ~clk;

    // ---------------- isqrt ----------------
    reg         sq_start = 1'b0;
    reg  [31:0] sq_x = 0;
    wire [15:0] sq_r;
    wire        sq_done;
    isqrt #(.W(32)) u_sq (.clk(clk), .rst(rst), .start(sq_start), .x(sq_x),
                          .r(sq_r), .done(sq_done), .busy());

    // ---------------- udiv ----------------
    reg         dv_start = 1'b0;
    reg  [59:0] dv_num = 0;
    reg  [39:0] dv_den = 1;
    wire [59:0] dv_q;
    wire        dv_done;
    udiv #(.WN(60), .WD(40)) u_dv (.clk(clk), .rst(rst), .start(dv_start),
                                   .num(dv_num), .den(dv_den), .q(dv_q),
                                   .done(dv_done), .busy());

    integer errors = 0, nsq = 0, ndv = 0, k, seed = 317;
    reg [63:0] r64, r1, lo, hi;
    reg [99:0] p, p1;

    task check_sqrt;
        input [31:0] x;
        begin
            @(negedge clk); sq_x = x; sq_start = 1'b1;
            @(negedge clk); sq_start = 1'b0;
            @(posedge sq_done); @(negedge clk);
            r64 = sq_r;
            r1  = r64 + 1;
            if (!(r64 * r64 <= x && x < r1 * r1)) begin
                $display("ERROR isqrt(%0d) = %0d", x, sq_r); errors = errors + 1;
            end
            nsq = nsq + 1;
        end
    endtask

    task check_div;
        input [59:0] n;
        input [39:0] d;
        begin
            @(negedge clk); dv_num = n; dv_den = d; dv_start = 1'b1;
            @(negedge clk); dv_start = 1'b0;
            @(posedge dv_done); @(negedge clk);
            p  = dv_q * d;
            p1 = (dv_q + 1) * d;
            if (!(p <= n && n < p1)) begin
                $display("ERROR udiv(%0d / %0d) = %0d", n, d, dv_q); errors = errors + 1;
            end
            ndv = ndv + 1;
        end
    endtask

    initial begin
        repeat (3) @(posedge clk);
        @(negedge clk) rst = 1'b0;

        // isqrt edges
        check_sqrt(0); check_sqrt(1); check_sqrt(2); check_sqrt(3); check_sqrt(4);
        check_sqrt(15); check_sqrt(16); check_sqrt(17);
        check_sqrt(32'hFFFF_FFFF); check_sqrt(32'hFFFE_0001); check_sqrt(32'hFFFE_0000);
        check_sqrt(500 << 16); check_sqrt(30000 << 16);
        for (k = 1; k < 200; k = k + 1) begin
            check_sqrt(k * k * 331); check_sqrt(k * k * 331 - 1);
        end
        // isqrt random: full range, then the fit's range
        for (k = 0; k < 1500; k = k + 1) check_sqrt($random(seed));
        for (k = 0; k < 1500; k = k + 1) check_sqrt((($random(seed) & 32'h7FFF) % 30001) << 16);

        // udiv edges
        check_div(0, 1); check_div(1, 1); check_div(60'h7FF_FFFF_FFFF_FFFF, 1);
        check_div(60'hFFF_FFFF_FFFF_FFFF, 40'hFF_FFFF_FFFF);
        check_div(12345, 12346); check_div(12346, 12345);
        // udiv random, sizes like the fit's two divisions
        for (k = 0; k < 1500; k = k + 1) begin
            lo = {$random(seed), $random(seed)};
            hi = {$random(seed), $random(seed)};
            check_div(lo[58:0], (hi[37:0] == 0) ? 40'd1 : hi[37:0]);
        end
        for (k = 0; k < 1500; k = k + 1) begin
            lo = {$random(seed), $random(seed)};
            hi = {$random(seed)};
            check_div(lo[42:0], (hi[29:0] == 0) ? 40'd1 : hi[29:0]);
        end

        if (errors == 0)
            $display("PASS: isqrt %0d cases, udiv %0d cases, all exact", nsq, ndv);
        else
            $display("FAIL: %0d error(s)", errors);
        $finish;
    end

endmodule
