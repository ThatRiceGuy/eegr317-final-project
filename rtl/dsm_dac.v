// ============================================================================
// dsm_dac.v - first-order delta-sigma DAC, 16-bit unsigned input, 1-bit output
//
//   The output bit is the carry of a 16-bit accumulator, so its average
//   duty cycle is din / 65536. Clocked at 50 MHz, the quantisation noise is
//   pushed far above the audio band and a 2-pole RC filter removes it.
//   In-band (20 kHz) noise for a 3.29 V swing: about 39 uV rms.
// ============================================================================
module dsm_dac (
    input  wire        clk,
    input  wire        rst,
    input  wire [15:0] din,
    output reg         dout
);
    reg [15:0] acc;

    always @(posedge clk) begin
        if (rst) begin
            acc  <= 16'd0;
            dout <= 1'b0;
        end else begin
            {dout, acc} <= {1'b0, acc} + {1'b0, din};
        end
    end
endmodule
