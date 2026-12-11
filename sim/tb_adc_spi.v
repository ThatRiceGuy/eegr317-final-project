// ============================================================================
// tb_adc_spi.v - self-checking testbench: adc_spi.v against adc128s022_model.v
//
// Checks:
//   1. No datasheet timing violation reported by the ADC model
//      (tCSS, tCSH, tDS, tDH, SCLK 0.8-3.2 MHz, 40% high/low time,
//      16 rising edges per frame).
//   2. Every result equals the code the ADC actually converted, and its
//      data_ch tag is the channel the ADC actually converted
//      (catches the "result belongs to the previous frame's address" bug).
//   3. Channels come out in order: 0, 1, ..., last_ch, 0, ... starting at 0
//      in every run. Tested with last_ch = 2 (Phase 1) and 1 (Phase 2).
//   4. sample_stb fires exactly at the 4th SCLK falling edge (the hold
//      instant) and sample_ch names the channel being sampled.
//   5. SCLK period is exactly 320 ns (3.125 MHz) and frames start every
//      5440 ns while running.
//   6. Exactly one frame per run is discarded:
//      frames = results + runs.
//   7. With en low, CS stays high and no frames run.
//
// Run from the sim folder in Questa:  vsim -c -do run_tb_adc_spi.do
// ============================================================================
`timescale 1ns/1ps
module tb_adc_spi;

    localparam integer N_RUN1     = 30;        // results in run 1
    localparam integer N_RUN2     = 30;        // results in run 2
    localparam real    T_SCLK     = 320.0;     // expected SCLK period, ns
    localparam real    T_FRAME    = 5440.0;    // expected frame period, ns

    reg        clk = 1'b0;
    reg        rst = 1'b1;
    reg        en  = 1'b0;
    reg  [2:0] last_ch = 3'd2;

    wire        cs_n, sclk, din, dout;
    wire [11:0] data;
    wire [2:0]  data_ch, sample_ch;
    wire        data_valid, sample_stb;

    always #10 clk = ~clk;   // 50 MHz

    adc_spi #(.HALF_SCLK(8)) dut (
        .clk(clk), .rst(rst), .en(en), .last_ch(last_ch), .order021(1'b0),
        .adc_cs_n(cs_n), .adc_sclk(sclk), .adc_din(din), .adc_dout(dout),
        .data(data), .data_ch(data_ch), .data_valid(data_valid),
        .sample_stb(sample_stb), .sample_ch(sample_ch)
    );

    adc128s022_model adc (.cs_n(cs_n), .sclk(sclk), .din(din), .dout(dout));

    integer errors      = 0;
    integer results     = 0;   // all valid results
    integer run_results = 0;   // results in the current run
    integer runs        = 0;   // times en went high from idle
    integer prev_ch     = 0;
    integer expect_ch;
    integer k;
    real    t_prev_cs   = -1.0e9;

    // ---------------- checks on every clock ----------------
    always @(posedge clk) begin
        #1;
        if (data_valid) begin
            results     = results + 1;
            // 2: value and tag match what the ADC converted
            if (data !== adc.conv_code || data_ch !== adc.conv_ch) begin
                $display("ERROR: result %0d: got ch%0d 0x%03h, ADC converted ch%0d 0x%03h",
                         results, data_ch, data, adc.conv_ch, adc.conv_code);
                errors = errors + 1;
            end
            // 3: channel order
            expect_ch = (run_results == 0) ? 0
                      : ((prev_ch >= last_ch) ? 0 : prev_ch + 1);
            if (data_ch !== expect_ch) begin
                $display("ERROR: result %0d: channel %0d, expected %0d (last_ch = %0d)",
                         results, data_ch, expect_ch, last_ch);
                errors = errors + 1;
            end
            prev_ch     = data_ch;
            run_results = run_results + 1;
        end
        // 4: sampling strobe lines up with the ADC's hold edge
        if (sample_stb) begin
            if (adc.fall_cnt != 4 || sclk !== 1'b0) begin
                $display("ERROR: sample_stb at SCLK falling edge %0d, expected 4", adc.fall_cnt);
                errors = errors + 1;
            end
            if (sample_ch !== adc.conv_ch) begin
                $display("ERROR: sample_ch = %0d but the ADC is sampling ch%0d",
                         sample_ch, adc.conv_ch);
                errors = errors + 1;
            end
        end
    end

    // 5: frame rate while running
    always @(negedge cs_n) begin
        if ($realtime - t_prev_cs < 2.0 * T_FRAME && $realtime - t_prev_cs != T_FRAME) begin
            $display("ERROR: frames %0.1f ns apart, expected %0.1f ns",
                     $realtime - t_prev_cs, T_FRAME);
            errors = errors + 1;
        end
        t_prev_cs = $realtime;
    end

    // ---------------- stimulus ----------------
    initial begin
        repeat (4) @(posedge clk);
        @(negedge clk) rst = 1'b0;

        // 7: idle with en low
        repeat (500) @(posedge clk);
        if (cs_n !== 1'b1 || adc.frames != 0) begin
            $display("ERROR: activity on the ADC bus while en is low");
            errors = errors + 1;
        end

        // run 1: three channels, as in Phase 1 (VG, VS, VD)
        last_ch     = 3'd2;
        run_results = 0;
        runs        = runs + 1;
        @(negedge clk) en = 1'b1;
        wait (results == N_RUN1);
        @(negedge clk) en = 1'b0;
        wait (dut.busy == 1'b0);      // the frame in progress finishes first

        // 7: stays idle
        for (k = 0; k < 1000; k = k + 1) begin
            @(posedge clk);
            if (cs_n !== 1'b1) begin
                $display("ERROR: CS went low while en is low");
                errors = errors + 1;
                k = 1000;
            end
        end

        // run 2: two channels, as in Phase 2 (reference, amplifier output)
        last_ch     = 3'd1;
        run_results = 0;
        runs        = runs + 1;
        @(negedge clk) en = 1'b1;
        wait (results >= N_RUN1 + N_RUN2);
        @(negedge clk) en = 1'b0;
        wait (dut.busy == 1'b0);
        repeat (10) @(posedge clk);

        // 1, 5, 6: totals
        if (adc.errors != 0) begin
            $display("ERROR: the ADC model reported %0d timing violation(s)", adc.errors);
            errors = errors + 1;
        end
        if (adc.min_period != T_SCLK || adc.max_period != T_SCLK) begin
            $display("ERROR: SCLK period ranged %0.1f-%0.1f ns, expected %0.1f ns",
                     adc.min_period, adc.max_period, T_SCLK);
            errors = errors + 1;
        end
        if (adc.frames != results + runs) begin
            $display("ERROR: %0d frames, %0d results, %0d runs: expected one discarded frame per run",
                     adc.frames, results, runs);
            errors = errors + 1;
        end

        if (errors == 0)
            $display("PASS: %0d results in %0d frames, channels and codes all match, SCLK %0.0f ns",
                     results, adc.frames, T_SCLK);
        else
            $display("FAIL: %0d error(s)", errors);
        $finish;
    end

    // ---------------- watchdog ----------------
    initial begin
        #(2_000_000);   // 2 ms; the test needs about 0.4 ms
        $display("FAIL: timeout after %0d results", results);
        $finish;
    end

endmodule
