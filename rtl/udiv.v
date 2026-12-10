// ============================================================================
// udiv.v - sequential unsigned divider, q = floor(num / den)
//
// Restoring long division, one quotient bit per clock (WN clocks):
//   rem = rem * 2 + next bit of num (MSB first)
//   if rem >= den: rem -= den, quotient bit = 1
// den = 0 gives q = all ones (the caller checks for it).
// ============================================================================
module udiv #(
    parameter WN = 60,                     // numerator / quotient width
    parameter WD = 40                      // denominator width
)(
    input  wire          clk,
    input  wire          rst,
    input  wire          start,            // one-cycle pulse; num, den copied
    input  wire [WN-1:0] num,
    input  wire [WD-1:0] den,
    output reg  [WN-1:0] q,
    output reg           done,             // one-cycle pulse, q valid
    output wire          busy
);

    localparam integer CW = $clog2(WN + 1);

    reg [WN-1:0] nr;                       // numerator bits still to use
    reg [WD:0]   rem;                      // one extra bit for the shift
    reg [WD-1:0] dr;
    reg [WN-1:0] qr;
    reg [CW-1:0] n;
    reg          run;

    wire [WD:0] rem_sh = {rem[WD-1:0], nr[WN-1]};
    wire        ge     = (rem_sh >= {1'b0, dr});

    assign busy = run;

    always @(posedge clk) begin
        done <= 1'b0;
        if (rst) begin
            run <= 1'b0; nr <= 0; rem <= 0; dr <= 0; qr <= 0; n <= 0; q <= 0;
        end else if (start && !run) begin
            run <= 1'b1;
            nr  <= num;
            dr  <= den;
            rem <= 0;
            qr  <= 0;
            n   <= WN;
        end else if (run) begin
            rem <= ge ? (rem_sh - {1'b0, dr}) : rem_sh;
            qr  <= {qr[WN-2:0], ge};
            nr  <= nr << 1;
            n   <= n - 1'b1;
            if (n == 1) begin
                run  <= 1'b0;
                done <= 1'b1;
                q    <= {qr[WN-2:0], ge};
            end
        end
    end

endmodule
