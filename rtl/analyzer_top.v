// ============================================================================
// analyzer_top.v - full design: MOSFET curve tracer + Bode analyzer (DE0-Nano)
//
//   KEY[0]  press: curve trace -> IV lines, FIT, DONE         (Phase 1)
//   KEY[1]  press: Bode sweep 10 Hz .. 19.95 kHz -> BODE lines, DONE
//   SW[0]   up/on: repeat the 1 kHz Bode point every 0.5 s (sign-off mode)
//   LED[0] heartbeat  LED[1] curve trace  LED[2] ADC running
//   LED[3] Bode busy  LED[4] 1 kHz repeat mode
//   The design resets at power-up / programming only.
//
// Pins (JP1):  pin 2 UART_TXD   pin 4 GATE_PWM   pin 6 SIG_DAC
// ADC:  curve trace  IN0 = VG, IN1 = VS, IN2 = VD divider
//       Bode         IN0 = DAC node (attenuator input), IN1 = amplifier
//                    output after the R_B1/R_B2 level shift, IN2 = any steady
//                    DC node (keep the fixture's VD divider connected; never
//                    leave IN2 floating). Order IN0, IN2, IN1: 61.3 kS/s per channel.
//
// Measured values go in the parameters below. KATT = 1000*(R_A1+R_A2)/R_A2
// converts channel 0 (attenuator input) to v_sig for the gain.
// ============================================================================
module analyzer_top #(
    // ---- curve-trace fixture (measured) ----
    parameter integer VREF_MV     = 3290,
    parameter integer RSENSE_MOHM = 21980,
    parameter integer RTOP_OHM    = 9848,
    parameter integer RBOT_OHM    = 14785,
    parameter integer VT_MV       = 1400,
    parameter integer IMIN_UA     = 500,
    parameter integer IMAX_UA     = 30000,
    parameter integer STEP        = 4,
    parameter integer SETTLE_CYC  = 3_000_000,   // curve trace: 60 ms per point
    // ---- Bode front end (measured) ----
    parameter integer RA1_OHM     = 460900,      // attenuator, DAC node -> v_sig (DMM: 460.9k)
    parameter integer RA2_OHM     = 4657,        // attenuator, v_sig -> GND   (DMM: 4.657k)
    parameter [14:0]  DAC_AMP     = 15'd19661,   // 0.6 of full scale
    parameter integer NMIN        = 4096,        // samples per channel per point
    parameter integer B_SETTLE    = 2_500_000,   // 50 ms after a frequency change
    parameter integer SPOT_GAP    = 25_000_000,  // 0.5 s between 1 kHz lines
    // ---- simulation speed-ups (leave at defaults for hardware) ----
    parameter integer DB_N        = 20,
    parameter integer BAUD        = 115_200,
    parameter         ROM_FILE    = "rtl/sine_rom.hex"
)(
    input  wire       CLOCK_50,
    input  wire [1:0] KEY,
    input  wire [3:0] SW,
    output wire [7:0] LED,

    output wire       ADC_CS_N,
    output wire       ADC_SADDR,
    output wire       ADC_SCLK,
    input  wire       ADC_SDAT,

    output wire       UART_TXD,
    output wire       GATE_PWM,
    output wire       SIG_DAC
);
    localparam integer KATT   = (1000 * (RA1_OHM + RA2_OHM) + RA2_OHM / 2) / RA2_OHM;
    localparam [15:0]  NMIN16 = NMIN;

    // ---------------- reset: power-up only ----------------
    reg [3:0] por = 4'd0;
    always @(posedge CLOCK_50) if (!por[3]) por <= por + 4'd1;
    wire rst = ~por[3];

    // ---------------- buttons and switch ----------------
    wire go_iv, go_bode;
    debounce #(.N(DB_N)) u_key0 (.clk(CLOCK_50), .btn_n(KEY[0]), .pressed(), .press(go_iv));
    debounce #(.N(DB_N)) u_key1 (.clk(CLOCK_50), .btn_n(KEY[1]), .pressed(), .press(go_bode));

    reg sw0_m = 1'b0, sw0_s = 1'b0;
    always @(posedge CLOCK_50) begin sw0_m <= SW[0]; sw0_s <= sw0_m; end

    // ---------------- ADC ----------------
    wire        adc_valid, adc_stb;
    wire [2:0]  adc_ch, adc_stb_ch;
    wire [11:0] adc_data;
    wire        iv_adc_en, b_adc_en, iv_busy, b_busy;
    wire [2:0]  iv_last_ch, b_last_ch;

    adc_spi #(.HALF_SCLK(8)) u_adc (
        .clk(CLOCK_50), .rst(rst),
        .en(iv_adc_en | b_adc_en), .last_ch(iv_last_ch), .order021(b_busy),
        .adc_cs_n(ADC_CS_N), .adc_sclk(ADC_SCLK), .adc_din(ADC_SADDR), .adc_dout(ADC_SDAT),
        .data(adc_data), .data_ch(adc_ch), .data_valid(adc_valid),
        .sample_stb(adc_stb), .sample_ch(adc_stb_ch)
    );

    // ---------------- curve tracer (Phase 1) ----------------
    wire [7:0]         gate_level;
    wire               iv_fmt_start;
    wire [31:0]        iv_fmt_tag;
    wire [2:0]         iv_fmt_tag_len;
    wire [1:0]         iv_fmt_nfields;
    wire signed [23:0] iv_f0, iv_f1, iv_f2;
    wire               fmt_done;

    iv_sweep #(
        .SETTLE_CYC(SETTLE_CYC), .STEP(STEP), .VREF_MV(VREF_MV),
        .RSENSE_MOHM(RSENSE_MOHM), .RTOP_OHM(RTOP_OHM), .RBOT_OHM(RBOT_OHM),
        .VT_MV(VT_MV), .IMIN_UA(IMIN_UA), .IMAX_UA(IMAX_UA), .NAVG_LOG2(4)
    ) u_sweep (
        .clk(CLOCK_50), .rst(rst), .go(go_iv & ~b_busy), .level(gate_level),
        .adc_en(iv_adc_en), .adc_last_ch(iv_last_ch),
        .adc_data(adc_data), .adc_ch(adc_ch), .adc_valid(adc_valid & ~b_busy),
        .fmt_start(iv_fmt_start), .fmt_tag(iv_fmt_tag), .fmt_tag_len(iv_fmt_tag_len),
        .fmt_nfields(iv_fmt_nfields), .fmt_f0(iv_f0), .fmt_f1(iv_f1), .fmt_f2(iv_f2),
        .fmt_done(fmt_done & ~b_busy), .busy(iv_busy)
    );

    gate_pwm #(.WIDTH(8)) u_gate (
        .clk(CLOCK_50), .rst(rst), .level(gate_level), .pwm(GATE_PWM)
    );

    // ---------------- signal generator ----------------
    wire [31:0]        ftw, phase;
    wire               wrap;
    wire [11:0]        ref_addr;
    wire signed [15:0] ref_q;

    sig_gen #(.ROM_FILE(ROM_FILE)) u_gen (
        .clk(CLOCK_50), .rst(rst), .clr(1'b0), .ftw(ftw), .amp(DAC_AMP),
        .phase(phase), .wrap(wrap), .dac_out(SIG_DAC),
        .ref_addr(ref_addr), .ref_q(ref_q)
    );

    // ---------------- Bode measurement ----------------
    wire               m_start, m_done, c_start, c_done;
    wire signed [47:0] s0, c0, s1, c1;
    wire signed [23:0] gain_x1000, phase_x10;

    dft_meas #(.AW(48)) u_dft (
        .clk(CLOCK_50), .rst(rst), .start(m_start), .nmin(NMIN16),
        .phase(phase), .wrap(wrap),
        .sample_stb(adc_stb), .sample_ch(adc_stb_ch),
        .data_valid(adc_valid), .data(adc_data), .data_ch(adc_ch),
        .ref_addr(ref_addr), .ref_q(ref_q),
        .s0(s0), .c0(c0), .s1(s1), .c1(c1), .n0(), .n1(),
        .done(m_done), .busy()
    );

    bode_calc #(.AW(48), .KATT(KATT)) u_calc (
        .clk(CLOCK_50), .rst(rst), .start(c_start),
        .s0(s0), .c0(c0), .s1(s1), .c1(c1),
        .gain_x1000(gain_x1000), .phase_x10(phase_x10),
        .done(c_done), .busy()
    );

    wire               b_fmt_start;
    wire [31:0]        b_fmt_tag;
    wire [2:0]         b_fmt_tag_len;
    wire [1:0]         b_fmt_nfields;
    wire signed [23:0] b_f0, b_f1, b_f2;
    wire               spot_mode;

    bode_sweep #(.SETTLE_CYC(B_SETTLE), .NWRAP(2), .SPOT_GAP(SPOT_GAP)) u_bode (
        .clk(CLOCK_50), .rst(rst), .go(go_bode), .spot(sw0_s), .block(iv_busy),
        .ftw(ftw), .wrap(wrap),
        .adc_en(b_adc_en), .adc_last_ch(b_last_ch),
        .m_start(m_start), .m_done(m_done), .c_start(c_start), .c_done(c_done),
        .gain_x1000(gain_x1000), .phase_x10(phase_x10),
        .fmt_start(b_fmt_start), .fmt_tag(b_fmt_tag), .fmt_tag_len(b_fmt_tag_len),
        .fmt_nfields(b_fmt_nfields), .fmt_f0(b_f0), .fmt_f1(b_f1), .fmt_f2(b_f2),
        .fmt_done(fmt_done & b_busy), .busy(b_busy), .spot_mode(spot_mode)
    );

    // ---------------- line formatting and UART (shared) ----------------
    wire [7:0] tx_data;
    wire       tx_valid, tx_ready;

    line_fmt #(.W(24)) u_fmt (
        .clk(CLOCK_50), .rst(rst),
        .start  (b_busy ? b_fmt_start   : iv_fmt_start),
        .tag    (b_busy ? b_fmt_tag     : iv_fmt_tag),
        .tag_len(b_busy ? b_fmt_tag_len : iv_fmt_tag_len),
        .nfields(b_busy ? b_fmt_nfields : iv_fmt_nfields),
        .f0(b_busy ? b_f0 : iv_f0), .f1(b_busy ? b_f1 : iv_f1), .f2(b_busy ? b_f2 : iv_f2),
        .tx_data(tx_data), .tx_valid(tx_valid), .tx_ready(tx_ready),
        .busy(), .done(fmt_done)
    );

    uart_tx #(.CLK_HZ(50_000_000), .BAUD(BAUD)) u_uart (
        .clk(CLOCK_50), .rst(rst),
        .data(tx_data), .valid(tx_valid), .ready(tx_ready), .tx(UART_TXD)
    );

    // ---------------- LEDs ----------------
    wire alive;
    blink #(.CLK_HZ(50_000_000), .BLINK_HZ(1)) u_alive (.clk(CLOCK_50), .rst(rst), .led(alive));

    assign LED = {3'b000, spot_mode, b_busy, iv_adc_en | b_adc_en, iv_busy, alive};
endmodule
