`timescale 1ns/1ps
// ============================================================================
// tb_sig_gen.v - self-checking testbench for sine_rom + dds + dsm_dac
//
//   1. ROM: every entry equals round(32767*sin(2*pi*(i+0.5)/4096)) within 1 LSB
//   2. DDS: cycles between wraps = 2^32/ftw (floor or ceil) at 1 kHz
//   3. DAC at 1 kHz and 20 kHz: DFT of the 1-bit stream over whole DDS cycles
//        fundamental amplitude = 0.5*amp/32768 within 0.3 %
//        fundamental phase     = 0 deg within 0.2 deg (latency compensated)
//        harmonics 2..5        below -60 dBc (1 kHz) / -50 dBc (20 kHz)
//        mean (DC)             = 0.5 within 0.001
//   Run: vsim -do run_tb_sig_gen.do   (from sim/)
// ============================================================================
module tb_sig_gen;
    localparam real PI  = 3.14159265358979323846;
    localparam      LAT = 4;                    // phase -> dac_out latency, clocks
    localparam [14:0] AMP = 15'd19661;

    reg clk = 1'b0;
    always #10 clk = ~clk;                      // 50 MHz

    reg         rst = 1'b1, clr = 1'b0;
    reg  [31:0] ftw = 32'd85899;
    wire [31:0] phase;
    wire        wrap, dac_out;
    wire signed [15:0] ref_q;

    sig_gen #(.ROM_FILE("../rtl/sine_rom.hex")) dut (
        .clk(clk), .rst(rst), .clr(clr), .ftw(ftw), .amp(AMP),
        .phase(phase), .wrap(wrap), .dac_out(dac_out),
        .ref_addr(12'd0), .ref_q(ref_q)
    );

    integer errors = 0;

    // phase delayed by LAT clocks, to line up with dac_out
    reg [31:0] ph_d [0:LAT-1];
    integer j;
    always @(posedge clk) begin
        ph_d[0] <= phase;
        for (j = 1; j < LAT; j = j + 1) ph_d[j] <= ph_d[j-1];
    end

    // ---------------- 1. ROM contents ----------------
    task check_rom;
        integer i, worst, d;
        reg signed [15:0] got;
        real ideal;
        begin
            worst = 0;
            for (i = 0; i < 4096; i = i + 1) begin
                got   = dut.u_rom.rom[i];
                ideal = 32767.0 * $sin(2.0 * PI * (i + 0.5) / 4096.0);
                d     = got - $rtoi(ideal + ((ideal >= 0.0) ? 0.5 : -0.5));
                if (d < 0) d = -d;
                if (d > worst) worst = d;
            end
            if (worst > 1) begin
                errors = errors + 1;
                $display("FAIL rom: worst error %0d LSB", worst);
            end else
                $display("ok   rom: 4096 entries, worst error %0d LSB", worst);
        end
    endtask

    // ---------------- 2. DDS period ----------------
    task check_period;
        integer n, lo, hi;
        begin
            lo = (64'd1 << 32) / ftw;
            hi = lo + 1;
            @(posedge clk); while (!wrap) @(posedge clk);
            n = 0;
            @(posedge clk); n = 1;
            while (!wrap) begin @(posedge clk); n = n + 1; end
            if (n < lo || n > hi) begin
                errors = errors + 1;
                $display("FAIL dds: %0d clocks per cycle, expected %0d..%0d", n, lo, hi);
            end else
                $display("ok   dds: ftw %0d -> %0d clocks per cycle (expected %0d..%0d)", ftw, n, lo, hi);
        end
    endtask

    // ---------------- 3. DAC spectrum ----------------
    task check_dac;
        input [31:0] f_ftw;
        input integer ncyc;
        input real    hlim_db;
        real re [1:5];
        real im [1:5];
        real th, a1, ph1, ak, db, dc, expect, n;
        integer k, cyc, worst_k;
        real worst_db;
        begin
            ftw = f_ftw;
            clr = 1'b1; @(posedge clk); clr = 1'b0;
            // let the accumulator and pipeline settle for two cycles
            cyc = 0;
            while (cyc < 2) begin @(posedge clk); if (wrap) cyc = cyc + 1; end
            for (k = 1; k <= 5; k = k + 1) begin re[k] = 0.0; im[k] = 0.0; end
            dc = 0.0; n = 0.0; cyc = 0;
            while (cyc < ncyc) begin
                @(posedge clk);
                if (wrap) cyc = cyc + 1;
                th = 2.0 * PI * $itor(ph_d[LAT-1]) / 4294967296.0;
                for (k = 1; k <= 5; k = k + 1) begin
                    re[k] = re[k] + dac_out * $cos(k * th);
                    im[k] = im[k] + dac_out * $sin(k * th);
                end
                dc = dc + dac_out;
                n  = n + 1.0;
            end
            expect = 0.5 * AMP / 32768.0;
            a1  = 2.0 / n * $sqrt(re[1]*re[1] + im[1]*im[1]);
            ph1 = $atan2(-re[1], im[1]) * 180.0 / PI;   // 0 deg for a pure sin(th)
            dc  = dc / n;
            worst_db = -200.0; worst_k = 0;
            for (k = 2; k <= 5; k = k + 1) begin
                ak = 2.0 / n * $sqrt(re[k]*re[k] + im[k]*im[k]);
                db = 20.0 * $log10(ak / a1 + 1e-12);
                if (db > worst_db) begin worst_db = db; worst_k = k; end
            end
            $display("     dac ftw %0d: %0.0f samples, A1 %0.5f (expect %0.5f), phase %0.3f deg, DC %0.5f, worst harmonic H%0d %0.1f dBc",
                     f_ftw, n, a1, expect, ph1, dc, worst_k, worst_db);
            if ((a1 - expect) / expect > 0.003 || (expect - a1) / expect > 0.003) begin
                errors = errors + 1; $display("FAIL dac amplitude");
            end
            if (ph1 > 0.2 || ph1 < -0.2) begin errors = errors + 1; $display("FAIL dac phase"); end
            if (dc > 0.501 || dc < 0.499) begin errors = errors + 1; $display("FAIL dac DC"); end
            if (worst_db > hlim_db) begin errors = errors + 1; $display("FAIL dac harmonics"); end
        end
    endtask

    initial begin
        repeat (5) @(posedge clk);
        rst = 1'b0;
        check_rom;
        check_period;
        check_dac(32'd85899,   2, -60.0);   // 1 kHz, 100 k samples
        check_dac(32'd1717987, 4, -50.0);   // 20 kHz, 10 k samples
        if (errors == 0) $display("PASS tb_sig_gen");
        else             $display("FAIL tb_sig_gen: %0d error(s)", errors);
        $finish;
    end
endmodule
