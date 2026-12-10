// ============================================================================
// iv_sweep.v - Phase 1 curve trace: step the gate, measure, print IV lines
//
// On `go` (KEY0):
//   for level = 0, STEP, 2*STEP, ...:
//     1. set the gate PWM level, wait SETTLE_CYC clocks for the RC filter
//        (60 ms = 5.5 tau of the measured 9.7 ms filter: a 51 mV step settles
//        to within half an ADC step)
//     2. average 16 samples of VG (IN0), VS (IN1), VD*0.6 (IN2)
//     3. compute in fixed point:
//          VGS = VG - VS            (gate-to-ground is not VGS)
//          ID  = VS / R_sense
//          VDS = VD - VS,  VD = V(IN2) * (RTOP + RBOT) / RBOT
//          sat = !(VDS <= VGS - Vt)
//     4. print  IV,<vgs_mV>,<id_uA>,<sat>
//     5. stop after the point where ID > IMAX_UA, or at the top gate code
//   then gate back to 0 V and print DONE.
//
// Fixed-point (no dividers; every constant is worked out at compile time):
//   q4 voltages are in 1/16 mV:  V_q4 = sum * VREF_MV >> (12 + NAVG_LOG2 - 4)
//   ID_uA = V_q4(S) * KI >> 20,  KI = round(10^6 * 2^16 / RSENSE_MOHM)
//   VD_q4 = V_q4(IN2) * KD >> 14, KD = round((RTOP + RBOT) * 2^14 / RBOT)
//
// VT_MV is a provisional threshold for the saturation flag (from the
// gate-tied-to-drain check). Checkpoint 2 replaces it with the fitted Vt.
// ============================================================================
module iv_sweep #(
    parameter integer SETTLE_CYC  = 3_000_000,  // 60 ms at 50 MHz
    parameter integer STEP        = 4,          // gate codes per point (51 mV)
    parameter integer VREF_MV     = 3290,       // ADC full scale (3.3 V rail), mV
    parameter integer RSENSE_MOHM = 22000,      // R_sense in milliohms (measured)
    parameter integer RTOP_OHM    = 10000,      // VD divider, drain side (measured)
    parameter integer RBOT_OHM    = 15000,      // VD divider, ground side (measured)
    parameter integer VT_MV       = 1400,       // provisional Vt for the sat flag
    parameter integer IMAX_UA     = 30000,      // Set C: I_max = 30 mA
    parameter integer NAVG_LOG2   = 4
)(
    input  wire               clk,
    input  wire               rst,
    input  wire               go,               // one-cycle pulse (KEY0)

    output reg  [7:0]         level,            // gate PWM level

    // to/from adc_spi
    output wire               adc_en,
    output wire [2:0]         adc_last_ch,
    input  wire [11:0]        adc_data,
    input  wire [2:0]         adc_ch,
    input  wire               adc_valid,

    // to/from line_fmt
    output reg                fmt_start,
    output reg  [31:0]        fmt_tag,
    output reg  [2:0]         fmt_tag_len,
    output reg  [1:0]         fmt_nfields,
    output reg  signed [23:0] fmt_f0,
    output reg  signed [23:0] fmt_f1,
    output reg  signed [23:0] fmt_f2,
    input  wire               fmt_done,

    output wire               busy
);

    // ---------------- compile-time constants ----------------
    localparam integer SW  = 12 + NAVG_LOG2;               // sum width
    localparam integer QSH = 12 + NAVG_LOG2 - 4;           // sum*VREF -> 1/16 mV
    localparam [63:0]  KI64 = (64'd1000000 * 64'd65536 + RSENSE_MOHM / 2) / RSENSE_MOHM;
    localparam [27:0]  KI   = KI64[27:0];
    localparam [31:0]  KD32 = ((RTOP_OHM + RBOT_OHM) * 16384 + RBOT_OHM / 2) / RBOT_OHM;
    localparam [15:0]  KD   = KD32[15:0];
    localparam integer CW  = $clog2(SETTLE_CYC + 1);
    localparam [7:0]   LAST_START = 8'd255 - STEP;        // no room for another step above this

    localparam [3:0] S_IDLE   = 4'd0,
                     S_SETTLE = 4'd1,
                     S_MEAS   = 4'd2,
                     S_CALC1  = 4'd3,
                     S_CALC2  = 4'd4,
                     S_CALC3  = 4'd5,
                     S_PRINT  = 4'd6,
                     S_DONE1  = 4'd7,
                     S_DONE2  = 4'd8;

    reg [3:0]    state;
    reg [CW-1:0] cnt;
    reg          avg_start;
    reg          stop;

    // ---------------- averaging ----------------
    wire [SW-1:0] sum0, sum1, sum2;
    wire          avg_done;

    adc_avg #(.NAVG_LOG2(NAVG_LOG2)) u_avg (
        .clk(clk), .rst(rst), .start(avg_start),
        .adc_en(adc_en), .adc_last_ch(adc_last_ch),
        .adc_data(adc_data), .adc_ch(adc_ch), .adc_valid(adc_valid),
        .sum0(sum0), .sum1(sum1), .sum2(sum2), .done(avg_done)
    );

    // ---------------- stage 1: voltages in 1/16 mV ----------------
    wire [31:0] pg = sum0 * VREF_MV;
    wire [31:0] ps = sum1 * VREF_MV;
    wire [31:0] p2 = sum2 * VREF_MV;
    reg  [16:0] vg_q4, vs_q4, v2_q4;

    // ---------------- stage 2: VGS, ID, VDS ----------------
    wire [47:0] pi = vs_q4 * KI;                           // ID_uA * 2^20
    wire [33:0] pd = v2_q4 * KD;                           // VD_q4 * 2^14
    wire [18:0] vd_q4 = pd >> 14;
    reg  signed [19:0] vgs_q4, vds_q4;
    reg  [23:0]        id_ua;

    // ---------------- stage 3: fields ----------------
    wire signed [19:0] vgs_mv = (vgs_q4 + 20'sd8) >>> 4;   // rounded to mV
    wire signed [21:0] vov_q4 = vgs_q4 - (VT_MV * 16);      // VGS - Vt
    wire               sat    = !(vds_q4 <= vov_q4);

    assign busy = (state != S_IDLE);

    always @(posedge clk) begin
        avg_start <= 1'b0;
        fmt_start <= 1'b0;
        if (rst) begin
            state <= S_IDLE;
            level <= 8'd0;
            cnt   <= {CW{1'b0}};
            stop  <= 1'b0;
            vg_q4 <= 0; vs_q4 <= 0; v2_q4 <= 0;
            vgs_q4 <= 0; vds_q4 <= 0; id_ua <= 0;
            fmt_tag <= 32'd0; fmt_tag_len <= 3'd1; fmt_nfields <= 2'd0;
            fmt_f0 <= 0; fmt_f1 <= 0; fmt_f2 <= 0;
        end else begin
            case (state)
                S_IDLE: if (go) begin
                    level <= 8'd0;
                    cnt   <= {CW{1'b0}};
                    state <= S_SETTLE;
                end

                S_SETTLE: begin
                    if (cnt == SETTLE_CYC - 1) begin
                        avg_start <= 1'b1;
                        state     <= S_MEAS;
                    end else
                        cnt <= cnt + 1'b1;
                end

                S_MEAS: if (avg_done) state <= S_CALC1;

                S_CALC1: begin
                    vg_q4 <= pg >> QSH;
                    vs_q4 <= ps >> QSH;
                    v2_q4 <= p2 >> QSH;
                    state <= S_CALC2;
                end

                S_CALC2: begin
                    vgs_q4 <= $signed({3'b000, vg_q4}) - $signed({3'b000, vs_q4});
                    vds_q4 <= $signed({1'b0, vd_q4})  - $signed({3'b000, vs_q4});
                    id_ua  <= (pi + 48'd524288) >> 20;      // rounded
                    state  <= S_CALC3;
                end

                S_CALC3: begin
                    fmt_tag     <= {"IV", 16'h0000};
                    fmt_tag_len <= 3'd2;
                    fmt_nfields <= 2'd3;
                    fmt_f0      <= {{4{vgs_mv[19]}}, vgs_mv};
                    fmt_f1      <= id_ua;
                    fmt_f2      <= {23'd0, sat};
                    fmt_start   <= 1'b1;
                    stop        <= (id_ua > IMAX_UA) || (level > LAST_START);
                    state       <= S_PRINT;
                end

                S_PRINT: if (fmt_done) begin
                    if (stop) begin
                        level <= 8'd0;                     // gate off right away
                        state <= S_DONE1;
                    end else begin
                        level <= level + STEP;
                        cnt   <= {CW{1'b0}};
                        state <= S_SETTLE;
                    end
                end

                S_DONE1: begin
                    fmt_tag     <= "DONE";
                    fmt_tag_len <= 3'd4;
                    fmt_nfields <= 2'd0;
                    fmt_start   <= 1'b1;
                    state       <= S_DONE2;
                end

                S_DONE2: if (fmt_done) state <= S_IDLE;

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
