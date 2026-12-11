// ============================================================================
// curve_top.v - Phase 1 top level: MOSFET curve tracer on the DE0-Nano
//
//   KEY[0]  press: run a sweep, fit Vt and Kn, then print the IV lines,
//           FIT,<vt_mV>,<kn_uA_per_V2> and DONE over the UART
//   KEY[1]  hold: reset (gate goes to 0 V)
//   LED[0]  1 Hz heartbeat      LED[1] sweep running      LED[2] ADC running
//
//   GATE_PWM  JP1 pin 4  (GPIO_0[1]) -> 10 kOhm / 1 uF filter -> gate (VG)
//   UART_TXD  JP1 pin 2  (GPIO_0[0]) -> USB-UART adapter RX, 115200 8N1
//   ADC IN0 = VG, IN1 = VS (across R_sense), IN2 = VD through 10k/15k divider
//
// Set the measured fixture values in the parameters below.
// Also measured (used in the design checks, not in the FPGA math):
//   R_D = 98.75 ohm, 5 V rail = 4.999 V
//   -> current limit with the gate fully on: 4.999 / (98.75 + 21.98) = 41.4 mA
//   -> worst-case MOSFET dissipation: 4.999^2 / (4 * 120.73) = 51.7 mW
//   -> IN2 with the drain at 4.999 V: 4.999 * 14.785 / 24.633 = 3.000 V (< 3.29 V)
// Wires and instances only, plus the power-on reset and KEY[1] synchronizer.
// ============================================================================
module curve_top #(
    // ---- measured fixture values: edit these ----
    parameter integer VREF_MV     = 3290,      // 3.3 V rail (ADC full scale), mV (DMM: 3.290 V)
    parameter integer RSENSE_MOHM = 21980,     // R_sense, milliohms (DMM: 21.98 ohm)
    parameter integer RTOP_OHM    = 9848,      // VD divider, drain side (DMM: 9.848 k)
    parameter integer RBOT_OHM    = 14785,     // VD divider, ground side (DMM: 14.785 k)
    parameter integer VT_MV       = 1400,      // provisional Vt (fit pass 1)
    // ---- sweep settings ----
    parameter integer IMIN_UA     = 500,       // Set C minimum fit current
    parameter integer IMAX_UA     = 30000,     // Set C I_max
    parameter integer STEP        = 4,         // gate codes per point (51 mV)
    parameter integer SETTLE_CYC  = 3_000_000, // 60 ms per point
    // ---- simulation speed-ups (leave at defaults for hardware) ----
    parameter integer DB_N        = 20,
    parameter integer BAUD        = 115_200
)(
    input  wire       CLOCK_50,
    input  wire [1:0] KEY,
    output wire [7:0] LED,

    output wire       ADC_CS_N,
    output wire       ADC_SADDR,
    output wire       ADC_SCLK,
    input  wire       ADC_SDAT,

    output wire       UART_TXD,
    output wire       GATE_PWM
);

    // ---------------- reset: 8 clocks at power-up, or while KEY[1] is held ----------------
    reg [3:0] por  = 4'd0;
    reg       k1_m = 1'b1, k1_s = 1'b1;
    always @(posedge CLOCK_50) begin
        if (!por[3]) por <= por + 4'd1;
        k1_m <= KEY[1];
        k1_s <= k1_m;
    end
    wire rst = ~por[3] | ~k1_s;

    // ---------------- KEY[0] ----------------
    wire go;
    debounce #(.N(DB_N)) u_key0 (.clk(CLOCK_50), .btn_n(KEY[0]), .pressed(), .press(go));

    // ---------------- ADC ----------------
    wire        adc_en, adc_valid;
    wire [2:0]  adc_last_ch, adc_ch;
    wire [11:0] adc_data;

    adc_spi #(.HALF_SCLK(8)) u_adc (
        .clk(CLOCK_50), .rst(rst), .en(adc_en), .last_ch(adc_last_ch), .order021(1'b0),
        .adc_cs_n(ADC_CS_N), .adc_sclk(ADC_SCLK), .adc_din(ADC_SADDR), .adc_dout(ADC_SDAT),
        .data(adc_data), .data_ch(adc_ch), .data_valid(adc_valid),
        .sample_stb(), .sample_ch()
    );

    // ---------------- sweep ----------------
    wire [7:0]         gate_level;
    wire               fmt_start, fmt_done, sweep_busy;
    wire [31:0]        fmt_tag;
    wire [2:0]         fmt_tag_len;
    wire [1:0]         fmt_nfields;
    wire signed [23:0] fmt_f0, fmt_f1, fmt_f2;

    iv_sweep #(
        .SETTLE_CYC(SETTLE_CYC), .STEP(STEP), .VREF_MV(VREF_MV),
        .RSENSE_MOHM(RSENSE_MOHM), .RTOP_OHM(RTOP_OHM), .RBOT_OHM(RBOT_OHM),
        .VT_MV(VT_MV), .IMIN_UA(IMIN_UA), .IMAX_UA(IMAX_UA), .NAVG_LOG2(4)
    ) u_sweep (
        .clk(CLOCK_50), .rst(rst), .go(go), .level(gate_level),
        .adc_en(adc_en), .adc_last_ch(adc_last_ch),
        .adc_data(adc_data), .adc_ch(adc_ch), .adc_valid(adc_valid),
        .fmt_start(fmt_start), .fmt_tag(fmt_tag), .fmt_tag_len(fmt_tag_len),
        .fmt_nfields(fmt_nfields), .fmt_f0(fmt_f0), .fmt_f1(fmt_f1), .fmt_f2(fmt_f2),
        .fmt_done(fmt_done), .busy(sweep_busy)
    );

    // ---------------- gate DAC ----------------
    gate_pwm #(.WIDTH(8)) u_gate (
        .clk(CLOCK_50), .rst(rst), .level(gate_level), .pwm(GATE_PWM)
    );

    // ---------------- line formatting and UART ----------------
    wire [7:0] tx_data;
    wire       tx_valid, tx_ready;

    line_fmt #(.W(24)) u_fmt (
        .clk(CLOCK_50), .rst(rst), .start(fmt_start),
        .tag(fmt_tag), .tag_len(fmt_tag_len), .nfields(fmt_nfields),
        .f0(fmt_f0), .f1(fmt_f1), .f2(fmt_f2),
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

    assign LED = {5'b00000, adc_en, sweep_busy, alive};

endmodule
