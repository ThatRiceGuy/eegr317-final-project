// ============================================================================
// iv_fit.v - least-squares square-law fit of the stored IV points
//
//   sqrt(ID) = m * VGS + b        Vt = -b / m        Kn = 2 m^2
//   (from ID = Kn/2 * (VGS - Vt)^2)
//
// Points used: saturated  (VDS > VGS - Vt),
//              not subthreshold (ID >= IMIN_UA, Set C min fit current),
//              not above I_max  (ID <= IMAX_UA).
// Saturation needs Vt, and Vt comes from the fit, so the fit runs twice:
//   pass 1 selects with the provisional Vt, pass 2 with the pass-1 Vt.
//
// Fixed point (all integers):
//   x = VGS in mV (12 bits),  y = isqrt(ID_uA << 16) = sqrt(ID_uA) * 256
//   n, Sx = sum x, Sy = sum y, Sxy = sum x*y, Sxx = sum x^2
//   Dxx = n*Sxx - Sx^2,  Dxy = n*Sxy - Sx*Sy
//   mq  = (Dxy << 16) / Dxx            slope: y-units per mV, times 2^16
//   Vt  = (mq*Sx - Sy*2^16) / (n*mq)   mV, rounded
//   Kn  = 2e6 * (mq / 2^24)^2          uA/V^2  (mq/2^24 = slope in sqrt(uA)/mV)
//       = ((mq*mq >> 20) * 2,000,000 + 2^27) >> 28
// One shared sequential divider; the square root is sequential too.
//
// Point memory is outside (in iv_sweep) with a one-clock read:
// rd_addr is set, and rd_* are valid two clocks later.
// ============================================================================
module iv_fit #(
    parameter integer IMIN_UA = 500,       // Set C: minimum fit current 0.5 mA
    parameter integer IMAX_UA = 30000      // Set C: I_max 30 mA
)(
    input  wire               clk,
    input  wire               rst,
    input  wire               start,       // one-cycle pulse
    input  wire [6:0]         npts,        // points stored, 1..64
    input  wire signed [15:0] vt_prov,     // provisional Vt, mV

    output reg  [5:0]         rd_addr,
    input  wire signed [15:0] rd_vgs,      // mV
    input  wire [23:0]        rd_id,       // uA
    input  wire signed [15:0] rd_vds,      // mV

    output reg  signed [15:0] vt_mv,
    output reg  [23:0]        kn_uav2,
    output reg  [6:0]         nfit,        // points used in the final fit
    output reg                ok,          // fit valid (>= 2 points, positive slope)
    output reg                done
);

    localparam [4:0] S_IDLE = 5'd0,  S_CLR  = 5'd1,  S_RD1  = 5'd2,  S_RD2  = 5'd3,
                     S_SQ   = 5'd4,  S_NEXT = 5'd5,  S_D1   = 5'd6,  S_D2   = 5'd7,
                     S_D3   = 5'd8,  S_V1   = 5'd9,  S_V2   = 5'd10, S_V3   = 5'd11,
                     S_K1   = 5'd12, S_K2   = 5'd13, S_END  = 5'd14, S_FAIL = 5'd15;

    reg [4:0]          state;
    reg                pass;               // 0 = provisional Vt, 1 = refit
    reg signed [15:0]  vt_use;
    reg [6:0]          i;

    // sums
    reg [6:0]          n;
    reg [17:0]         sx;                 // <= 64 * 4095
    reg [21:0]         sy;                 // <= 64 * 65535
    reg [35:0]         sxy;
    reg [29:0]         sxx;
    reg [11:0]         xcur;

    // derived
    reg signed [43:0]  dxy;
    reg signed [38:0]  dxx;
    reg [31:0]         mq;
    reg signed [43:0]  vnum;
    reg [31:0]         vden;
    reg [63:0]         mq2;

    // products, sized explicitly (a product inside a concatenation would be
    // cut to the width of its widest operand)
    wire [36:0] nsxx  = n * sxx;
    wire [35:0] sx2   = sx * sx;
    wire [42:0] nsxy  = n * sxy;
    wire [39:0] sxsy  = sx * sy;
    wire [49:0] mqsx  = mq * sx;

    // ---------------- square root ----------------
    reg         sq_start;
    reg  [31:0] sq_x;
    wire [15:0] sq_r;
    wire        sq_done;
    isqrt #(.W(32)) u_sqrt (.clk(clk), .rst(rst), .start(sq_start), .x(sq_x),
                            .r(sq_r), .done(sq_done), .busy());

    // ---------------- divider (shared) ----------------
    reg         dv_start;
    reg  [59:0] dv_num;
    reg  [39:0] dv_den;
    wire [59:0] dv_q;
    wire        dv_done;
    udiv #(.WN(60), .WD(40)) u_div (.clk(clk), .rst(rst), .start(dv_start),
                                    .num(dv_num), .den(dv_den), .q(dv_q),
                                    .done(dv_done), .busy());

    // selection for the point being read
    wire signed [16:0] vov  = rd_vgs - vt_use;                 // VGS - Vt
    wire               sel  = (rd_id >= IMIN_UA) && (rd_id <= IMAX_UA) &&
                              (rd_vgs > 0) && (rd_vds > vov);

    always @(posedge clk) begin
        done     <= 1'b0;
        sq_start <= 1'b0;
        dv_start <= 1'b0;
        if (rst) begin
            state <= S_IDLE; pass <= 1'b0; vt_use <= 0; i <= 0; rd_addr <= 0;
            n <= 0; sx <= 0; sy <= 0; sxy <= 0; sxx <= 0; xcur <= 0;
            dxy <= 0; dxx <= 0; mq <= 0; vnum <= 0; vden <= 0; mq2 <= 0;
            sq_x <= 0; dv_num <= 0; dv_den <= 0;
            vt_mv <= 0; kn_uav2 <= 0; nfit <= 0; ok <= 1'b0;
        end else begin
            case (state)
                S_IDLE: if (start) begin
                    pass   <= 1'b0;
                    vt_use <= vt_prov;
                    state  <= S_CLR;
                end

                // ---- accumulate the sums over the stored points ----
                S_CLR: begin
                    n <= 0; sx <= 0; sy <= 0; sxy <= 0; sxx <= 0;
                    i <= 0; rd_addr <= 6'd0;
                    state <= S_RD1;
                end
                S_RD1: state <= S_RD2;                          // memory read in flight
                S_RD2: begin
                    if (sel) begin
                        xcur     <= rd_vgs[11:0];
                        sq_x     <= {rd_id[15:0], 16'd0};       // ID <= 30000 fits 16 bits
                        sq_start <= 1'b1;
                        state    <= S_SQ;
                    end else
                        state <= S_NEXT;
                end
                S_SQ: if (sq_done) begin
                    n     <= n + 1'b1;
                    sx    <= sx  + xcur;
                    sy    <= sy  + sq_r;
                    sxy   <= sxy + xcur * sq_r;
                    sxx   <= sxx + xcur * xcur;
                    state <= S_NEXT;
                end
                S_NEXT: begin
                    if (i == npts - 1)
                        state <= S_D1;
                    else begin
                        i       <= i + 1'b1;
                        rd_addr <= i + 1'b1;
                        state   <= S_RD1;
                    end
                end

                // ---- slope ----
                S_D1: begin
                    dxx   <= $signed({2'b00, nsxx}) - $signed({3'b000, sx2});
                    dxy   <= $signed({1'b0, nsxy}) - $signed({4'b0000, sxsy});
                    state <= S_D2;
                end
                S_D2: begin
                    if (n < 2 || dxx <= 0 || dxy <= 0)
                        state <= S_FAIL;
                    else begin
                        dv_num   <= {dxy[42:0], 16'd0};          // Dxy << 16
                        dv_den   <= {1'b0, dxx[38:0]};               // Dxx > 0 here
                        dv_start <= 1'b1;
                        state    <= S_D3;
                    end
                end
                S_D3: if (dv_done) begin
                    mq    <= dv_q[31:0];
                    state <= S_V1;
                end

                // ---- threshold ----
                S_V1: begin
                    vnum  <= $signed({1'b0, mqsx[42:0]}) - $signed({6'd0, sy, 16'd0});
                    vden  <= mq * n;
                    state <= S_V2;
                end
                S_V2: begin
                    if (vnum <= 0 || vden == 0)
                        state <= S_FAIL;
                    else begin
                        dv_num   <= vnum[42:0] + (vden >> 1);   // rounded
                        dv_den   <= vden;
                        dv_start <= 1'b1;
                        state    <= S_V3;
                    end
                end
                S_V3: if (dv_done) begin
                    vt_mv <= dv_q[15:0];
                    state <= S_K1;
                end

                // ---- Kn ----
                S_K1: begin
                    mq2   <= mq * mq;
                    state <= S_K2;
                end
                S_K2: begin
                    kn_uav2 <= ((mq2 >> 20) * 32'd2000000 + 48'd134217728) >> 28;
                    nfit    <= n;
                    if (pass == 1'b0) begin
                        pass   <= 1'b1;
                        vt_use <= vt_mv;            // refit with the pass-1 Vt
                        state  <= S_CLR;
                    end else
                        state <= S_END;
                end

                S_END: begin
                    ok    <= 1'b1;
                    done  <= 1'b1;
                    state <= S_IDLE;
                end
                S_FAIL: begin
                    ok      <= 1'b0;
                    vt_mv   <= 0;
                    kn_uav2 <= 0;
                    nfit    <= n;
                    done    <= 1'b1;
                    state   <= S_IDLE;
                end
                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
