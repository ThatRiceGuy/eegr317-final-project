// ============================================================================
// adc_spi.v - SPI controller for the DE0-Nano's ADC128S022, with channel sequencing
//
// Runs one 16-SCLK conversion frame after another while `en` is high, and
// steps through channels 0, 1, ..., last_ch, 0, 1, ...
//   Phase 1: last_ch = 2  ->  IN0 = VG, IN1 = VS, IN2 = VD
//   Phase 2: order021 = 1 ->  IN0 = reference, IN2 = steady DC, IN1 = amplifier output
//            The IN2 conversion between IN0 and IN1 empties the ADC's sampling
//            capacitor of the IN0 signal, so the charge it dumps into IN1 at the
//            start of each IN1 track no longer follows the input (measured:
//            that kickback cut the amplifier's output ~4 %). IN2 results are unused.
//
// ADC facts this design relies on (ADC128S022 datasheet, SNAS334F):
//   - A frame starts when CS falls and ends when CS rises; 16 SCLK rising
//     edges per conversion.
//   - DIN is read on SCLK rising edges. Control byte, MSB first:
//     bit 7..0 = x, x, ADD2, ADD1, ADD0, x, x, x.
//   - DOUT changes on SCLK falling edges (valid within tDACC = 27 ns):
//     falling edges 1-4 give 0s, falling edges 5-16 give D11..D0.
//   - The input is tracked for the first 3 SCLK cycles and held at the 4th
//     falling edge.
//   - The address sent in a frame selects the channel for the NEXT frame.
//     So the result read in frame n belongs to the address sent in frame n-1.
//   - fSCLK 0.8-3.2 MHz, high and low times >= 40% of the period,
//     tCSS, tCSH, tDS, tDH >= 10 ns.
//
// Timing produced here (HALF_SCLK = 8 at 50 MHz):
//   SCLK = 50 MHz / 16 = 3.125 MHz, 50% duty. SCLK idles high, so the first
//   edge after CS falls is falling edge 1.
//   Each half period of SCLK is HALF_SCLK clocks. One frame is 34 half
//   periods: 1 (CS low, SCLK high: setup) + 32 (16 SCLK cycles) + 1 (CS high).
//   Frame = 34 * 8 = 272 clocks = 5.44 us -> 183.8 ksps total.
//   DIN changes on SCLK falling edges, a half period (160 ns) before the
//   rising edge that reads it and a half period after the previous one.
//   DOUT is sampled at the moment SCLK rises, 160 ns after the falling edge
//   that changed it, so it is long settled and needs no synchronizer.
//
// Outputs:
//   data/data_ch/data_valid : one result per frame; data_ch is the channel
//                             that was actually converted.
//   sample_stb/sample_ch    : one-cycle pulse at the hold instant (4th falling
//                             edge). Phase 2 latches the DDS phase on this.
// Each run (en going high from idle) starts by sending channel 0. The first
// frame of a run is thrown away: it converts whatever channel the ADC was left
// holding, which we don't track across a reset or an idle period. So the
// first result of every run is channel 0, then 1, ..., last_ch, 0, ...
// If last_ch changes in the middle of a run, the sequence wraps as soon as it
// passes the new last_ch; the data_ch tag is always the channel converted.
// ============================================================================
module adc_spi #(
    parameter HALF_SCLK = 8          // clocks per SCLK half period (>= 2)
)(
    input  wire        clk,
    input  wire        rst,          // synchronous, active high
    input  wire        en,           // run frames back to back while high
    input  wire [2:0]  last_ch,      // sequence channels 0 .. last_ch
    input  wire        order021,     // 1: sequence 0, 2, 1, 0, 2, 1 ... (Bode; ignores last_ch)

    // ADC pins (DE0-Nano names: ADC_CS_N, ADC_SCLK, ADC_SADDR, ADC_SDAT)
    output reg         adc_cs_n,
    output reg         adc_sclk,
    output reg         adc_din,
    input  wire        adc_dout,

    // results
    output reg  [11:0] data,         // ADC code, 0..4095 (LSB = 3.3 V / 4096)
    output reg  [2:0]  data_ch,
    output reg         data_valid,   // one-cycle pulse
    output reg         sample_stb,   // one-cycle pulse at the hold instant
    output reg  [2:0]  sample_ch
);

    localparam integer DW = (HALF_SCLK > 1) ? $clog2(HALF_SCLK) : 1;
    localparam [5:0]   HP_LAST_SCLK = 6'd32;   // half period after the 16th rising edge
    localparam [5:0]   HP_GAP       = 6'd33;   // CS high between frames

    reg          busy;       // a frame (including its CS-high gap) is in progress
    reg [DW-1:0] div;        // clocks elapsed in the current half period
    reg [5:0]    hp;         // half period index within the frame, 0..33
    reg [15:0]   shreg;      // bits read from DOUT, MSB first
    reg [2:0]    next_ch;    // address being sent in this frame
    reg [2:0]    cur_ch;     // channel being converted in this frame
    reg          discard;    // this frame's result is unusable

    wire [7:0] ctrl     = {2'b00, next_ch, 3'b000};
    wire       half_end = (div == HALF_SCLK - 1);
    wire [5:0] hp_n     = hp + 6'd1;            // half period we are entering

    always @(posedge clk) begin
        data_valid <= 1'b0;
        sample_stb <= 1'b0;

        if (rst) begin
            busy     <= 1'b0;
            adc_cs_n <= 1'b1;
            adc_sclk <= 1'b1;
            adc_din  <= 1'b0;
            div      <= {DW{1'b0}};
            hp       <= 6'd0;
            shreg    <= 16'd0;
            next_ch  <= 3'd0;
            cur_ch   <= 3'd0;
            discard  <= 1'b1;
            data     <= 12'd0;
            data_ch  <= 3'd0;
            sample_ch <= 3'd0;
        end else if (!busy) begin
            // idle: CS high, SCLK high. Start a frame when enabled.
            if (en) begin
                busy     <= 1'b1;
                adc_cs_n <= 1'b0;
                hp       <= 6'd0;
                div      <= {DW{1'b0}};
                discard  <= 1'b1;            // ADC's address unknown after idle
                next_ch  <= 3'd0;            // every run starts at channel 0
            end
        end else if (!half_end) begin
            div <= div + 1'b1;
        end else begin
            div <= {DW{1'b0}};
            hp  <= hp_n;

            if (hp_n >= 6'd1 && hp_n <= HP_LAST_SCLK) begin
                if (hp_n[0]) begin
                    // falling edge number (hp_n + 1) / 2
                    adc_sclk <= 1'b0;
                    // DIN bit for the rising edge that follows: control
                    // byte bit 7 at rising edge 1 ... bit 0 at rising edge 8
                    adc_din  <= (hp_n <= 6'd15) ? ctrl[7 - hp_n[4:1]] : 1'b0;
                    if (hp_n == 6'd7 && !discard) begin   // 4th falling edge: hold
                        sample_stb <= 1'b1;
                        sample_ch  <= cur_ch;
                    end
                end else begin
                    // rising edge number hp_n / 2: read the bit DOUT has held
                    // since the previous falling edge
                    adc_sclk <= 1'b1;
                    shreg    <= {shreg[14:0], adc_dout};
                end
            end else if (hp_n == HP_GAP) begin
                // 160 ns after the 16th rising edge: end the frame
                adc_cs_n <= 1'b1;
                adc_din  <= 1'b0;
                if (!discard) begin
                    data       <= shreg[11:0];
                    data_ch    <= cur_ch;
                    data_valid <= 1'b1;
                end
                discard <= 1'b0;
                cur_ch  <= next_ch;
                if (order021)
                    next_ch <= (next_ch == 3'd0) ? 3'd2 : (next_ch == 3'd2) ? 3'd1 : 3'd0;
                else
                    next_ch <= (next_ch >= last_ch) ? 3'd0 : next_ch + 3'd1;
            end else if (hp_n == HP_GAP + 6'd1) begin
                // CS-high gap is over: next frame, or stop
                if (en) begin
                    adc_cs_n <= 1'b0;
                    hp       <= 6'd0;
                end else begin
                    busy <= 1'b0;
                end
            end
        end
    end

endmodule
