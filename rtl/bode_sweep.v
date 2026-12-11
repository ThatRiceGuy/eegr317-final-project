// ============================================================================
// bode_sweep.v - Bode sweep sequencer: frequency, settle, measure, print
//
//   go (KEY1 press)  : sweep the 34-point table 10 Hz .. 19.953 kHz
//                      (10 log-spaced points per decade), one
//                      BODE,<f_Hz>,<gain_x1000>,<phase_deg_x10> line per
//                      point, then DONE.
//   spot (SW0 high)  : repeat the 1 kHz point, one BODE line about every
//                      SPOT_GAP clocks, until SW0 goes low (checkpoint 3
//                      sign-off against the scope). No DONE line.
//
// Per point: set the DDS frequency (phase stays continuous), wait SETTLE_CYC
// clocks, then NWRAP whole signal cycles for the amplifier's coupling
// capacitors to settle, then dft_meas (window of whole cycles, >= nmin
// samples per channel), then bode_calc, then the UART line.
// The ADC runs channels 0,1 the whole time the sequencer is busy.
// ============================================================================
module bode_sweep #(
    parameter integer SETTLE_CYC = 2_500_000,   // 50 ms after each frequency change
    parameter integer NWRAP      = 2,           // plus this many signal cycles
    parameter integer SPOT_GAP   = 25_000_000,  // 0.5 s between spot lines
    parameter [5:0]   SPOT_IDX   = 6'd20        // 1000 Hz
)(
    input  wire               clk,
    input  wire               rst,
    input  wire               go,
    input  wire               spot,
    input  wire               block,          // curve trace running: don't start
    // generator
    output reg  [31:0]        ftw,
    input  wire               wrap,
    // ADC
    output wire               adc_en,
    output wire [2:0]         adc_last_ch,
    // measurement
    output reg                m_start,
    input  wire               m_done,
    output reg                c_start,
    input  wire               c_done,
    input  wire signed [23:0] gain_x1000,
    input  wire signed [23:0] phase_x10,
    // line formatter
    output reg                fmt_start,
    output reg  [31:0]        fmt_tag,
    output reg  [2:0]         fmt_tag_len,
    output reg  [1:0]         fmt_nfields,
    output reg  signed [23:0] fmt_f0,
    output reg  signed [23:0] fmt_f1,
    output reg  signed [23:0] fmt_f2,
    input  wire               fmt_done,
    output wire               busy,
    output reg                spot_mode
);
    // ---------------- frequency table: f = round(10 * 10^(k/10)) ----------------
    reg [23:0] tf;
    reg [31:0] tw;
    reg [5:0]  idx;
    always @(*) begin
        case (idx)
            6'd0:  begin tf = 24'd10;    tw = 32'd859;     end
            6'd1:  begin tf = 24'd13;    tw = 32'd1117;    end
            6'd2:  begin tf = 24'd16;    tw = 32'd1374;    end
            6'd3:  begin tf = 24'd20;    tw = 32'd1718;    end
            6'd4:  begin tf = 24'd25;    tw = 32'd2147;    end
            6'd5:  begin tf = 24'd32;    tw = 32'd2749;    end
            6'd6:  begin tf = 24'd40;    tw = 32'd3436;    end
            6'd7:  begin tf = 24'd50;    tw = 32'd4295;    end
            6'd8:  begin tf = 24'd63;    tw = 32'd5412;    end
            6'd9:  begin tf = 24'd79;    tw = 32'd6786;    end
            6'd10: begin tf = 24'd100;   tw = 32'd8590;    end
            6'd11: begin tf = 24'd126;   tw = 32'd10823;   end
            6'd12: begin tf = 24'd158;   tw = 32'd13572;   end
            6'd13: begin tf = 24'd200;   tw = 32'd17180;   end
            6'd14: begin tf = 24'd251;   tw = 32'd21561;   end
            6'd15: begin tf = 24'd316;   tw = 32'd27144;   end
            6'd16: begin tf = 24'd398;   tw = 32'd34188;   end
            6'd17: begin tf = 24'd501;   tw = 32'd43036;   end
            6'd18: begin tf = 24'd631;   tw = 32'd54202;   end
            6'd19: begin tf = 24'd794;   tw = 32'd68204;   end
            6'd20: begin tf = 24'd1000;  tw = 32'd85899;   end
            6'd21: begin tf = 24'd1259;  tw = 32'd108147;  end
            6'd22: begin tf = 24'd1585;  tw = 32'd136150;  end
            6'd23: begin tf = 24'd1995;  tw = 32'd171369;  end
            6'd24: begin tf = 24'd2512;  tw = 32'd215779;  end
            6'd25: begin tf = 24'd3162;  tw = 32'd271614;  end
            6'd26: begin tf = 24'd3981;  tw = 32'd341965;  end
            6'd27: begin tf = 24'd5012;  tw = 32'd430528;  end
            6'd28: begin tf = 24'd6310;  tw = 32'd542025;  end
            6'd29: begin tf = 24'd7943;  tw = 32'd682299;  end
            6'd30: begin tf = 24'd10000; tw = 32'd858993;  end
            6'd31: begin tf = 24'd12589; tw = 32'd1081387; end
            6'd32: begin tf = 24'd15849; tw = 32'd1361419; end
            default: begin tf = 24'd19953; tw = 32'd1713950; end
        endcase
    end
    localparam [5:0] LAST = 6'd33;

    localparam [3:0] S_IDLE = 4'd0, S_SET = 4'd1, S_SETTLE = 4'd2, S_WRAPS = 4'd3,
                     S_MEAS = 4'd4, S_CALC = 4'd5, S_PRINT = 4'd6, S_PWAIT = 4'd7,
                     S_NEXT = 4'd8, S_GAP = 4'd9, S_DONE = 4'd10, S_DWAIT = 4'd11;
    reg [3:0]  st;
    reg [31:0] cnt;
    reg [3:0]  nw;
    reg [23:0] f_hz;

    assign busy        = (st != S_IDLE);
    assign adc_en      = busy;
    assign adc_last_ch = 3'd1;

    always @(posedge clk) begin
        m_start   <= 1'b0;
        c_start   <= 1'b0;
        fmt_start <= 1'b0;
        if (rst) begin
            st <= S_IDLE; idx <= 6'd0; cnt <= 32'd0; nw <= 4'd0; f_hz <= 24'd0;
            ftw <= 32'd85899; spot_mode <= 1'b0;
            fmt_tag <= 32'd0; fmt_tag_len <= 3'd1; fmt_nfields <= 2'd0;
            fmt_f0 <= 24'sd0; fmt_f1 <= 24'sd0; fmt_f2 <= 24'sd0;
        end else begin
            case (st)
                S_IDLE: begin
                    if (!block && spot) begin
                        spot_mode <= 1'b1; idx <= SPOT_IDX; st <= S_SET;
                    end else if (!block && go) begin
                        spot_mode <= 1'b0; idx <= 6'd0; st <= S_SET;
                    end
                end
                S_SET: begin
                    ftw  <= tw;
                    f_hz <= tf;
                    cnt  <= SETTLE_CYC;
                    st   <= S_SETTLE;
                end
                S_SETTLE: begin
                    if (cnt == 0) begin nw <= 4'd0; st <= S_WRAPS; end
                    else cnt <= cnt - 32'd1;
                end
                S_WRAPS: begin
                    if (nw >= NWRAP) begin m_start <= 1'b1; st <= S_MEAS; end
                    else if (wrap)   nw <= nw + 4'd1;
                end
                S_MEAS: if (m_done) begin c_start <= 1'b1; st <= S_CALC; end
                S_CALC: if (c_done) st <= S_PRINT;
                S_PRINT: begin
                    fmt_tag     <= "BODE";
                    fmt_tag_len <= 3'd4;
                    fmt_nfields <= 2'd3;
                    fmt_f0      <= f_hz;
                    fmt_f1      <= gain_x1000;
                    fmt_f2      <= phase_x10;
                    fmt_start   <= 1'b1;
                    st          <= S_PWAIT;
                end
                S_PWAIT: if (fmt_done) st <= S_NEXT;
                S_NEXT: begin
                    if (spot_mode) begin
                        cnt <= SPOT_GAP;
                        st  <= S_GAP;
                    end else if (idx == LAST) begin
                        st <= S_DONE;
                    end else begin
                        idx <= idx + 6'd1;
                        st  <= S_SET;
                    end
                end
                S_GAP: begin
                    if (!spot)         begin spot_mode <= 1'b0; st <= S_IDLE; end
                    else if (cnt == 0) st <= S_SETTLE;      // same frequency: short settle
                    else               cnt <= cnt - 32'd1;
                end
                S_DONE: begin
                    fmt_tag     <= "DONE";
                    fmt_tag_len <= 3'd4;
                    fmt_nfields <= 2'd0;
                    fmt_start   <= 1'b1;
                    st          <= S_DWAIT;
                end
                S_DWAIT: if (fmt_done) st <= S_IDLE;
                default: st <= S_IDLE;
            endcase
        end
    end
endmodule
