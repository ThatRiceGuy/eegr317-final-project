// ============================================================================
// tb_iv_fit.v - iv_fit.v checked against the Python reference (fit_ref.py)
//
// fit_vectors.txt (written by `python fit_ref.py`) holds several point sets
// and, for each, the floating-point reference result:
//     npts  vt_prov  ok  vt_ref_uV  kn_ref_uAV2  n_used
//     vgs_mV  id_uA  vds_mV      (npts lines)
// The testbench loads each set into a memory with the same one-clock read
// as iv_sweep's, runs the fit, and checks:
//     ok matches,  points used match,
//     Vt within 1 mV of the reference,  Kn within 0.1% of the reference.
//
// Run from the sim folder:
//     python fit_ref.py           (writes fit_vectors.txt)
//     vsim -c -do run_tb_iv_fit.do
// ============================================================================
`timescale 1ns/1ps
module tb_iv_fit;

    reg clk = 1'b0, rst = 1'b1, start = 1'b0;
    always #10 clk = ~clk;

    reg  [6:0]         npts = 0;
    reg  signed [15:0] vt_prov = 0;
    wire [5:0]         rd_addr;
    reg  signed [15:0] mem_vgs [0:63];
    reg  [23:0]        mem_id  [0:63];
    reg  signed [15:0] mem_vds [0:63];
    reg  signed [15:0] rd_vgs, rd_vds;
    reg  [23:0]        rd_id;

    wire signed [15:0] vt_mv;
    wire [23:0]        kn_uav2;
    wire [6:0]         nfit;
    wire               ok, done;

    // memory with a one-clock read, like iv_sweep's
    always @(posedge clk) begin
        rd_vgs <= mem_vgs[rd_addr];
        rd_id  <= mem_id[rd_addr];
        rd_vds <= mem_vds[rd_addr];
    end

    iv_fit #(.IMIN_UA(500), .IMAX_UA(30000)) dut (
        .clk(clk), .rst(rst), .start(start), .npts(npts), .vt_prov(vt_prov),
        .rd_addr(rd_addr), .rd_vgs(rd_vgs), .rd_id(rd_id), .rd_vds(rd_vds),
        .vt_mv(vt_mv), .kn_uav2(kn_uav2), .nfit(nfit), .ok(ok), .done(done)
    );

    integer fd, nsets, s, k, r, errors = 0;
    integer np, vtp, e_ok, e_vt_uv, e_kn, e_n, v, i, d;
    real    dvt, dkn;

    initial begin
        fd = $fopen("fit_vectors.txt", "r");
        if (fd == 0) begin
            $display("FAIL: fit_vectors.txt not found - run `python fit_ref.py` in the sim folder first");
            $finish;
        end
        r = $fscanf(fd, "%d\n", nsets);

        repeat (3) @(posedge clk);
        @(negedge clk) rst = 1'b0;

        for (s = 0; s < nsets; s = s + 1) begin
            r = $fscanf(fd, "%d %d %d %d %d %d\n", np, vtp, e_ok, e_vt_uv, e_kn, e_n);
            for (k = 0; k < 64; k = k + 1) begin
                mem_vgs[k] = 0; mem_id[k] = 0; mem_vds[k] = 0;
            end
            for (k = 0; k < np; k = k + 1) begin
                r = $fscanf(fd, "%d %d %d\n", v, i, d);
                mem_vgs[k] = v; mem_id[k] = i; mem_vds[k] = d;
            end

            @(negedge clk);
            npts = np; vt_prov = vtp; start = 1'b1;
            @(negedge clk) start = 1'b0;
            @(posedge done);
            @(negedge clk);

            if (ok !== e_ok[0]) begin
                $display("ERROR set %0d: ok = %b, reference %0d", s + 1, ok, e_ok);
                errors = errors + 1;
            end else if (e_ok) begin
                dvt = $itor(vt_mv) - e_vt_uv / 1000.0;
                dkn = 100.0 * ($itor(kn_uav2) - $itor(e_kn)) / $itor(e_kn);   // real math: kn_uav2 is unsigned
                $display("  set %0d: %0d pts, %0d used   FPGA Vt %0d mV  Kn %0d uA/V^2   ref %0.2f mV  %0d   (dVt %0.2f mV, dKn %0.3f%%)",
                         s + 1, np, nfit, vt_mv, kn_uav2, e_vt_uv / 1000.0, e_kn, dvt, dkn);
                if (dvt > 1.0 || dvt < -1.0) begin
                    $display("ERROR set %0d: Vt off by %0.2f mV", s + 1, dvt); errors = errors + 1;
                end
                if (dkn > 0.1 || dkn < -0.1) begin
                    $display("ERROR set %0d: Kn off by %0.3f%%", s + 1, dkn); errors = errors + 1;
                end
                if (nfit != e_n) begin
                    $display("ERROR set %0d: used %0d points, reference %0d", s + 1, nfit, e_n);
                    errors = errors + 1;
                end
            end else
                $display("  set %0d: %0d pts, fit correctly rejected (%0d usable)", s + 1, np, nfit);
        end
        $fclose(fd);

        if (errors == 0)
            $display("PASS: %0d sets, FPGA fit matches the Python reference (Vt within 1 mV, Kn within 0.1%%)", nsets);
        else
            $display("FAIL: %0d error(s)", errors);
        $finish;
    end

    initial begin
        #(50_000_000);
        $display("FAIL: timeout");
        $finish;
    end

endmodule
