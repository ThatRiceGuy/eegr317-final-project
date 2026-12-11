// ============================================================================
// sig_gen.v - DDS sine generator driving the delta-sigma DAC
//
//   dac_code = 32768 + (sin * amp) >>> 15        (16-bit unsigned)
//   amp = 19661 (0.6 of full scale) -> about 0.98 V peak around 1.64 V
//   after the reconstruction filter.
//
//   phase/wrap come straight from the accumulator; the DFT latches phase
//   at each ADC sample instant. ROM port B is passed out for the DFT's
//   sin/cos reference so one table serves both.
//   Latency from phase to dac_out: 4 clocks (80 ns), identical for every
//   frequency and common to both ADC channels, so it cancels in the ratio.
// ============================================================================
module sig_gen #(
    parameter ROM_FILE = "rtl/sine_rom.hex"
)(
    input  wire               clk,
    input  wire               rst,
    input  wire               clr,        // restart phase at 0
    input  wire [31:0]        ftw,
    input  wire [14:0]        amp,        // 0 .. 32767
    output wire [31:0]        phase,
    output wire               wrap,
    output wire               dac_out,    // to the RC filter pin
    // DFT reference port
    input  wire [11:0]        ref_addr,
    output wire signed [15:0] ref_q
);
    dds u_dds (.clk(clk), .rst(rst), .clr(clr), .ftw(ftw), .phase(phase), .wrap(wrap));

    wire signed [15:0] s;
    sine_rom #(.ROM_FILE(ROM_FILE)) u_rom (
        .clk(clk),
        .addr_a(phase[31:20]), .q_a(s),
        .addr_b(ref_addr),     .q_b(ref_q)
    );

    reg signed [31:0] prod;
    reg        [15:0] code;
    always @(posedge clk) begin
        if (rst) begin
            prod <= 32'sd0;
            code <= 16'd32768;
        end else begin
            prod <= s * $signed({1'b0, amp});
            code <= 16'd32768 + prod[30:15];       // prod >>> 15, |value| < 32768
        end
    end

    dsm_dac u_dac (.clk(clk), .rst(rst), .din(code), .dout(dac_out));
endmodule
