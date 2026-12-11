`timescale 1ns/1ps
// ============================================================================
// tb_bode_core.v - DFT + CORDIC fed synthetic sampled sines (Checkpoint 3 item 2)
//
// Reads bode_vectors.txt (written by bode_ref.py). Each line is one case:
//   ftw A0 A1 phi0_mdeg phi1_mdeg D0 D1 exp_gain_x1000 exp_phase_x10
// An ADC model replays adc_spi's timing (one frame per 272 clocks, channels
// 0,1,0,1..., hold instant then the result 208 clocks later) and returns
//   ch = round(2048 + D + A sin(th + phi) + dither),  dither uniform +-0.5 LSB
// where th is the real DDS phase at the hold instant. The real sig_gen
// (DDS + sine ROM) supplies the phase and the DFT's sin/cos.
// Pass: gain within 0.3 % + 2 counts and phase within 0.2 deg of the exact
// answer, for every case. bode_ref.py prints the bit-accurate model's result
// for the same cases (noise-free) for comparison.
// Run from sim/:  vsim -c -do run_tb_bode_core.do
// ============================================================================
module tb_bode_core;
    localparam real PI   = 3.14159265358979323846;

    reg clk = 1'b0;
    always #10 clk = ~clk;

    reg rst = 1'b1;

    // ---------------- generator (phase + ROM) ----------------
    reg  [31:0] ftw = 32'd85899;
    reg         clr = 1'b0;
    wire [31:0] phase;
    wire        wrap;
    wire [11:0] ref_addr;
    wire signed [15:0] ref_q;

    sig_gen #(.ROM_FILE("../rtl/sine_rom.hex")) u_gen (
        .clk(clk), .rst(rst), .clr(clr), .ftw(ftw), .amp(15'd19661),
        .phase(phase), .wrap(wrap), .dac_out(),
        .ref_addr(ref_addr), .ref_q(ref_q)
    );

    // ---------------- ADC model ----------------
    real    a0, a1, p0, p1, d0, d1;
    integer frame_t = 0;
    reg     cur_ch  = 1'b0;
    reg     sample_stb = 1'b0, data_valid = 1'b0;
    reg [2:0]  sample_ch = 3'd0, data_ch = 3'd0;
    reg [11:0] data = 12'd0, held = 12'd0;
    integer seed = 317;

    function [11:0] adc_code;
        input real a, phi, d;
        input [31:0] ph;
        real v;
        integer k;
        begin
            v = 2048.0 + d + a * $sin(2.0 * PI * $itor(ph) / 4294967296.0 + phi)
                + ($random(seed) % 1000) / 2000.0;                 // +-0.5 LSB dither
            k = $rtoi(v + 0.5);
            if (v + 0.5 < 0.0) k = 0;
            if (k < 0)    k = 0;
            if (k > 4095) k = 4095;
            adc_code = k;
        end
    endfunction

    always @(posedge clk) begin
        sample_stb <= 1'b0;
        data_valid <= 1'b0;
        if (rst) begin
            frame_t <= 0; cur_ch <= 1'b0;
        end else begin
            frame_t <= (frame_t == 271) ? 0 : frame_t + 1;
            if (frame_t == 56) begin                     // hold instant
                sample_stb <= 1'b1;
                sample_ch  <= {2'b00, cur_ch};
                held       <= cur_ch ? adc_code(a1, p1, d1, phase)
                                     : adc_code(a0, p0, d0, phase);
            end
            if (frame_t == 264) begin                    // result
                data_valid <= 1'b1;
                data       <= held;
                data_ch    <= {2'b00, cur_ch};
                cur_ch     <= ~cur_ch;
            end
        end
    end

    // ---------------- DUT ----------------
    reg         m_start = 1'b0, c_start = 1'b0;
    wire signed [47:0] s0, c0, s1, c1;
    wire [15:0] n0, n1;
    wire        m_done, c_done;
    wire signed [23:0] gain_x1000, phase_x10;

    dft_meas #(.AW(48)) u_dft (
        .clk(clk), .rst(rst), .start(m_start), .nmin(16'd4096),
        .phase(phase), .wrap(wrap),
        .sample_stb(sample_stb), .sample_ch(sample_ch),
        .data_valid(data_valid), .data(data), .data_ch(data_ch),
        .ref_addr(ref_addr), .ref_q(ref_q),
        .s0(s0), .c0(c0), .s1(s1), .c1(c1), .n0(n0), .n1(n1),
        .done(m_done), .busy()
    );

    bode_calc #(.AW(48), .KATT(101000)) u_calc (
        .clk(clk), .rst(rst), .start(c_start),
        .s0(s0), .c0(c0), .s1(s1), .c1(c1),
        .gain_x1000(gain_x1000), .phase_x10(phase_x10),
        .done(c_done), .busy()
    );

    // ---------------- test sequence ----------------
    integer fd, r, ncase, errors;
    integer v_ftw, v_a0, v_a1, v_p0, v_p1, v_d0, v_d1, v_g, v_p;
    integer dg, dp, gtol;

    initial begin
        errors = 0; ncase = 0;
        fd = $fopen("bode_vectors.txt", "r");
        if (fd == 0) begin $display("FAIL: cannot open bode_vectors.txt (run bode_ref.py)"); $finish; end
        repeat (10) @(posedge clk);
        rst = 1'b0;
        while (!$feof(fd)) begin
            r = $fscanf(fd, "%d %d %d %d %d %d %d %d %d\n",
                        v_ftw, v_a0, v_a1, v_p0, v_p1, v_d0, v_d1, v_g, v_p);
            if (r == 9) begin
                ncase = ncase + 1;
                a0 = v_a0; a1 = v_a1; d0 = v_d0; d1 = v_d1;
                p0 = v_p0 / 1000.0 * PI / 180.0;
                p1 = v_p1 / 1000.0 * PI / 180.0;
                ftw <= v_ftw;
                @(posedge clk); m_start <= 1'b1; @(posedge clk); m_start <= 1'b0;
                @(posedge clk); while (!m_done) @(posedge clk);
                @(posedge clk); c_start <= 1'b1; @(posedge clk); c_start <= 1'b0;
                @(posedge clk); while (!c_done) @(posedge clk);
                @(posedge clk);

                dg = gain_x1000 - v_g; if (dg < 0) dg = -dg;
                gtol = v_g * 3 / 1000 + 2;
                dp = phase_x10 - v_p;                          // compare modulo 360 deg
                while (dp >  1800) dp = dp - 3600;
                while (dp < -1800) dp = dp + 3600;
                if (dp < 0) dp = -dp;
                $display("case %0d ftw %0d: n0 %0d n1 %0d | gain %0d (exp %0d) | phase %0d (exp %0d) %s",
                         ncase, v_ftw, n0, n1, gain_x1000, v_g, phase_x10, v_p,
                         (dg <= gtol && dp <= 2) ? "ok" : "FAIL");
                if (dg > gtol || dp > 2) errors = errors + 1;
            end
        end
        $fclose(fd);
        if (ncase == 0) errors = errors + 1;
        if (errors == 0) $display("PASS tb_bode_core: %0d cases", ncase);
        else             $display("FAIL tb_bode_core: %0d of %0d cases", errors, ncase);
        $finish;
    end
endmodule
