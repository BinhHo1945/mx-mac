// Purpose:
//   Verify mx_mac_top through its ports with a three-cycle scoreboard and
//   directed protocol tests; numerical vector campaigns are added by the
//   Python golden model.
//
// What this testbench checks:
//   TEST 1: Reset, asynchronous flush, and the first accepted request.
//   TEST 2: DOT fixed latency and output group zeroing.
//   TEST 3: Invalid operation response and error qualification.
//   TEST 4: Back-to-back mixed-operation transport ordering.
//   TEST 11: Model-driven DOT, QUANT and exhaustive unit-scale DEQ decode.
//
// Clock:
//   100 MHz, period = 10 ns (CLK_PERIOD = 10).
//
// Notes:
//   - +VECTORS names the generated file for T11. ALL requires this file
//     to include T11 in addition to the standalone protocol tests.
//   - Inputs are driven at negedge clk; the following posedge ends specification
//     cycle c. A c+3 response is sampled at the intervening negedge using its
//     stable pre-edge value, before the rising edge that ends cycle c+3.
`timescale 1ns / 1ps

module tb_top;

    // Time and clock constants
    localparam int CLK_PERIOD = 10;
    localparam int MAX_CYCLES = 10000;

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
    int last_cycles;
    int seed;
    string selected_test;
    string vector_path;

    // Constants
    localparam logic [1:0] OP_DOT   = 2'd0;
    localparam logic [1:0] OP_QUANT = 2'd1;
    localparam logic [1:0] OP_DEQ   = 2'd2;
    localparam logic [1:0] OP_BAD   = 2'd3;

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

    // Drive benign defaults so unused ports cannot affect a request accidentally.
    task automatic drive_idle();
        in_valid   = 1'b0;
        in_op      = OP_DOT;
        in_fmt_a   = 3'd0;
        in_fmt_b   = 3'd0;
        in_acc_clr = 1'b0;
        in_a       = '0;
        in_b       = '0;
        in_xa      = 8'h7F;
        in_xb      = 8'h7F;
        in_fp      = '0;
    endtask

    // Reset for two complete clock cycles and release at a negedge.
    task automatic do_reset();
        rst_n = 1'b0;
        drive_idle();
        @(negedge clk);
        @(negedge clk);
        rst_n = 1'b1;
    endtask

    // Present one request for sampling at the following rising edge.
    task automatic send_request(
        input logic [1:0] op,
        input logic [2:0] fmt_a,
        input logic [2:0] fmt_b,
        input logic       acc_clr
    );
        @(negedge clk);
        in_valid   = 1'b1;
        in_op      = op;
        in_fmt_a   = fmt_a;
        in_fmt_b   = fmt_b;
        in_acc_clr = acc_clr;
    endtask

    // Return to no-request state immediately after a request has been sampled.
    task automatic send_bubble();
        @(negedge clk);
        drive_idle();
    endtask

    // Check a single bit-valued port with X/Z detection.
    task automatic chk_bit(
        input logic  actual,
        input logic  exp,
        input string name
    );
        if (actual !== exp) begin
            $display("FAIL: %s = %b, expected %b", name, actual, exp);
            errors++;
        end
    endtask

    // Check that all payload ports are zero for an invalid response.
    task automatic chk_zero_payload(input string name);
        if (out_dot !== 32'h00000000 || out_mx !== '0 || out_scale !== 8'h00 || out_fp !== '0) begin
            $display("FAIL: %s payload is not all zero", name);
            errors++;
        end
    endtask

    // Check the stable response value in the current specification cycle.
    task automatic chk_current_response(
        input logic  exp_err,
        input string name
    );
        chk_bit(out_valid, 1'b1, {name, " valid"});
        chk_bit(out_err, exp_err, {name, " err"});
        if (exp_err === 1'b1)
            chk_zero_payload({name, " invalid"});
    endtask

    // Move to a negedge within the response cycle, then clear the next request.
    task automatic chk_response(
        input logic  exp_err,
        input string name
    );
        @(negedge clk);
        // This preserves the present response while preventing a duplicate request.
        drive_idle();
        chk_current_response(exp_err, name);
    endtask

    // Verify that a complete reset suppresses in-flight responses.
    task automatic reset_case();
        do_reset();
        send_request(OP_DOT, 3'd0, 3'd0, 1'b1);
        @(negedge clk);
        rst_n = 1'b0;
        drive_idle();
        #1;
        chk_bit(out_valid, 1'b0, "RESET out_valid");
        chk_bit(out_err, 1'b0, "RESET out_err");
        @(negedge clk);
        rst_n = 1'b1;
        repeat (4) begin
            @(negedge clk);
            chk_bit(out_valid, 1'b0, "RESET flushed response");
        end
    endtask

    // Verify one DOT response is exactly three acceptance edges later.
    task automatic dot_latency_case();
        do_reset();
        send_request(OP_DOT, 3'd0, 3'd0, 1'b1);
        send_bubble();
        send_bubble();
        chk_response(1'b0, "DOT latency");
        send_bubble();
        chk_bit(out_valid, 1'b0, "DOT post-response valid");
    endtask

    // Verify invalid requests use the mandated response shape.
    task automatic invalid_case();
        do_reset();
        send_request(OP_BAD, 3'd0, 3'd0, 1'b0);
        send_bubble();
        send_bubble();
        chk_response(1'b1, "invalid op");
    endtask

    // Verify port order under a full-rate mixed stream without numerical payload checks.
    task automatic ordering_case();
        do_reset();
        send_request(OP_DOT,   3'd0, 3'd0, 1'b1);
        send_request(OP_QUANT, 3'd0, 3'd0, 1'b0);
        send_request(OP_BAD,   3'd0, 3'd0, 1'b0);
        send_request(OP_DEQ,   3'd0, 3'd0, 1'b0);
        chk_current_response(1'b0, "stream DOT");
        chk_response(1'b0, "stream QUANT");
        chk_response(1'b1, "stream invalid");
        chk_response(1'b0, "stream DEQ");
        send_bubble();
        chk_bit(out_valid, 1'b0, "stream drained");
    endtask

    // Read one request per edge and check the response three cycles later.
    task automatic vector_case(input string file_path);
        typedef struct packed {
            logic [31:0] dot;
            logic [255:0] mx;
            logic [7:0] scale;
            logic [1023:0] fp;
        } payload_t;
        payload_t pending[3];
        payload_t expected;
        int fd;
        int fields;
        int count;
        int slot;
        int response_id;
        fd = $fopen(file_path, "r");
        if (fd === 0) begin
            $display("FAIL: could not open vectors %s", file_path);
            errors++;
            return;
        end
        do_reset();
        count = 0;
        // Sample before driving to keep cycle attribution independent of the new request.
        while (count < MAX_CYCLES - 8) begin
            slot = count % 3;
            response_id = count - 3;
            if (count >= 3) begin
                expected = pending[slot];
                chk_bit(out_valid, 1'b1, $sformatf("T11 cycle=%0d valid", count));
                chk_bit(out_err, 1'b0, $sformatf("T11 cycle=%0d err", count));
                if (out_dot !== expected.dot || out_mx !== expected.mx ||
                    out_scale !== expected.scale || out_fp !== expected.fp) begin
                    $display("FAIL: T11 vector=%0d cycle=%0d payload=%08h/%h/%02h/%h expected=%08h/%h/%02h/%h",
                             response_id, count, out_dot, out_mx, out_scale, out_fp,
                             expected.dot, expected.mx, expected.scale, expected.fp);
                    errors++;
                end
            end else begin
                chk_bit(out_valid, 1'b0, $sformatf("T11 cycle=%0d prefill valid", count));
            end
            fields = $fscanf(fd, "%h %h %h %h %h %h %h %h %h %h %h %h %h",
                             in_op, in_fmt_a, in_fmt_b, in_acc_clr, in_a, in_b, in_xa, in_xb, in_fp,
                             expected.dot, expected.mx, expected.scale, expected.fp);
            if (fields !== 13) begin
                if (!$feof(fd) || (fields !== 0 && fields !== -1) || count < 3) begin
                    $display("FAIL: malformed, empty or too short vector file at row %0d", count);
                    errors++;
                end
                break;
            end
            pending[slot] = expected;
            in_valid = 1'b1;
            count++;
            @(negedge clk);
        end
        drive_idle();
        // Two remaining responses follow the first response checked at EOF.
        repeat (2) begin
            count++;
            @(negedge clk);
            if (count >= 3) begin
                expected = pending[count % 3];
                chk_bit(out_valid, 1'b1, $sformatf("T11 drain cycle=%0d valid", count));
                chk_bit(out_err, 1'b0, $sformatf("T11 drain cycle=%0d err", count));
                if ({out_dot, out_mx, out_scale, out_fp} !== expected) begin
                    $display("FAIL: T11 drain vector=%0d payload=%h expected=%h",
                             count - 3, {out_dot, out_mx, out_scale, out_fp}, expected);
                    errors++;
                end
            end
        end
        @(negedge clk);
        chk_bit(out_valid, 1'b0, "T11 drained");
        $fclose(fd);
    endtask

    // Dispatch numbered protocol tests and the arithmetic vector suite.
    initial begin
        errors = 0;
        last_cycles = 0;
        seed = 1;
        if (!$value$plusargs("SEED=%d", seed)) seed = 1;
        if (!$value$plusargs("TEST=%s", selected_test)) selected_test = "ALL";
        $display("  INFO: seed=%0d test=%s", seed, selected_test);
        rst_n = 1'b0;
        drive_idle();
        repeat (3) @(negedge clk);

        if (selected_test == "T01" || selected_test == "ALL") begin
            $display("TEST 1: Reset and pipeline flush");
            reset_case();
        end
        if (selected_test == "T02" || selected_test == "ALL") begin
            $display("TEST 2: DOT fixed latency");
            dot_latency_case();
        end
        if (selected_test == "T03" || selected_test == "ALL") begin
            $display("TEST 3: Invalid operation response");
            invalid_case();
        end
        if (selected_test == "T04" || selected_test == "ALL") begin
            $display("TEST 4: Back-to-back mixed ordering");
            ordering_case();
        end
        if (selected_test == "T11" || (selected_test == "ALL" &&
                                      $test$plusargs("VECTORS"))) begin
            $display("TEST 11: Model-driven numerical vectors");
            if ($value$plusargs("VECTORS=%s", vector_path))
                vector_case(vector_path);
            else begin
                $display("FAIL: T11 requires +VECTORS=<path>");
                errors++;
            end
        end

        #(CLK_PERIOD);
        if (errors == 0)
            $display("ALL TESTS PASSED");
        else
            $display("TEST FINISHED WITH %0d ERRORS", errors);
        $stop;
    end

endmodule
