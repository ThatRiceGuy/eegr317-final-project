// ============================================================================
// bode_calc.v - gain and phase from the two channels' DFT sums
//
//   (m0, a0) = CORDIC(S0, C0)     (m1, a1) = CORDIC(S1, C1)
//   gain_x1000    = round( m1 * KATT / m0 )
//                   KATT = 1000 * (R_A1 + R_A2) / R_A2: channel 0 is the
//                   attenuator input, gain is referred to v_sig
//                   (the CORDIC gain K appears in m0 and m1 and cancels)
//   phase_deg_x10 = round( (a1 - a0) as signed 32-bit * 3600 / 2^32 )
//                   range -1800 .. +1799, i.e. (-180, +180] wrapped
// One CORDIC is shared (channel 0 then 1), then one udiv.
// About 140 clocks per point.
// ============================================================================
module bode_calc #(
    parameter AW   = 48,
    parameter KATT = 101000            // 1000 * 474.7k / 4.7k
)(
    input  wire                 clk,
    input  wire                 rst,
    input  wire                 start,
    input  wire signed [AW-1:0] s0, c0, s1, c1,
    output reg  signed [23:0]   gain_x1000,
    output reg  signed [23:0]   phase_x10,
    output reg                  done,
    output wire                 busy
);
    localparam integer W  = AW + 2;     // CORDIC width
    localparam integer WN = W + 22;     // m1 * KATT (KATT < 2^21) + rounding
    localparam [2:0] IDLE = 3'd0, C0W = 3'd2, C1 = 3'd3, C1W = 3'd4,
                     DIV = 3'd5, DIVW = 3'd6;
    reg [2:0] st;

    reg                 c_start;
    reg  signed [W-1:0] c_x, c_y;
    wire        [W-1:0] c_mag;
    wire        [31:0]  c_ang;
    wire                c_done;

    cordic_vec #(.W(W)) u_cordic (
        .clk(clk), .rst(rst), .start(c_start), .xin(c_x), .yin(c_y),
        .mag(c_mag), .ang(c_ang), .done(c_done), .busy()
    );

    reg [W-1:0]  m0, m1;
    reg [31:0]   a0;

    reg           d_start;
    reg  [WN-1:0] d_num;
    reg  [W-1:0]  d_den;
    wire [WN-1:0] d_q;
    wire          d_done;

    udiv #(.WN(WN), .WD(W)) u_div (
        .clk(clk), .rst(rst), .start(d_start), .num(d_num), .den(d_den),
        .q(d_q), .done(d_done), .busy()
    );

    // phase: (a1 - a0) signed * 3600, rounded, >> 32
    wire signed [31:0] dph  = $signed(c_ang - a0);
    wire signed [44:0] pmul = dph * 45'sd3600 + 45'sd2147483648;

    assign busy = (st != IDLE);

    always @(posedge clk) begin
        c_start <= 1'b0;
        d_start <= 1'b0;
        done    <= 1'b0;
        if (rst) begin
            st <= IDLE; c_x <= 0; c_y <= 0; m0 <= 0; m1 <= 0; a0 <= 32'd0;
            d_num <= 0; d_den <= 0; gain_x1000 <= 24'sd0; phase_x10 <= 24'sd0;
        end else begin
            case (st)
                IDLE: if (start) begin
                    c_x <= s0; c_y <= c0; c_start <= 1'b1; st <= C0W;
                end
                C0W: if (c_done) begin
                    m0 <= c_mag; a0 <= c_ang;
                    c_x <= s1; c_y <= c1; st <= C1;
                end
                C1: begin c_start <= 1'b1; st <= C1W; end
                C1W: if (c_done) begin
                    m1 <= c_mag;
                    phase_x10 <= $signed(pmul[44:32]);      // sign-extended into 24 bits
                    st <= DIV;
                end
                DIV: begin
                    d_num   <= m1 * KATT + (m0 >> 1);
                    d_den   <= m0;
                    d_start <= 1'b1;
                    st      <= DIVW;
                end
                DIVW: if (d_done) begin
                    if (m0 == 0 || d_q > 24'd8388607) gain_x1000 <= 24'sd8388607;
                    else                              gain_x1000 <= d_q[23:0];
                    done <= 1'b1;
                    st   <= IDLE;
                end
                default: st <= IDLE;
            endcase
        end
    end
endmodule
