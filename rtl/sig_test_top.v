// ============================================================================
// sig_test_top.v - Checkpoint 3 bring-up: DDS sine on the delta-sigma DAC
//
//   SIG_DAC  JP1 pin 6 (GPIO_0[3]) -> 1k/1nF -> 470R/4.7nF -> DAC node
//   SW[1:0]  frequency: 0 = 1 kHz, 1 = 100 Hz, 2 = 10 kHz, 3 = 20 kHz
//   LED[1:0] show SW[1:0]; LED[7] 1 Hz heartbeat
//
// Use it for the scope FFT of the generator output (Checkpoint 3 item 3).
// The full analyzer top replaces it later; the DAC pin stays the same.
// ============================================================================
module sig_test_top #(
    parameter [14:0] AMP = 15'd19661          // 0.6 of full scale, ~0.98 V peak
)(
    input  wire       CLOCK_50,
    input  wire [3:0] SW,
    output wire [7:0] LED,
    output wire       SIG_DAC
);
    reg [3:0] por = 4'd0;
    always @(posedge CLOCK_50) if (!por[3]) por <= por + 4'd1;
    wire rst = ~por[3];

    // switch synchroniser
    reg [1:0] sw_m, sw_s;
    always @(posedge CLOCK_50) begin sw_m <= SW[1:0]; sw_s <= sw_m; end

    // ftw = round(f * 2^32 / 50e6)
    reg [31:0] ftw;
    always @(posedge CLOCK_50) begin
        case (sw_s)
            2'd0: ftw <= 32'd85899;     //  1 kHz  (999.996 Hz)
            2'd1: ftw <= 32'd8590;      // 100 Hz
            2'd2: ftw <= 32'd858993;    // 10 kHz
            2'd3: ftw <= 32'd1717987;   // 20 kHz
        endcase
    end

    sig_gen u_gen (
        .clk(CLOCK_50), .rst(rst), .clr(1'b0), .ftw(ftw), .amp(AMP),
        .phase(), .wrap(), .dac_out(SIG_DAC),
        .ref_addr(12'd0), .ref_q()
    );

    wire alive;
    blink #(.CLK_HZ(50_000_000), .BLINK_HZ(1)) u_alive (.clk(CLOCK_50), .rst(rst), .led(alive));

    assign LED = {alive, 5'b00000, sw_s};
endmodule
