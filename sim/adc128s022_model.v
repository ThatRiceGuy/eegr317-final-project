// ============================================================================
// adc128s022_model.v - behavioral model of the ADC128S022 serial interface
// Simulation only. Written from the ADC128S022 datasheet (TI SNAS334F):
//
//   Frame      CS falling starts a frame, CS rising ends it. A frame must hold
//              a multiple of 16 SCLK rising edges (this model supports one
//              conversion per frame, so exactly 16).
//   DIN        Read on SCLK rising edges 1..8: x, x, ADD2, ADD1, ADD0, x, x, x.
//              The address selects the channel for the NEXT conversion.
//              Power-up default is IN0.
//   Sampling   Tracks for the first 3 SCLK cycles, holds at the 4th falling edge.
//   DOUT       High-Z while CS is high; enabled within tEN = 30 ns of CS falling.
//              Changes on SCLK falling edges, valid within tDACC = 27 ns:
//              falling edges 1-4 give 0, falling edges 5-16 give D11..D0.
//   Limits     fSCLK 0.8-3.2 MHz, SCLK high and low >= 40% of the period,
//              tCSS, tCSH, tDS, tDH >= 10 ns.
//
// Instead of a real analog input, each conversion returns a code that tells
// you exactly which conversion it was:  code = {channel, conversion# mod 512}.
// So a result tagged with the wrong channel, or taken from the wrong frame,
// can't match by accident. The testbench reads conv_ch and conv_code.
//
// Every timing violation prints "ADC MODEL ERROR" and increments `errors`.
// ============================================================================
`timescale 1ns/1ps
module adc128s022_model (
    input  wire cs_n,
    input  wire sclk,
    input  wire din,
    output wire dout
);

    localparam real T_CSS      = 10.0;    // CS falling to first SCLK rising
    localparam real T_CSH      = 10.0;    // last SCLK rising to CS rising
    localparam real T_DS       = 10.0;    // DIN setup before SCLK rising
    localparam real T_DH       = 10.0;    // DIN hold after SCLK rising
    localparam real T_EN       = 30.0;    // CS falling to DOUT enabled
    localparam real T_DACC     = 27.0;    // SCLK falling to DOUT valid
    localparam real T_SCLK_MIN = 312.5;   // 3.2 MHz
    localparam real T_SCLK_MAX = 1250.0;  // 0.8 MHz

    // ---------------- state visible to the testbench ----------------
    reg  [2:0]  addr_reg  = 3'd0;     // channel for the next conversion
    reg  [2:0]  conv_ch   = 3'd0;     // channel of the latest conversion
    reg  [11:0] conv_code = 12'd0;    // its result
    integer     rise_cnt  = 0;        // SCLK rising edges in this frame
    integer     fall_cnt  = 0;        // SCLK falling edges in this frame
    integer     nconv     = 0;        // conversions so far
    integer     frames    = 0;        // completed frames
    integer     errors    = 0;
    real        min_period = 1.0e9;   // SCLK period range seen
    real        max_period = 0.0;

    // Optional "analog" mode for system tests: when use_fixed = 1, channel c
    // returns fixed_code[c], plus 1 on every other conversion (a little
    // noise, so averaging is exercised). Set both from the testbench.
    reg         use_fixed = 1'b0;
    reg  [11:0] fixed_code [0:7];

    // ---------------- internal ----------------
    reg         in_frame = 1'b0;
    reg  [7:0]  din_sr   = 8'd0;
    reg         dout_r   = 1'b0;
    real        t_cs_fall = 0.0, t_last_rise = 0.0, t_last_fall = 0.0, t_din = 0.0;
    real        period, high_t, low_t;

    assign dout = cs_n ? 1'bz : dout_r;

    // ---------------- frame start ----------------
    always @(negedge cs_n) begin
        in_frame  = 1'b1;
        t_cs_fall = $realtime;
        rise_cnt  = 0;
        fall_cnt  = 0;
        dout_r   <= #(T_EN) 1'b0;
    end

    // ---------------- SCLK rising: read DIN ----------------
    always @(posedge sclk) begin
        if (in_frame && cs_n === 1'b0) begin
            rise_cnt = rise_cnt + 1;
            if (rise_cnt == 1) begin
                if ($realtime - t_cs_fall < T_CSS) begin
                    $display("ADC MODEL ERROR @%0t: tCSS %0.1f ns < %0.1f ns",
                             $realtime, $realtime - t_cs_fall, T_CSS);
                    errors = errors + 1;
                end
            end else begin
                period = $realtime - t_last_rise;
                low_t  = $realtime - t_last_fall;
                if (period < min_period) min_period = period;
                if (period > max_period) max_period = period;
                if (period < T_SCLK_MIN || period > T_SCLK_MAX) begin
                    $display("ADC MODEL ERROR @%0t: SCLK period %0.1f ns outside %0.1f-%0.1f ns",
                             $realtime, period, T_SCLK_MIN, T_SCLK_MAX);
                    errors = errors + 1;
                end
                if (low_t < 0.4 * period) begin
                    $display("ADC MODEL ERROR @%0t: SCLK low time %0.1f ns < 40%% of %0.1f ns",
                             $realtime, low_t, period);
                    errors = errors + 1;
                end
            end
            if ($realtime - t_din < T_DS) begin
                $display("ADC MODEL ERROR @%0t: DIN setup %0.1f ns < %0.1f ns",
                         $realtime, $realtime - t_din, T_DS);
                errors = errors + 1;
            end
            if (rise_cnt <= 8)
                din_sr = {din_sr[6:0], din};
            t_last_rise = $realtime;
        end
    end

    // ---------------- DIN hold check ----------------
    always @(din) begin
        if (in_frame && rise_cnt > 0 && $realtime - t_last_rise < T_DH) begin
            $display("ADC MODEL ERROR @%0t: DIN hold %0.1f ns < %0.1f ns",
                     $realtime, $realtime - t_last_rise, T_DH);
            errors = errors + 1;
        end
        t_din = $realtime;
    end

    // ---------------- SCLK falling: sample, shift out DOUT ----------------
    always @(negedge sclk) begin
        if (in_frame && cs_n === 1'b0) begin
            fall_cnt = fall_cnt + 1;
            if (fall_cnt > 1) begin
                period = $realtime - t_last_fall;
                high_t = $realtime - t_last_rise;
                if (high_t < 0.4 * period) begin
                    $display("ADC MODEL ERROR @%0t: SCLK high time %0.1f ns < 40%% of %0.1f ns",
                             $realtime, high_t, period);
                    errors = errors + 1;
                end
            end
            if (fall_cnt == 4) begin
                // hold: this is the sampling instant
                conv_ch   = addr_reg;
                conv_code = use_fixed ? fixed_code[addr_reg] + {11'd0, nconv[0]}
                                      : {addr_reg, nconv[8:0]};
                nconv     = nconv + 1;
            end
            if (fall_cnt > 16) begin
                $display("ADC MODEL ERROR @%0t: more than 16 SCLK cycles in one frame (not modeled)",
                         $realtime);
                errors = errors + 1;
            end else begin
                dout_r <= #(T_DACC) (fall_cnt <= 4) ? 1'b0 : conv_code[16 - fall_cnt];
            end
            t_last_fall = $realtime;
        end
    end

    // ---------------- frame end ----------------
    always @(posedge cs_n) begin
        if (in_frame) begin
            in_frame = 1'b0;
            frames   = frames + 1;
            if (rise_cnt != 16) begin
                $display("ADC MODEL ERROR @%0t: frame had %0d SCLK rising edges, expected 16",
                         $realtime, rise_cnt);
                errors = errors + 1;
            end else begin
                addr_reg = din_sr[5:3];   // ADD2:ADD0 -> next conversion
            end
            if ($realtime - t_last_rise < T_CSH) begin
                $display("ADC MODEL ERROR @%0t: tCSH %0.1f ns < %0.1f ns",
                         $realtime, $realtime - t_last_rise, T_CSH);
                errors = errors + 1;
            end
        end
    end

endmodule
