// ============================================================================
// adc_bench.v - Checkpoint 1 bench check: average IN0-IN2, print millivolts
//
// On `go`: runs the ADC controller over channels 0-2 until each channel has
// 2^NAVG_LOG2 samples (16 by default), then prints one line per channel:
//
//     ADC,<ch>,<mV>,<average code>
//
// Conversion (slide 15, multiply then shift, no divider):
//     mV = sum * VREF_MV / (4096 * 2^NAVG_LOG2)
//        = (sum * VREF_MV + 2^(SW-1)) >> SW,   SW = 12 + NAVG_LOG2
// where sum is the 16-sample total and VREF_MV is the ADC's full scale,
// measured on the board's 3.3 V rail. The + 2^(SW-1) rounds to nearest.
// Width: sum < 2^16, VREF_MV < 2^12, so the product fits in 28 bits.
// ============================================================================
module adc_bench #(
    parameter VREF_MV   = 3290,     // ADC full scale in mV (measure the 3.3 V rail)
    parameter NAVG_LOG2 = 4         // average 2^4 = 16 samples per channel
)(
    input  wire               clk,
    input  wire               rst,
    input  wire               go,            // one-cycle pulse: measure and print

    // to/from adc_spi
    output reg                adc_en,
    output wire [2:0]         adc_last_ch,
    input  wire [11:0]        adc_data,
    input  wire [2:0]         adc_ch,
    input  wire               adc_valid,

    // to/from line_fmt
    output reg                fmt_start,
    output wire [31:0]        fmt_tag,
    output wire [2:0]         fmt_tag_len,
    output wire [1:0]         fmt_nfields,
    output wire signed [23:0] fmt_f0,
    output wire signed [23:0] fmt_f1,
    output wire signed [23:0] fmt_f2,
    input  wire               fmt_done,

    output wire               busy
);

    localparam integer SW = 12 + NAVG_LOG2;          // sum width, and shift

    localparam [1:0] S_IDLE    = 2'd0,
                     S_COLLECT = 2'd1,
                     S_PRINT   = 2'd2,
                     S_WAIT    = 2'd3;

    reg [1:0]          state;
    reg [SW-1:0]       acc0, acc1, acc2;             // per-channel sums
    reg [NAVG_LOG2:0]  cnt0, cnt1, cnt2;             // samples so far (top bit = full)
    reg [1:0]          pch;                          // channel being printed

    wire full0 = cnt0[NAVG_LOG2];
    wire full1 = cnt1[NAVG_LOG2];
    wire full2 = cnt2[NAVG_LOG2];

    // ---------------- millivolts for the channel being printed ----------------
    reg  [SW-1:0] sum;
    always @(*) begin
        case (pch)
            2'd0:    sum = acc0;
            2'd1:    sum = acc1;
            default: sum = acc2;
        endcase
    end

    wire [31:0] prod = sum * VREF_MV;                          // < 2^28
    wire [31:0] mv   = (prod + (32'd1 << (SW - 1))) >> SW;     // rounded

    assign adc_last_ch = 3'd2;
    assign fmt_tag     = {"ADC", 8'h00};
    assign fmt_tag_len = 3'd3;
    assign fmt_nfields = 2'd3;
    assign fmt_f0      = {22'd0, pch};
    assign fmt_f1      = mv[23:0];
    assign fmt_f2      = sum >> NAVG_LOG2;                     // average code
    assign busy        = (state != S_IDLE);

    always @(posedge clk) begin
        fmt_start <= 1'b0;
        if (rst) begin
            state  <= S_IDLE;
            adc_en <= 1'b0;
            pch    <= 2'd0;
            acc0 <= 0; acc1 <= 0; acc2 <= 0;
            cnt0 <= 0; cnt1 <= 0; cnt2 <= 0;
        end else begin
            case (state)
                S_IDLE: if (go) begin
                    acc0 <= 0; acc1 <= 0; acc2 <= 0;
                    cnt0 <= 0; cnt1 <= 0; cnt2 <= 0;
                    adc_en <= 1'b1;
                    state  <= S_COLLECT;
                end

                S_COLLECT: begin
                    if (adc_valid) begin
                        case (adc_ch)
                            3'd0: if (!full0) begin acc0 <= acc0 + adc_data; cnt0 <= cnt0 + 1'b1; end
                            3'd1: if (!full1) begin acc1 <= acc1 + adc_data; cnt1 <= cnt1 + 1'b1; end
                            3'd2: if (!full2) begin acc2 <= acc2 + adc_data; cnt2 <= cnt2 + 1'b1; end
                            default: ;
                        endcase
                    end
                    if (full0 && full1 && full2) begin
                        adc_en <= 1'b0;       // adc_spi finishes its frame and stops
                        pch    <= 2'd0;
                        state  <= S_PRINT;
                    end
                end

                S_PRINT: begin
                    fmt_start <= 1'b1;        // line_fmt copies the fields on this pulse
                    state     <= S_WAIT;
                end

                S_WAIT: if (fmt_done) begin
                    if (pch == 2'd2)
                        state <= S_IDLE;
                    else begin
                        pch   <= pch + 2'd1;
                        state <= S_PRINT;
                    end
                end
            endcase
        end
    end

endmodule
