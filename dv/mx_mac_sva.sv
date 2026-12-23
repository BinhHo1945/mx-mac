// Purpose:
//   Black-box protocol assertions for mx_mac_top, using ports only.
//
// Ports/Parameters:
//   Mirrors the observable request and response ports required for assertions.
//
// Operation:
//   Checks reset quiescence, three-cycle request latency, error qualification,
//   invalid response shape, and zeroing of output groups not selected by op.
`timescale 1ns / 1ps

module mx_mac_sva (
    input logic          clk,
    input logic          rst_n,
    input logic          in_valid,
    input logic [1:0]    in_op,
    input logic [2:0]    in_fmt_a,
    input logic [2:0]    in_fmt_b,
    input logic          out_valid,
    input logic          out_err,
    input logic [31:0]   out_dot,
    input logic [255:0]  out_mx,
    input logic [7:0]    out_scale,
    input logic [1023:0] out_fp
);

    logic [2:0] accepted;
    logic [2:0] invalid_pipe;
    logic [1:0] ops[3];

    // Keep only reset-qualified port history to check bubbles as well as requests.
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            accepted <= '0;
            invalid_pipe <= '0;
            ops[0] <= '0;
            ops[1] <= '0;
            ops[2] <= '0;
        end else begin
            accepted <= {accepted[1:0], in_valid};
            invalid_pipe <= {invalid_pipe[1:0], in_valid &&
                (in_op == 2'd3 || in_fmt_a > 3'd5 || (in_op == 2'd0 && in_fmt_b > 3'd5))};
            ops[0] <= in_op;
            ops[1] <= ops[0];
            ops[2] <= ops[1];
        end
    end

    // SVA samples pre-edge values, matching the specification's edge convention.
    property p_fixed_latency;
        @(posedge clk) disable iff (!rst_n)
            in_valid |-> ##3 out_valid;
    endproperty
    assert property (p_fixed_latency);

    // No output-valid pulse may occur without an accepted request three edges earlier.
    property p_no_spurious_response;
        @(posedge clk) disable iff (!rst_n)
            out_valid === accepted[2];
    endproperty
    assert property (p_no_spurious_response);

    // Error is meaningful only with a valid response.
    property p_error_is_qualified;
        @(posedge clk) out_err |-> out_valid;
    endproperty
    assert property (p_error_is_qualified);

    // Reset flushes all externally visible response status.
    property p_reset_quiescent;
        @(posedge clk) !rst_n |-> (!out_valid && !out_err);
    endproperty
    assert property (p_reset_quiescent);

    // An invalid request returns error and an all-zero data response.
    property p_invalid_response;
        @(posedge clk) disable iff (!rst_n)
            (in_valid && ((in_op == 2'd3) || (in_fmt_a > 3'd5) ||
                          ((in_op == 2'd0) && (in_fmt_b > 3'd5)))) |-> ##3
            (out_valid && out_err && out_dot == 32'h00000000 && out_mx == '0 &&
             out_scale == 8'h00 && out_fp == '0);
    endproperty
    assert property (p_invalid_response);

    // A valid error response has no selected data payload.
    property p_error_data_zero;
        @(posedge clk) disable iff (!rst_n)
            (out_valid && out_err) |->
            (out_dot == 32'h00000000 && out_mx == '0 && out_scale == 8'h00 && out_fp == '0);
    endproperty
    assert property (p_error_data_zero);

    // Check legal error status and output exclusivity against the request in order.
    assert property (@(posedge clk) disable iff (!rst_n)
        out_err === invalid_pipe[2]);
    assert property (@(posedge clk) disable iff (!rst_n)
        (accepted[2] && !invalid_pipe[2] && ops[2] == 2'd0) |->
        (out_mx === '0 && out_scale === '0 && out_fp === '0));
    assert property (@(posedge clk) disable iff (!rst_n)
        (accepted[2] && !invalid_pipe[2] && ops[2] == 2'd1) |->
        (out_dot === '0 && out_fp === '0));
    assert property (@(posedge clk) disable iff (!rst_n)
        (accepted[2] && !invalid_pipe[2] && ops[2] == 2'd2) |->
        (out_dot === '0 && out_mx === '0 && out_scale === '0));

endmodule
