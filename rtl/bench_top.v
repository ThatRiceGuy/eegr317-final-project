// ============================================================================
// bench_top.v - Checkpoint 1 bench check on the DE0-Nano
//
//   KEY[0]  press: read IN0-IN2 (16 samples each) and print over the UART
//               ADC,0,<mV>,<code>
//               ADC,1,<mV>,<code>
//               ADC,2,<mV>,<code>
//   KEY[1]  hold: reset
//   LED[0]  1 Hz heartbeat (design is running)
//   LED[1]  measuring/printing
//   LED[2]  ADC running
//   UART_TXD (JP1 pin 2, GPIO_0[0]) -> USB-UART adapter RX, 115200 8N1
//   GATE_PWM (JP1 pin 4, GPIO_0[1]) -> gate RC filter (10 kOhm, 1 uF)
//            step test: alternates 0.82 V / 2.47 V every 200 ms
//   STEP_SYNC (JP1 pin 6, GPIO_0[3]) -> scope trigger, high while the
//            gate level is HI
//
// Wires and instances only, plus the power-on reset and KEY[1] synchronizer.
// Set VREF_MV to your DMM reading of the 3.3 V rail (JP1 pin 29), in mV.
// ============================================================================
module bench_top #(
    parameter VREF_MV = 3290,       // your DMM reading of the 3.3 V rail, in mV
    parameter DB_N    = 20,         // KEY[0] debounce: 2^20 clocks = 21 ms (testbench uses less)
    parameter STEP_HALF = 10_000_000 // gate step test: 200 ms per level
)(
    input  wire       CLOCK_50,
    input  wire [1:0] KEY,          // active low
    output wire [7:0] LED,

    output wire       ADC_CS_N,
    output wire       ADC_SADDR,    // to ADC DIN
    output wire       ADC_SCLK,
    input  wire       ADC_SDAT,     // from ADC DOUT

    output wire       UART_TXD,
    output wire       GATE_PWM,
    output wire       STEP_SYNC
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

    // ---------------- KEY[0]: synchronize, debounce, one pulse per press ----------------
    wire go;
    debounce #(.N(DB_N)) u_key0 (
        .clk(CLOCK_50), .btn_n(KEY[0]), .pressed(), .press(go)
    );

    // ---------------- ADC ----------------
    wire        adc_en;
    wire [2:0]  adc_last_ch;
    wire [11:0] adc_data;
    wire [2:0]  adc_ch;
    wire        adc_valid;

    adc_spi #(.HALF_SCLK(8)) u_adc (
        .clk(CLOCK_50), .rst(rst), .en(adc_en), .last_ch(adc_last_ch), .order021(1'b0),
        .adc_cs_n(ADC_CS_N), .adc_sclk(ADC_SCLK), .adc_din(ADC_SADDR), .adc_dout(ADC_SDAT),
        .data(adc_data), .data_ch(adc_ch), .data_valid(adc_valid),
        .sample_stb(), .sample_ch()
    );

    // ---------------- averaging and millivolts ----------------
    wire               fmt_start, fmt_done, bench_busy;
    wire [31:0]        fmt_tag;
    wire [2:0]         fmt_tag_len;
    wire [1:0]         fmt_nfields;
    wire signed [23:0] fmt_f0, fmt_f1, fmt_f2;

    adc_bench #(.VREF_MV(VREF_MV), .NAVG_LOG2(4)) u_bench (
        .clk(CLOCK_50), .rst(rst), .go(go),
        .adc_en(adc_en), .adc_last_ch(adc_last_ch),
        .adc_data(adc_data), .adc_ch(adc_ch), .adc_valid(adc_valid),
        .fmt_start(fmt_start), .fmt_tag(fmt_tag), .fmt_tag_len(fmt_tag_len),
        .fmt_nfields(fmt_nfields), .fmt_f0(fmt_f0), .fmt_f1(fmt_f1), .fmt_f2(fmt_f2),
        .fmt_done(fmt_done), .busy(bench_busy)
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

    uart_tx #(.CLK_HZ(50_000_000), .BAUD(115_200)) u_uart (
        .clk(CLOCK_50), .rst(rst),
        .data(tx_data), .valid(tx_valid), .ready(tx_ready), .tx(UART_TXD)
    );

    // ---------------- gate PWM DAC: step test for the settling measurement ----------------
    wire [7:0] gate_level;

    step_gen #(.HALF(STEP_HALF), .LO(8'd64), .HI(8'd192)) u_step (
        .clk(CLOCK_50), .rst(rst), .hi(STEP_SYNC), .level(gate_level)
    );

    gate_pwm #(.WIDTH(8)) u_gate (
        .clk(CLOCK_50), .rst(rst), .level(gate_level), .pwm(GATE_PWM)
    );

    // ---------------- LEDs ----------------
    wire alive;
    blink #(.CLK_HZ(50_000_000), .BLINK_HZ(1)) u_alive (
        .clk(CLOCK_50), .rst(rst), .led(alive)
    );

    assign LED = {5'b00000, adc_en, bench_busy, alive};

endmodule
