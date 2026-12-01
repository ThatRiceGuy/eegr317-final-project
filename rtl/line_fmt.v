// ============================================================================
// line_fmt.v - builds one ASCII record line and streams it to uart_tx
//
//   <tag>[,<f0>[,<f1>[,<f2>]]]\r\n
//
// Examples:  IV,2203,1029,1    FIT,2079,111550    BODE,10,613,-547    DONE
//
// Fields are signed W-bit integers printed in decimal with no leading zeros
// and a '-' when negative. W = 24 covers -8,388,608 .. 8,388,607, which holds
// every value in the protocol (Kn in uA/V^2 is the largest, ~10^5).
//
// Interface
//   start   one-cycle pulse; tag, tag_len, nfields and f0..f2 are copied on
//           that edge, so they may change right after. Ignored while busy.
//   tag     up to 4 ASCII characters, first character in tag[31:24].
//           tag_len = 1..4 (0 is treated as 1).
//   nfields 0..3 numbers after the tag.
//   tx_*    valid/ready handshake straight into uart_tx: a byte moves on the
//           clock edge where tx_valid && tx_ready. tx_valid and tx_data stay
//           put until the byte is taken.
//   done    one-cycle pulse after '\n' is taken.
//
// Decimal conversion is sequential double dabble (slide 18), one bit per
// clock: W clocks per field, which is nothing next to the 86.8 us the UART
// needs for each byte. Then leading zeros are skipped, one digit per clock.
// ============================================================================
module line_fmt #(
    parameter W = 24                   // field width in bits (signed), <= 26
)(
    input  wire                clk,
    input  wire                rst,        // synchronous, active high
    input  wire                start,
    input  wire [31:0]         tag,
    input  wire [2:0]          tag_len,
    input  wire [1:0]          nfields,
    input  wire signed [W-1:0] f0,
    input  wire signed [W-1:0] f1,
    input  wire signed [W-1:0] f2,
    output reg  [7:0]          tx_data,
    output reg                 tx_valid,
    input  wire                tx_ready,
    output wire                busy,
    output reg                 done
);

    localparam integer ND = 8;                 // BCD digits: 8 covers 2^26
    localparam integer CW = $clog2(W);         // conversion counter, 0 .. W-1

    localparam [3:0] S_IDLE  = 4'd0,
                     S_TAG   = 4'd1,   // send tag characters
                     S_COMMA = 4'd2,   // send ','
                     S_CONV  = 4'd3,   // binary -> BCD, W clocks
                     S_SIGN  = 4'd4,   // send '-'
                     S_SKIP  = 4'd5,   // skip leading zero digits
                     S_DIGIT = 4'd6,   // send digits, most significant first
                     S_CR    = 4'd7,
                     S_LF    = 4'd8;

    reg [3:0]          state;
    reg [31:0]         tag_r;
    reg [2:0]          len_r;
    reg [1:0]          nf_r;
    reg signed [W-1:0] f0_r, f1_r, f2_r;
    reg [1:0]          idx;            // tag character being sent
    reg [1:0]          fi;             // field being sent
    reg [W-1:0]        mag;            // |field|, shifted out MSB first
    reg                neg;
    reg [4*ND-1:0]     bcd;            // ND decimal digits, digit 0 in [3:0]
    reg [CW-1:0]       cnt;
    reg [2:0]          dig;            // digit being sent, ND-1 .. 0

    // ---------------- field select ----------------
    reg signed [W-1:0] fsel;
    always @(*) begin
        case (fi)
            2'd0:    fsel = f0_r;
            2'd1:    fsel = f1_r;
            default: fsel = f2_r;
        endcase
    end

    // ---------------- double dabble: add 3 to every digit >= 5 ----------------
    function [4*ND-1:0] add3;
        input [4*ND-1:0] b;
        integer i;
        begin
            add3 = b;
            for (i = 0; i < ND; i = i + 1)
                if (b[4*i +: 4] >= 4'd5)
                    add3[4*i +: 4] = b[4*i +: 4] + 4'd3;
        end
    endfunction

    wire [4*ND-1:0] bcd_adj   = add3(bcd);
    wire [3:0]      cur_digit = bcd[4*dig +: 4];

    // ---------------- output byte (combinational from state) ----------------
    always @(*) begin
        tx_valid = 1'b1;
        tx_data  = 8'h00;
        case (state)
            S_TAG: begin
                case (idx)
                    2'd0:    tx_data = tag_r[31:24];
                    2'd1:    tx_data = tag_r[23:16];
                    2'd2:    tx_data = tag_r[15:8];
                    default: tx_data = tag_r[7:0];
                endcase
            end
            S_COMMA: tx_data = ",";
            S_SIGN:  tx_data = "-";
            S_DIGIT: tx_data = 8'h30 + {4'd0, cur_digit};   // '0' + digit
            S_CR:    tx_data = 8'h0D;
            S_LF:    tx_data = 8'h0A;
            default: tx_valid = 1'b0;                       // IDLE, CONV, SKIP
        endcase
    end

    wire taken = tx_valid && tx_ready;
    assign busy = (state != S_IDLE);

    // ---------------- sequencing ----------------
    always @(posedge clk) begin
        done <= 1'b0;
        if (rst) begin
            state <= S_IDLE;
            tag_r <= 32'd0;
            len_r <= 3'd1;
            nf_r  <= 2'd0;
            f0_r  <= {W{1'b0}};
            f1_r  <= {W{1'b0}};
            f2_r  <= {W{1'b0}};
            idx   <= 2'd0;
            fi    <= 2'd0;
            mag   <= {W{1'b0}};
            neg   <= 1'b0;
            bcd   <= {4*ND{1'b0}};
            cnt   <= {CW{1'b0}};
            dig   <= 3'd0;
        end else begin
            case (state)
                S_IDLE: if (start) begin
                    tag_r <= tag;
                    len_r <= (tag_len == 3'd0) ? 3'd1 : (tag_len > 3'd4) ? 3'd4 : tag_len;
                    nf_r  <= nfields;
                    f0_r  <= f0;
                    f1_r  <= f1;
                    f2_r  <= f2;
                    idx   <= 2'd0;
                    fi    <= 2'd0;
                    state <= S_TAG;
                end

                S_TAG: if (taken) begin
                    if ({1'b0, idx} == len_r - 3'd1)
                        state <= (nf_r != 2'd0) ? S_COMMA : S_CR;
                    else
                        idx <= idx + 2'd1;
                end

                S_COMMA: if (taken) begin
                    neg   <= fsel[W-1];
                    mag   <= fsel[W-1] ? -fsel : fsel;   // -(-2^(W-1)) reads as 2^(W-1) unsigned
                    bcd   <= {4*ND{1'b0}};
                    cnt   <= {CW{1'b0}};
                    state <= S_CONV;
                end

                S_CONV: begin
                    bcd <= {bcd_adj[4*ND-2:0], mag[W-1]};   // add 3, then shift in next bit
                    mag <= mag << 1;
                    cnt <= cnt + 1'b1;
                    if (cnt == W - 1) begin
                        dig   <= ND - 1;
                        state <= neg ? S_SIGN : S_SKIP;
                    end
                end

                S_SIGN: if (taken) state <= S_SKIP;

                S_SKIP: begin
                    if (dig != 3'd0 && cur_digit == 4'd0)
                        dig <= dig - 3'd1;               // leading zero: skip it
                    else
                        state <= S_DIGIT;                // always print at least digit 0
                end

                S_DIGIT: if (taken) begin
                    if (dig != 3'd0)
                        dig <= dig - 3'd1;
                    else if (fi == nf_r - 2'd1)
                        state <= S_CR;
                    else begin
                        fi    <= fi + 2'd1;
                        state <= S_COMMA;
                    end
                end

                S_CR: if (taken) state <= S_LF;

                S_LF: if (taken) begin
                    state <= S_IDLE;
                    done  <= 1'b1;
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
