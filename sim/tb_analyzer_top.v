`timescale 1ns/1ps
// ============================================================================
// tb_analyzer_top.v - system test of analyzer_top.v in 1 kHz repeat mode
//
// The ADC model's channel inputs follow the DUT's own DDS phase every clock:
//   IN0 = 2048 + A0 sin(th)                    (DAC node, attenuator input)
//   IN1 = 2054 + A1 sin(th + PHI)              (amplifier output, level shifted)
//   A1  = A0 * G / 101.0                        (attenuator 470k / 4.7k)
// so the FPGA should print BODE,1000,<G*1000>,<PHI*10>.
// Checks: two BODE lines, f = 1000, gain within 0.5 %, phase within 0.3 deg,
// LED[4] (repeat mode) lit, no ADC timing violations, and the lines stop
// after SW0 goes low (no DONE in repeat mode).
// Run from sim/:  vsim -c -do run_tb_analyzer_top.do
// ============================================================================
module tb_analyzer_top;
    localparam real PI   = 3.14159265358979323846;
    localparam real A0   = 1225.0;
    localparam real G    = 7.81;
    localparam real PHI  = 175.0;              // deg
    localparam integer BAUD = 2_500_000;
    localparam integer CPB  = 20;

    reg        clk = 1'b0;
    reg  [1:0] key = 2'b11;
    reg  [3:0] sw  = 4'b0000;
    wire [7:0] led;
    wire       cs_n, saddr, sclk, sdat, txd, gate_pwm, sig_dac;

    always #10 clk = ~clk;

    analyzer_top #(
        .RA1_OHM(470000), .RA2_OHM(4700),          // ratio 101.0, same as the model below
        .NMIN(1024), .B_SETTLE(2000), .SPOT_GAP(20000),
        .DB_N(4), .BAUD(BAUD), .ROM_FILE("../rtl/sine_rom.hex")
    ) dut (
        .CLOCK_50(clk), .KEY(key), .SW(sw), .LED(led),
        .ADC_CS_N(cs_n), .ADC_SADDR(saddr), .ADC_SCLK(sclk), .ADC_SDAT(sdat),
        .UART_TXD(txd), .GATE_PWM(gate_pwm), .SIG_DAC(sig_dac)
    );

    adc128s022_model adc (.cs_n(cs_n), .sclk(sclk), .din(saddr), .dout(sdat));

    // ---------------- "analog" inputs follow the DDS phase ----------------
    real th, a1;
    initial begin
        adc.use_fixed = 1'b1;
        adc.fixed_code[2] = 12'd3730; adc.fixed_code[3] = 12'd0;
        a1 = A0 * G / 101.0;
    end
    always @(posedge clk) begin
        th = 2.0 * PI * $itor(dut.phase) / 4294967296.0;
        adc.fixed_code[0] = $rtoi(2048.0 + A0 * $sin(th) + 0.5);
        adc.fixed_code[1] = $rtoi(2054.0 + a1 * $sin(th + PHI * PI / 180.0) + 0.5);
    end

    // ---------------- UART receiver ----------------
    reg  [7:0] lb [0:63];
    integer    ln;

    task rx_byte;
        output [7:0] b;
        integer i;
        begin
            @(negedge txd);
            repeat (CPB / 2) @(posedge clk);
            for (i = 0; i < 8; i = i + 1) begin
                repeat (CPB) @(posedge clk);
                b[i] = txd;
            end
            repeat (CPB) @(posedge clk);
        end
    endtask

    task rx_line;
        reg [7:0] b;
        begin
            ln = 0; b = 8'h00;
            while (b != 8'h0A && ln < 63) begin
                rx_byte(b);
                lb[ln] = b;
                ln = ln + 1;
            end
        end
    endtask

    function integer field;
        input integer f;
        integer i, k, v, neg;
        begin
            k = 0; v = 0; neg = 0;
            for (i = 0; i < ln; i = i + 1) begin
                if (lb[i] == ",") k = k + 1;
                else if (k == f) begin
                    if (lb[i] == "-") neg = 1;
                    else if (lb[i] >= "0" && lb[i] <= "9") v = v * 10 + (lb[i] - "0");
                end
            end
            field = neg ? -v : v;
        end
    endfunction

    task show_line;
        integer i;
        begin
            for (i = 0; i < ln - 2; i = i + 1) $write("%c", lb[i]);
        end
    endtask

    // ---------------- test ----------------
    integer errors = 0, k, g, p, dp, eg, ep;
    initial begin
        eg = $rtoi(G * 1000.0 + 0.5);
        ep = $rtoi(PHI * 10.0 + 0.5);
        repeat (50) @(posedge clk);
        sw[0] = 1'b1;                                   // 1 kHz repeat mode
        for (k = 0; k < 2; k = k + 1) begin
            rx_line;
            $write("  "); show_line;
            if (lb[0] != "B" || lb[1] != "O" || lb[2] != "D" || lb[3] != "E") begin
                $display("   ERROR: not a BODE line"); errors = errors + 1;
            end else begin
                g = field(2); p = field(3);
                dp = p - ep; if (dp < 0) dp = -dp;
                if (field(1) != 1000) begin $display("   ERROR: f"); errors = errors + 1; end
                else if ((g - eg) * 200 > eg || (eg - g) * 200 > eg) begin
                    $display("   ERROR: gain, expected %0d", eg); errors = errors + 1;
                end else if (dp > 3) begin
                    $display("   ERROR: phase, expected %0d", ep); errors = errors + 1;
                end else
                    $display("   ok (expected gain %0d, phase %0d)", eg, ep);
            end
        end
        if (led[4] !== 1'b1) begin $display("ERROR: LED[4] (repeat mode) not lit"); errors = errors + 1; end
        sw[0] = 1'b0;
        // the line in progress may still finish; after that the sequencer must go idle
        repeat (3_000_000) @(posedge clk);
        if (led[3] !== 1'b0) begin $display("ERROR: Bode still busy after SW0 off"); errors = errors + 1; end
        if (dut.gate_level !== 8'd0) begin $display("ERROR: gate PWM not at 0"); errors = errors + 1; end
        if (adc.errors != 0) begin
            $display("ERROR: ADC model reported %0d timing violation(s)", adc.errors); errors = errors + 1;
        end
        if (errors == 0) $display("PASS tb_analyzer_top");
        else             $display("FAIL tb_analyzer_top: %0d error(s)", errors);
        $finish;
    end

    initial begin
        #400_000_000;                                   // 400 ms of simulated time
        $display("FAIL tb_analyzer_top: timeout");
        $finish;
    end
endmodule
