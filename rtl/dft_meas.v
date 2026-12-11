// ============================================================================
// dft_meas.v - single-bin DFT of ADC channels 0 and 1 against the DDS phase
//
// For every ADC sample x (channel 0 or 1) taken at DDS phase th:
//     S_ch += (x - 2048) * sin(th)        C_ch += (x - 2048) * cos(th)
// th is the DDS phase latched at that sample's own hold instant (sample_stb),
// so the two channels can be sampled at different moments and each still
// gets the right reference: no inter-channel skew correction is needed.
// For x = A sin(th + phi):  S = N A/2 cos(phi),  C = N A/2 sin(phi)
//   -> phi = atan2(C, S), amplitude proportional to sqrt(S^2 + C^2).
//
// Window: starts at a DDS wrap (start of a signal cycle) after `start`, and
// stops at the first wrap at which both channels have at least `nmin`
// samples, so it always spans a whole number of signal cycles.
// sin/cos come from the shared sine ROM's port B (sin at addr, cos at
// addr + 1024), read one after the other.
//
// Widths: |x-2048| <= 2048, |sin| <= 32767 -> product < 2^27; N < 2^16
//   -> |S|, |C| < 2^43. AW = 48 leaves margin.
// ============================================================================
module dft_meas #(
    parameter AW = 48
)(
    input  wire                 clk,
    input  wire                 rst,
    input  wire                 start,        // one-cycle pulse: measure from the next wrap
    input  wire [15:0]          nmin,         // minimum samples per channel
    // DDS
    input  wire [31:0]          phase,
    input  wire                 wrap,
    // ADC (adc_spi)
    input  wire                 sample_stb,
    input  wire [2:0]           sample_ch,
    input  wire                 data_valid,
    input  wire [11:0]          data,
    input  wire [2:0]           data_ch,
    // sine ROM port B
    output reg  [11:0]          ref_addr,
    input  wire signed [15:0]   ref_q,
    // results, valid when done pulses
    output reg  signed [AW-1:0] s0, c0, s1, c1,
    output reg  [15:0]          n0, n1,
    output reg                  done,
    output wire                 busy
);
    localparam [1:0] IDLE = 2'd0, ARM = 2'd1, RUN = 2'd2, DRAIN = 2'd3;
    reg [1:0] state;

    // sample bookkeeping: the hold instant decides whether a sample counts
    reg        take;          // the frame in flight belongs to the window
    reg [31:0] ph_l;          // DDS phase at its hold instant

    // multiply-accumulate sequencer
    localparam [2:0] M_IDLE = 3'd0, M_ADDR_C = 3'd1, M_GET_S = 3'd2,
                     M_GET_C = 3'd3, M_MUL = 3'd4, M_ACC = 3'd5;
    reg [2:0]          m;
    reg signed [12:0]  jx;            // x - 2048
    reg                jch;
    reg signed [15:0]  rs, rc;
    reg signed [28:0]  ps, pc;

    assign busy = (state != IDLE);

    always @(posedge clk) begin
        done <= 1'b0;
        if (rst) begin
            state <= IDLE; take <= 1'b0; ph_l <= 32'd0; m <= M_IDLE;
            ref_addr <= 12'd0; jx <= 13'sd0; jch <= 1'b0;
            rs <= 16'sd0; rc <= 16'sd0; ps <= 29'sd0; pc <= 29'sd0;
            s0 <= 0; c0 <= 0; s1 <= 0; c1 <= 0; n0 <= 16'd0; n1 <= 16'd0;
        end else begin
            // ---------------- window control ----------------
            case (state)
                IDLE:  if (start) state <= ARM;
                ARM:   if (wrap) begin
                           s0 <= 0; c0 <= 0; s1 <= 0; c1 <= 0;
                           n0 <= 16'd0; n1 <= 16'd0;
                           state <= RUN;
                       end
                RUN:   if (wrap && n0 >= nmin && n1 >= nmin) state <= DRAIN;
                DRAIN: if (!take && m == M_IDLE) begin
                           state <= IDLE;
                           done  <= 1'b1;
                       end
            endcase

            // ---------------- hold instant: latch phase, decide ----------------
            if (sample_stb) begin
                ph_l <= phase;
                take <= (state == RUN) && (sample_ch <= 3'd1);
            end

            // ---------------- conversion result: run one MAC ----------------
            if (data_valid && take) begin
                take     <= 1'b0;
                jx       <= $signed({1'b0, data}) - 13'sd2048;
                jch      <= data_ch[0];
                ref_addr <= ph_l[31:20];                 // sin(th)
                m        <= M_ADDR_C;
            end else begin
                case (m)
                    M_ADDR_C: begin ref_addr <= ref_addr + 12'd1024; m <= M_GET_S; end  // cos(th)
                    M_GET_S:  begin rs <= ref_q; m <= M_GET_C; end
                    M_GET_C:  begin rc <= ref_q; m <= M_MUL;   end
                    M_MUL:    begin ps <= jx * rs; pc <= jx * rc; m <= M_ACC; end
                    M_ACC: begin
                        if (jch == 1'b0) begin
                            s0 <= s0 + ps; c0 <= c0 + pc;
                            if (n0 != 16'hFFFF) n0 <= n0 + 16'd1;
                        end else begin
                            s1 <= s1 + ps; c1 <= c1 + pc;
                            if (n1 != 16'hFFFF) n1 <= n1 + 16'd1;
                        end
                        m <= M_IDLE;
                    end
                    default: m <= M_IDLE;
                endcase
            end
        end
    end
endmodule
