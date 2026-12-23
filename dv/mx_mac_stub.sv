// Purpose:
//   Temporary port-compatible dead implementation of mx_mac_top, used only
//   until RTL is supplied so that the DV harness and protocol checks compile.
//
// Ports/Parameters:
//   Matches the fixed, parameter-free mx_mac_top interface in SPEC section 2.
//
// Operation:
//   Pipelines valid and invalid-operation status for exactly three cycles and
//   returns zero data. It deliberately implements no arithmetic and must never
//   be used for functional sign-off.
`timescale 1ns / 1ps

module mx_mac_top (
    input  logic          clk,
    input  logic          rst_n,
    input  logic          in_valid,
    input  logic [1:0]    in_op,
    input  logic [2:0]    in_fmt_a,
    input  logic [2:0]    in_fmt_b,
    input  logic          in_acc_clr,
    input  logic [255:0]  in_a,
    input  logic [255:0]  in_b,
    input  logic [7:0]    in_xa,
    input  logic [7:0]    in_xb,
    input  logic [1023:0] in_fp,
    output logic          out_valid,
    output logic          out_err,
    output logic [31:0]   out_dot,
    output logic [255:0]  out_mx,
    output logic [7:0]    out_scale,
    output logic [1023:0] out_fp
);

    // Valid and error delay registers implement only the specified transport latency.
    logic [3:0] valid_pipe;
    logic [3:0] error_pipe;

    // Flush protocol state asynchronously and shift a request on each accepted clock.
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid_pipe <= '0;
            error_pipe <= '0;
        end else begin
            valid_pipe <= {valid_pipe[2:0], in_valid};
            error_pipe <= {error_pipe[2:0],
                           in_valid && ((in_op == 2'd3) || (in_fmt_a > 3'd5) ||
                                        ((in_op == 2'd0) && (in_fmt_b > 3'd5)))};
        end
    end

    // Keep all payload ports benign: arithmetic is intentionally absent in this stub.
    always_comb begin
        out_valid = valid_pipe[3];
        out_err   = error_pipe[3];
        out_dot   = 32'h00000000;
        out_mx    = '0;
        out_scale = 8'h00;
        out_fp    = '0;
    end

endmodule
