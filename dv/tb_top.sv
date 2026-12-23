// Purpose:
//   Verify every supported mx_mac_top operation from cycle-level port vectors.
//
// What this testbench checks:
//   T01–T04: Reset, latency, throughput, and the SPEC accumulator example.
//   T05–T10: Exhaustive DOT, decode, scales, specials, rounding, and state.
//   T11–T12: Exhaustive DEQ decode and scale/special combinations.
//   T13–T17: QUANT scale, formats, rounding, specials, and INT8 constraints.
//   T18–T20: Ignored inputs, invalid requests, and interrupted pipelines.
//   T21–T23: Seeded random, mixed stress, and checker error injection.
//
// Clock:
//   100 MHz, period = 10 ns.
//
// Notes:
//   +VECTORS supplies one generated vector file selected by +TEST and +SEED.
//   +MANIFEST supplies a list of test, seed and file triples for batch runs.
//   Drive on falling edges and sample during the cycle before its ending
//   rising edge. The SVA independently samples at that rising edge.
`timescale 1ns / 1ps

module tb_top;

    // Time and clock constants
    localparam int CLK_PERIOD = 10;
    localparam int MAX_CYCLES = 3000000;

    // Declare inputs
    logic          clk;
    logic          rst_n;       // active-low asynchronous assertion reset
    logic          in_valid;
    logic [1:0]    in_op;
    logic [2:0]    in_fmt_a;
    logic [2:0]    in_fmt_b;
    logic          in_acc_clr;
    logic [255:0]  in_a;
    logic [255:0]  in_b;
    logic [7:0]    in_xa;
    logic [7:0]    in_xb;
    logic [1023:0] in_fp;

    // Declare outputs
    logic          out_valid;
    logic          out_err;
    logic [31:0]   out_dot;
    logic [255:0]  out_mx;
    logic [7:0]    out_scale;
    logic [1023:0] out_fp;

    // Variables for error counting
    int errors;
    int seed;
    string selected_test;
    string vector_path;
    bit inject_error;

    // Instantiate DUT (Design under Test)
    mx_mac_top dut (
        .clk        (clk), .rst_n      (rst_n), .in_valid (in_valid), .in_op (in_op),
        .in_fmt_a   (in_fmt_a), .in_fmt_b (in_fmt_b), .in_acc_clr (in_acc_clr),
        .in_a       (in_a), .in_b      (in_b), .in_xa (in_xa), .in_xb (in_xb),
        .in_fp      (in_fp), .out_valid(out_valid), .out_err (out_err),
        .out_dot    (out_dot), .out_mx (out_mx), .out_scale (out_scale), .out_fp (out_fp)
    );

    // Instantiate black-box assertions separately from functional checkers.
    mx_mac_sva sva (
        .clk(clk), .rst_n(rst_n), .in_valid(in_valid), .in_op(in_op),
        .in_fmt_a(in_fmt_a), .in_fmt_b(in_fmt_b), .out_valid(out_valid),
        .out_err(out_err), .out_dot(out_dot), .out_mx(out_mx),
        .out_scale(out_scale), .out_fp(out_fp)
    );

    // Clock Generation (period 10ns)
    initial clk = 1'b0;
    always #(CLK_PERIOD / 2) clk = ~clk;

    // Watchdog: stop the simulation if it never finishes.
    initial begin
        #(CLK_PERIOD * MAX_CYCLES);
        $display("TIMEOUT: testbench did not finish");
        $stop;
    end

    // Randomize only don't-care ports so the file remains the arithmetic oracle.
    task automatic poison_unused();
        if (!in_valid || in_op !== 2'd1) begin
            for (int i = 0; i < 32; i++)
                in_fp[32*i +: 32] = $urandom();
        end
        if (!in_valid || in_op !== 2'd0) begin
            in_fmt_b = 3'($urandom());
            in_acc_clr = 1'($urandom());
            in_xb = 8'($urandom());
            for (int i = 0; i < 8; i++)
                in_b[32*i +: 32] = $urandom();
        end
        if (!in_valid || in_op === 2'd1) begin
            in_xa = 8'($urandom());
            for (int i = 0; i < 8; i++)
                in_a[32*i +: 32] = $urandom();
        end
    endtask

    // Parse, drive and check one cycle at a time with four-state comparisons.
    task automatic vector_case(input string test_id, input int test_seed, input string file_path);
        logic exp_valid;
        logic exp_err;
        logic [31:0] exp_dot;
        logic [255:0] exp_mx;
        logic [7:0] exp_scale;
        logic [1023:0] exp_fp;
        int fd;
        int fields;
        int cycle;
        int prior_errors;
        int accepted;
        int responses;
        int random_seed;
        bit injected;
        fd = $fopen(file_path, "r");
        if (fd === 0) begin
            $display("FAIL: %s could not open %s", test_id, file_path);
            errors++;
            return;
        end
        $display("TEST %s: seed=%0d vectors=%s", test_id, test_seed, file_path);
        prior_errors = errors;
        cycle = 0;
        accepted = 0;
        responses = 0;
        injected = 0;
        random_seed = test_seed;
        void'($urandom(random_seed));
        // Every file begins with reset and ends with drain cycles.
        while (cycle < MAX_CYCLES) begin
            fields = $fscanf(fd, "%h %h %h %h %h %h %h %h %h %h %h %h %h %h %h %h %h",
                             rst_n, in_valid, in_op, in_fmt_a, in_fmt_b, in_acc_clr,
                             in_a, in_b, in_xa, in_xb, in_fp,
                             exp_valid, exp_err, exp_dot, exp_mx, exp_scale, exp_fp);
            if (fields !== 17) begin
                if ((fields !== -1 && fields !== 0) || !$feof(fd) || cycle < 6) begin
                    $display("FAIL: %s malformed vectors at cycle=%0d fields=%0d", test_id, cycle, fields);
                    errors++;
                end
                break;
            end
            if (inject_error && test_id == "T23" && exp_valid && !injected) begin
                exp_dot ^= 32'h1;
                injected = 1;
            end
            if (test_id == "T21" || test_id == "T22")
                poison_unused();
            // Allow asynchronous reset and input propagation to settle before sampling.
            #1;
            if (rst_n && in_valid)
                accepted++;
            if (out_valid === 1'b1)
                responses++;
            if (out_valid !== exp_valid || out_err !== exp_err ||
                (exp_valid && {out_dot, out_mx, out_scale, out_fp} !== {exp_dot, exp_mx, exp_scale, exp_fp})) begin
                if (errors - prior_errors < 12) begin
                    $display("FAIL: %s seed=%0d cycle=%0d input_cycle=%0d valid=%b/%b err=%b/%b",
                             test_id, test_seed, cycle, cycle - 3, out_valid, exp_valid, out_err, exp_err);
                    $display("  OBS dot=%08h mx=%064h scale=%02h fp=%0256h", out_dot, out_mx, out_scale, out_fp);
                    $display("  EXP dot=%08h mx=%064h scale=%02h fp=%0256h", exp_dot, exp_mx, exp_scale, exp_fp);
                end
                errors++;
            end
            cycle++;
            @(negedge clk);
        end
        $fclose(fd);
        $display("CASE_RESULT %s seed=%0d vectors=%s cycles=%0d accepted=%0d responses=%0d errors=%0d",
                 test_id, test_seed, file_path, cycle, accepted, responses, errors - prior_errors);
    endtask

    // Execute the same scoreboard for every manifest entry or one selected test.
    initial begin
        int manifest_fd;
        int manifest_fields;
        string manifest_path;
        errors = 0;
        rst_n = 1'b0;
        in_valid = 1'b0;
        inject_error = $test$plusargs("INJECT_EXPECTED_ERROR");
        if (!$value$plusargs("SEED=%d", seed))
            seed = 1;
        @(negedge clk);
        if ($value$plusargs("MANIFEST=%s", manifest_path)) begin
            manifest_fd = $fopen(manifest_path, "r");
            if (manifest_fd === 0) begin
                $display("FAIL: could not open manifest %s", manifest_path);
                errors++;
            end else begin
                manifest_fields = $fscanf(manifest_fd, "%s %d %s", selected_test, seed, vector_path);
                while (manifest_fields === 3) begin
                    vector_case(selected_test, seed, vector_path);
                    manifest_fields = $fscanf(manifest_fd, "%s %d %s", selected_test, seed, vector_path);
                end
                if (!$feof(manifest_fd)) begin
                    $display("FAIL: malformed manifest %s", manifest_path);
                    errors++;
                end
                $fclose(manifest_fd);
            end
        end else if ($value$plusargs("TEST=%s", selected_test) && $value$plusargs("VECTORS=%s", vector_path)) begin
            vector_case(selected_test, seed, vector_path);
        end else begin
            $display("FAIL: supply +MANIFEST or +TEST and +VECTORS");
            errors++;
        end
        if (errors === 0)
            $display("ALL TESTS PASSED");
        else
            $display("TEST FINISHED WITH %0d ERRORS", errors);
        $stop;
    end

endmodule
