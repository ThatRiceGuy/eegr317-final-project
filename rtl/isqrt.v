// ============================================================================
// isqrt.v - sequential integer square root, r = floor(sqrt(x))
//
// Digit-by-digit (binary "long division") method, one result bit per clock:
//   for each pair of input bits, MSB first:
//       rem   = rem * 4 + next two bits of x
//       trial = root * 4 + 1
//       if rem >= trial: rem -= trial, root = root * 2 + 1
//       else:                          root = root * 2
// W/2 clocks per root (16 for W = 32). Only shifts, compares and subtracts.
//
// In the fit, x = ID_uA << 16, so r = sqrt(ID_uA) * 256 (8 fraction bits).
// ============================================================================
module isqrt #(
    parameter W = 32                       // input width, even
)(
    input  wire             clk,
    input  wire             rst,
    input  wire             start,         // one-cycle pulse; x copied
    input  wire [W-1:0]     x,
    output reg  [W/2-1:0]   r,
    output reg              done,          // one-cycle pulse, r valid
    output wire             busy
);

    localparam integer H  = W / 2;
    localparam integer RW = H + 4;         // remainder width (rem < 2*root + 1, before the shift)
    localparam integer CW = $clog2(H + 1);

    reg [W-1:0]  xr;                       // input bits still to use, MSB first
    reg [RW-1:0] rem;
    reg [H-1:0]  root;
    reg [CW-1:0] n;                        // iterations left
    reg          run;

    wire [RW-1:0] rem_sh = {rem[RW-3:0], xr[W-1:W-2]};
    wire [RW-1:0] trial  = {{(RW-H-2){1'b0}}, root, 2'b01};
    wire          ge     = (rem_sh >= trial);

    assign busy = run;

    always @(posedge clk) begin
        done <= 1'b0;
        if (rst) begin
            run <= 1'b0; xr <= 0; rem <= 0; root <= 0; n <= 0; r <= 0;
        end else if (start && !run) begin
            run  <= 1'b1;
            xr   <= x;
            rem  <= 0;
            root <= 0;
            n    <= H;
        end else if (run) begin
            rem  <= ge ? (rem_sh - trial) : rem_sh;
            root <= {root[H-2:0], ge};
            xr   <= xr << 2;
            n    <= n - 1'b1;
            if (n == 1) begin
                run  <= 1'b0;
                done <= 1'b1;
                r    <= {root[H-2:0], ge};
            end
        end
    end

endmodule
