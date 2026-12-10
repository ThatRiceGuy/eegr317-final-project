// ============================================================================
// tb_curve_top.v - system test of curve_top.v (Phase 1 curve tracer)
//
// A model of the breadboard fixture drives the ADC model:
//   VG = level/256 * 3.29 V (settled gate filter)
//   MOSFET: square law, Kn = 0.1 A/V^2, Vt = 1.45 V, with triode region
//   5 V -> R_D 100 -> drain;  source -> R_sense 22 -> GND
//   VD -> 10k/15k divider -> IN2  (divider current through R_D included)
// The operating point at each gate level is solved by bisection here, in
// real numbers, independently of the FPGA's fixed-point math.
//
// Checks on every IV line:
//   1. gate levels go 0, 4, 8, ... in order
//   2. VGS within 3 mV of the fixture's true VGS (gate-to-ground is not VGS)
//   3. ID within 60 uA + 0.5% of the true ID
//   4. sat flag = !(VDS <= VGS - Vt) with the FPGA's provisional Vt
//      (skipped within 15 mV of the boundary)
// And for the sweep:
//   5. it continues while ID <= I_max and stops on the first point above it
//   6. at least 32 points, then exactly "DONE"
//   7. the gate is back at 0 after the sweep
//   8. no ADC datasheet timing violations
//
// Run from the sim folder in Questa:  vsim -c -do run_tb_curve_top.do
// ============================================================================
`timescale 1ns/1ps
module tb_curve_top;

    // ---------------- fixture (the "real" circuit) ----------------
    localparam real VCC  = 3290.0;     // mV: PWM high level and ADC full scale
    localparam real V5   = 5000.0;     // mV
    localparam real RD   = 100.0;      // ohm
    localparam real RS   = 22.0;
    localparam real RDIV = 25000.0;    // 10k + 15k
    localparam real KDIV = 0.6;        // 15k / 25k
    localparam real KN   = 1.0e-4;     // mA/mV^2  (= 0.1 A/V^2)
    localparam real VT   = 1450.0;     // mV

    // ---------------- design settings ----------------
    localparam integer VT_FPGA = 1400;
    localparam integer IMAX    = 30000;
    localparam integer STEP    = 4;
    localparam integer BAUD    = 2_500_000;  // fast UART for simulation
    localparam integer CPB     = 20;         // 50 MHz / 2.5 MHz

    reg        clk = 1'b0;
    reg  [1:0] key = 2'b11;
    wire [7:0] led;
    wire       cs_n, saddr, sclk, sdat, txd, gate_pwm;

    always #10 clk = ~clk;

    curve_top #(
        .VREF_MV(3290), .RSENSE_MOHM(22000), .RTOP_OHM(10000), .RBOT_OHM(15000),
        .VT_MV(VT_FPGA), .IMAX_UA(IMAX), .STEP(STEP),
        .SETTLE_CYC(2000), .DB_N(4), .BAUD(BAUD)
    ) dut (
        .CLOCK_50(clk), .KEY(key), .LED(led),
        .ADC_CS_N(cs_n), .ADC_SADDR(saddr), .ADC_SCLK(sclk), .ADC_SDAT(sdat),
        .UART_TXD(txd), .GATE_PWM(gate_pwm)
    );

    adc128s022_model adc (.cs_n(cs_n), .sclk(sclk), .din(saddr), .dout(sdat));

    // ---------------- solve the fixture for one gate level ----------------
    real t_vg, t_vs, t_vgs, t_vd, t_vds, t_id;   // mV, mA

    function real fet_ma;              // drain current for a trial ID (mA)
        input real id;
        real vs, vgs, vd, vds, vov;
        begin
            vs  = id * RS;
            vgs = t_vg - vs;
            vd  = (V5 - RD * id) / (1.0 + RD / RDIV);
            vds = vd - vs;
            vov = vgs - VT;
            if (vov <= 0.0 || vds <= 0.0)
                fet_ma = 0.0;
            else if (vds >= vov)
                fet_ma = 0.5 * KN * vov * vov;                 // saturation
            else
                fet_ma = KN * (vov * vds - 0.5 * vds * vds);   // triode
        end
    endfunction

    function integer to_code;          // ideal 12-bit ADC code
        input real mv;
        real c;
        begin
            c = mv / VCC * 4096.0;
            if (c < 0.0) c = 0.0;
            if (c > 4094.0) c = 4094.0;  // model adds +1 on alternate samples
            to_code = $rtoi(c + 0.5);
        end
    endfunction

    task solve;
        input integer level;
        real lo, hi, mid;
        integer it;
        begin
            t_vg = level / 256.0 * VCC;
            lo = 0.0;
            hi = V5 / (RD + RS);
            for (it = 0; it < 60; it = it + 1) begin
                mid = 0.5 * (lo + hi);
                if (fet_ma(mid) > mid) lo = mid; else hi = mid;
            end
            t_id  = 0.5 * (lo + hi);
            t_vs  = t_id * RS;
            t_vgs = t_vg - t_vs;
            t_vd  = (V5 - RD * t_id) / (1.0 + RD / RDIV);
            t_vds = t_vd - t_vs;
        end
    endtask

    // keep the ADC model's "analog inputs" in step with the gate level
    always @(dut.gate_level) begin
        if (^dut.gate_level !== 1'bx) begin
            solve(dut.gate_level);
            adc.fixed_code[0] = to_code(t_vg);
            adc.fixed_code[1] = to_code(t_vs);
            adc.fixed_code[2] = to_code(t_vd * KDIV);
        end
    end

    // ---------------- UART receiver ----------------
    reg  [7:0] lb [0:63];
    integer    ln, lvl_at_start;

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
            ln = 0;
            b  = 8'h00;
            while (b != 8'h0A && ln < 63) begin
                rx_byte(b);
                if (ln == 0) lvl_at_start = dut.gate_level;
                lb[ln] = b;
                ln = ln + 1;
            end
        end
    endtask

    // parse field number f (0 = tag) of the line as a signed integer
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

    function integer nfields;
        input integer dummy;
        integer i, k;
        begin
            k = 0;
            for (i = 0; i < ln; i = i + 1) if (lb[i] == ",") k = k + 1;
            nfields = k;
        end
    endfunction

    task show_line;
        integer i;
        begin
            for (i = 0; i < ln - 2; i = i + 1) $write("%c", lb[i]);
        end
    endtask

    // ---------------- run one sweep and check it ----------------
    integer errors = 0, points = 0, vgs, id, sat, exp_sat, last_id, last_lvl;
    real    tol, margin;
    reg     done_seen;

    initial begin
        adc.use_fixed = 1'b1;
        repeat (50) @(posedge clk);

        // press KEY0 (with a bounce)
        key[0] = 1'b0; #(5 * 20); key[0] = 1'b1; #(3 * 20);
        key[0] = 1'b0; #(100 * 20); key[0] = 1'b1;

        done_seen = 1'b0;
        last_id   = 0;
        last_lvl  = -STEP;
        while (!done_seen) begin
            rx_line;
            if (ln == 6 && lb[0] == "D" && lb[1] == "O" && lb[2] == "N" && lb[3] == "E") begin
                done_seen = 1'b1;
            end else if (lb[0] == "I" && lb[1] == "V" && nfields(0) == 3) begin
                vgs = field(1); id = field(2); sat = field(3);
                solve(lvl_at_start);
                points = points + 1;

                // 1. levels in order
                if (lvl_at_start != last_lvl + STEP) begin
                    $display("ERROR: point %0d at level %0d, expected %0d",
                             points, lvl_at_start, last_lvl + STEP);
                    errors = errors + 1;
                end
                // 5. should not have got here if the previous point was above I_max
                if (points > 1 && last_id > IMAX) begin
                    $display("ERROR: sweep continued after ID = %0d uA > I_max", last_id);
                    errors = errors + 1;
                end
                // 2. VGS
                if ($itor(vgs) - t_vgs > 3.0 || t_vgs - $itor(vgs) > 3.0) begin
                    $display("ERROR: level %0d: VGS %0d mV, true %0.1f mV", lvl_at_start, vgs, t_vgs);
                    errors = errors + 1;
                end
                // 3. ID
                tol = 60.0 + 0.005 * t_id * 1000.0;
                if ($itor(id) - t_id * 1000.0 > tol || t_id * 1000.0 - $itor(id) > tol) begin
                    $display("ERROR: level %0d: ID %0d uA, true %0.0f uA", lvl_at_start, id, t_id * 1000.0);
                    errors = errors + 1;
                end
                // 4. saturation flag
                margin    = t_vds - (t_vgs - VT_FPGA);
                exp_sat = (margin > 0.0) ? 1 : 0;
                if ((margin > 15.0 || margin < -15.0) && sat != exp_sat) begin
                    $display("ERROR: level %0d: sat = %0d, expected %0d (VDS %0.0f, VGS-Vt %0.0f mV)",
                             lvl_at_start, sat, exp_sat, t_vds, t_vgs - VT_FPGA);
                    errors = errors + 1;
                end

                if (points <= 3 || id > IMAX - 3000) begin
                    $write("  "); show_line;
                    $write("    (true VGS %0.1f mV, ID %0.0f uA, VDS %0.0f mV)\n",
                           t_vgs, t_id * 1000.0, t_vds);
                end else if (points == 4) $display("  ...");

                last_id  = id;
                last_lvl = lvl_at_start;
            end else begin
                $write("ERROR: unexpected line: "); show_line; $write("\n");
                errors = errors + 1;
            end
        end
        $display("  DONE");

        // 5. the sweep stopped for the right reason
        if (!(last_id > IMAX || last_lvl > 255 - STEP)) begin
            $display("ERROR: sweep stopped at ID = %0d uA, level %0d, with no reason", last_id, last_lvl);
            errors = errors + 1;
        end
        // 6. enough points
        if (points < 32) begin
            $display("ERROR: only %0d points (need at least 32)", points);
            errors = errors + 1;
        end
        // 7. gate off
        repeat (10) @(posedge clk);
        if (dut.gate_level !== 8'd0) begin
            $display("ERROR: gate level %0d after the sweep, expected 0", dut.gate_level);
            errors = errors + 1;
        end
        // 8. ADC timing
        if (adc.errors != 0) begin
            $display("ERROR: ADC model reported %0d timing violation(s)", adc.errors);
            errors = errors + 1;
        end

        if (errors == 0)
            $display("PASS: %0d points, VGS/ID/sat all match the fixture model, stopped above I_max, gate off", points);
        else
            $display("FAIL: %0d error(s) in %0d points", errors, points);
        $finish;
    end

    initial begin
        #(200_000_000);   // 200 ms
        $display("FAIL: timeout after %0d points", points);
        $finish;
    end

endmodule
