// ============================================================================
// adc_avg.v - average 2^NAVG_LOG2 ADC samples on each of channels 0-2
//
// On `start`, runs adc_spi over channels 0, 1, 2 until every channel has
// 2^NAVG_LOG2 samples, then stops the ADC and pulses `done`. The outputs are
// the per-channel SUMS (not divided), so no precision is thrown away:
// with 16 samples, sum = 16 x average code, 0 .. 65520.
// ============================================================================
module adc_avg #(
    parameter NAVG_LOG2 = 4                  // 16 samples per channel
)(
    input  wire                     clk,
    input  wire                     rst,
    input  wire                     start,   // one-cycle pulse

    output reg                      adc_en,
    output wire [2:0]               adc_last_ch,
    input  wire [11:0]              adc_data,
    input  wire [2:0]               adc_ch,
    input  wire                     adc_valid,

    output reg  [11+NAVG_LOG2:0]    sum0,
    output reg  [11+NAVG_LOG2:0]    sum1,
    output reg  [11+NAVG_LOG2:0]    sum2,
    output reg                      done     // one-cycle pulse, sums valid
);

    reg [NAVG_LOG2:0] c0, c1, c2;            // samples so far; top bit set = full
    reg               run;

    wire full0 = c0[NAVG_LOG2];
    wire full1 = c1[NAVG_LOG2];
    wire full2 = c2[NAVG_LOG2];

    assign adc_last_ch = 3'd2;

    always @(posedge clk) begin
        done <= 1'b0;
        if (rst) begin
            run <= 1'b0; adc_en <= 1'b0;
            sum0 <= 0; sum1 <= 0; sum2 <= 0;
            c0 <= 0; c1 <= 0; c2 <= 0;
        end else if (start) begin
            sum0 <= 0; sum1 <= 0; sum2 <= 0;
            c0 <= 0; c1 <= 0; c2 <= 0;
            run <= 1'b1; adc_en <= 1'b1;
        end else if (run) begin
            if (adc_valid) begin
                case (adc_ch)
                    3'd0: if (!full0) begin sum0 <= sum0 + adc_data; c0 <= c0 + 1'b1; end
                    3'd1: if (!full1) begin sum1 <= sum1 + adc_data; c1 <= c1 + 1'b1; end
                    3'd2: if (!full2) begin sum2 <= sum2 + adc_data; c2 <= c2 + 1'b1; end
                    default: ;
                endcase
            end
            if (full0 && full1 && full2) begin
                run <= 1'b0; adc_en <= 1'b0; done <= 1'b1;
            end
        end
    end

endmodule
