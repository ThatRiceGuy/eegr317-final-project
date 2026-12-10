// ============================================================================
// iv_sweep.v - Phase 1 curve trace: sweep, store, fit, print
//
// On `go` (KEY0):
//   1. for level = 0, STEP, 2*STEP, ...:
//        set the gate PWM level, wait SETTLE_CYC clocks for the RC filter
//        (60 ms = 5.5 tau of the measured 9.7 ms filter: a 51 mV step
//        settles to within half an ADC step),
//        average 16 samples of VG (IN0), VS (IN1), VD*0.6 (IN2),
//        compute in fixed point
//            VGS = VG - VS            (gate-to-ground is not VGS)
//            ID  = VS / R_sense
//            VDS = VD - VS,  VD = V(IN2) * (RTOP + RBOT) / RBOT
//        and store the point (up to 64 points; STEP >= 4).
//      Stop after the first point with ID > IMAX_UA (or at the top code),
//      and set the gate back to 0 V right away.
//   2. fit the stored points (iv_fit.v): Vt and Kn from the saturated points
//      between the minimum fit current and I_max, two passes
//   3. print every point, with the saturation flag from the FITTED Vt:
//          IV,<vgs_mV>,<id_uA>,<sat>
//      then FIT,<vt_mV>,<kn_uA_per_V2>   (FIT,0,0 if the fit failed)
//      then DONE
//
// Fixed-point (no dividers in the per-point math):
//   q4 voltages are in 1/16 mV:  V_q4 = sum * VREF_MV >> (12 + NAVG_LOG2 - 4)
//   ID_uA = V_q4(S) * KI >> 20,  KI = round(10^6 * 2^16 / RSENSE_MOHM)
//   VD_q4 = V_q4(IN2) * KD >> 14, KD = round((RTOP + RBOT) * 2^14 / RBOT)
//
// VT_MV is the provisional threshold for the fit's first pass.
// ============================================================================
module iv_sweep #(
    parameter integer SETTLE_CYC  = 3_000_000,  // 60 ms at 50 MHz
    parameter integer STEP        = 4,          // gate codes per point (51 mV), >= 4
    parameter integer VREF_MV     = 3290,       // ADC full scale (3.3 V rail), mV
    parameter integer RSENSE_MOHM = 22000,      // R_sense in milliohms (measured)
    parameter integer RTOP_OHM    = 10000,      // VD divider, drain side (measured)
    parameter integer RBOT_OHM    = 15000,      // VD divider, ground side (measured)
    parameter integer VT_MV       = 1400,       // provisional Vt (fit pass 1)
    parameter integer IMIN_UA     = 500,        // Set C: minimum fit current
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
    localparam integer SW   = 12 + NAVG_LOG2;
    localparam integer QSH  = 12 + NAVG_LOG2 - 4;
    localparam [63:0]  KI64 = (64'd1000000 * 64'd65536 + RSENSE_MOHM / 2) / RSENSE_MOHM;
    localparam [27:0]  KI   = KI64[27:0];
    localparam [31:0]  KD32 = ((RTOP_OHM + RBOT_OHM) * 16384 + RBOT_OHM / 2) / RBOT_OHM;
    localparam [15:0]  KD   = KD32[15:0];
    localparam integer CW   = $clog2(SETTLE_CYC + 1);
    localparam [7:0]   LAST_START = 255 - STEP;
    localparam signed [15:0] VT_S = VT_MV;

    localparam [4:0] S_IDLE   = 5'd0,  S_SETTLE = 5'd1,  S_MEAS   = 5'd2,
                     S_CALC1  = 5'd3,  S_CALC2  = 5'd4,  S_STORE  = 5'd5,
                     S_FIT    = 5'd6,  S_FITW   = 5'd7,
                     S_PADDR  = 5'd8,  S_PWAIT  = 5'd9,  S_PLINE  = 5'd10, S_PDONE = 5'd11,
                     S_FITL   = 5'd12, S_FITLW  = 5'd13, S_DONE1  = 5'd14, S_DONE2 = 5'd15;

    reg [4:0]    state;
    reg [CW-1:0] cnt;
    reg          avg_start;
    reg          fit_start;
    reg [6:0]    npts;
    reg [5:0]    p_idx;

    // ---------------- averaging ----------------
    wire [SW-1:0] sum0, sum1, sum2;
    wire          avg_done;

    adc_avg #(.NAVG_LOG2(NAVG_LOG2)) u_avg (
        .clk(clk), .rst(rst), .start(avg_start),
        .adc_en(adc_en), .adc_last_ch(adc_last_ch),
        .adc_data(adc_data), .adc_ch(adc_ch), .adc_valid(adc_valid),
        .sum0(sum0), .sum1(sum1), .sum2(sum2), .done(avg_done)
    );

    // ---------------- per-point fixed-point math ----------------
    wire [31:0] pg = sum0 * VREF_MV;
    wire [31:0] ps = sum1 * VREF_MV;
    wire [31:0] p2 = sum2 * VREF_MV;
    reg  [16:0] vg_q4, vs_q4, v2_q4;

    wire [47:0] pi = vs_q4 * KI;                           // ID_uA * 2^20
    wire [33:0] pd = v2_q4 * KD;                           // VD_q4 * 2^14
    wire [18:0] vd_q4 = pd[32:14];
    reg  signed [19:0] vgs_q4, vds_q4;
    reg  [23:0]        id_ua;

    wire signed [19:0] vgs_r  = (vgs_q4 + 20'sd8) >>> 4;   // rounded to mV
    wire signed [19:0] vds_r  = (vds_q4 + 20'sd8) >>> 4;
    wire signed [15:0] vgs_mv = vgs_r[15:0];
    wire signed [15:0] vds_mv = vds_r[15:0];

    // ---------------- point memory: 64 x {VGS, ID, VDS}, one-clock read ----------------
    reg  [55:0] mem [0:63];
    reg  [55:0] rq;
    reg         mem_we;
    reg  [5:0]  mem_wa;
    reg  [55:0] mem_wd;
    wire [5:0]  fit_addr;
    reg  [5:0]  p_addr;
    wire        printing = (state == S_PADDR) || (state == S_PWAIT) ||
                           (state == S_PLINE) || (state == S_PDONE);
    wire [5:0]  rd_addr  = printing ? p_addr : fit_addr;

    always @(posedge clk) begin
        if (mem_we) mem[mem_wa] <= mem_wd;
        rq <= mem[rd_addr];
    end

    wire signed [15:0] rq_vgs = rq[55:40];
    wire        [23:0] rq_id  = rq[39:16];
    wire signed [15:0] rq_vds = rq[15:0];

    // ---------------- fit ----------------
    wire signed [15:0] fit_vt;
    wire [23:0]        fit_kn;
    wire               fit_ok, fit_done;

    iv_fit #(.IMIN_UA(IMIN_UA), .IMAX_UA(IMAX_UA)) u_fit (
        .clk(clk), .rst(rst), .start(fit_start), .npts(npts), .vt_prov(VT_S),
        .rd_addr(fit_addr), .rd_vgs(rq_vgs), .rd_id(rq_id), .rd_vds(rq_vds),
        .vt_mv(fit_vt), .kn_uav2(fit_kn), .nfit(), .ok(fit_ok), .done(fit_done)
    );

    // saturation flag for a printed point, with the fitted Vt
    wire signed [15:0] vt_sat = fit_ok ? fit_vt : VT_S;
    wire signed [16:0] p_vov  = rq_vgs - vt_sat;
    wire               p_sat = !(rq_vds <= p_vov);

    assign busy = (state != S_IDLE);

    always @(posedge clk) begin
        avg_start <= 1'b0;
        fit_start <= 1'b0;
        fmt_start <= 1'b0;
        mem_we    <= 1'b0;
        if (rst) begin
            state <= S_IDLE;
            level <= 8'd0;
            cnt   <= {CW{1'b0}};
            npts  <= 7'd0;
            p_idx <= 6'd0;
            p_addr <= 6'd0;
            mem_wa <= 6'd0; mem_wd <= 56'd0;
            vg_q4 <= 0; vs_q4 <= 0; v2_q4 <= 0;
            vgs_q4 <= 0; vds_q4 <= 0; id_ua <= 0;
            fmt_tag <= 32'd0; fmt_tag_len <= 3'd1; fmt_nfields <= 2'd0;
            fmt_f0 <= 0; fmt_f1 <= 0; fmt_f2 <= 0;
        end else begin
            case (state)
                S_IDLE: if (go) begin
                    level <= 8'd0;
                    cnt   <= {CW{1'b0}};
                    npts  <= 7'd0;
                    state <= S_SETTLE;
                end

                // ---------- sweep ----------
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
                    state  <= S_STORE;
                end

                S_STORE: begin
                    mem_we <= 1'b1;
                    mem_wa <= npts[5:0];
                    mem_wd <= {vgs_mv, id_ua, vds_mv};
                    npts   <= npts + 1'b1;
                    if (id_ua > IMAX_UA || level > LAST_START) begin
                        level     <= 8'd0;                  // gate off right away
                        state     <= S_FIT;
                    end else begin
                        level <= level + STEP;
                        cnt   <= {CW{1'b0}};
                        state <= S_SETTLE;
                    end
                end

                // ---------- fit ----------
                S_FIT: begin                                // last point is written now
                    fit_start <= 1'b1;
                    state     <= S_FITW;
                end
                S_FITW: if (fit_done) begin
                    p_idx <= 6'd0;
                    state <= S_PADDR;
                end

                // ---------- print the points ----------
                S_PADDR: begin
                    p_addr <= p_idx;
                    state  <= S_PWAIT;
                end
                S_PWAIT: state <= S_PLINE;                  // memory read in flight
                S_PLINE: begin
                    fmt_tag     <= {"IV", 16'h0000};
                    fmt_tag_len <= 3'd2;
                    fmt_nfields <= 2'd3;
                    fmt_f0      <= {{8{rq_vgs[15]}}, rq_vgs};
                    fmt_f1      <= rq_id;
                    fmt_f2      <= {23'd0, p_sat};
                    fmt_start   <= 1'b1;
                    state       <= S_PDONE;
                end
                S_PDONE: if (fmt_done) begin
                    if ({1'b0, p_idx} == npts - 1)
                        state <= S_FITL;
                    else begin
                        p_idx <= p_idx + 1'b1;
                        state <= S_PADDR;
                    end
                end

                // ---------- FIT and DONE ----------
                S_FITL: begin
                    fmt_tag     <= {"FIT", 8'h00};
                    fmt_tag_len <= 3'd3;
                    fmt_nfields <= 2'd2;
                    fmt_f0      <= fit_ok ? {{8{fit_vt[15]}}, fit_vt} : 24'sd0;
                    fmt_f1      <= fit_ok ? fit_kn : 24'd0;
                    fmt_start   <= 1'b1;
                    state       <= S_FITLW;
                end
                S_FITLW: if (fmt_done) state <= S_DONE1;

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
