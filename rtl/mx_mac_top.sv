// -----------------------------------------------------------------------------
// Purpose:
//   Top of the OCP MX / FP8 MAC: DOT, QUANT and DEQ on 32-element blocks.
//
// Ports/Parameters (no configurable parameters):
//   clk        (in,  1)    : clock, rising edge.
//   rst_n      (in,  1)    : asynchronous assert, synchronous de-assert.
//   in_valid   (in,  1)    : an operation is presented.
//   in_op      (in,  2)    : 0 DOT, 1 QUANT, 2 DEQ, 3 reserved.
//   in_fmt_a   (in,  3)    : format of A, or target format of QUANT.
//   in_fmt_b   (in,  3)    : format of B (DOT).
//   in_acc_clr (in,  1)    : DOT starts from +0.0.
//   in_a, in_b (in,  256)  : element blocks.
//   in_xa/_xb  (in,  8)    : UE8M0 scales.
//   in_fp      (in,  1024) : QUANT input values.
//   out_valid  (out, 1)    : result present.
//   out_err    (out, 1)    : invalid operation.
//   out_dot    (out, 32)   : DOT result.
//   out_mx     (out, 256)  : QUANT elements.
//   out_scale  (out, 8)    : QUANT scale.
//   out_fp     (out, 1024) : DEQ result.
//
// Operation:
//   Three-stage pipeline, one operation per cycle, no backpressure. An
//   operation accepted in cycle c appears on the outputs in cycle c+3. The top
//   holds the valid/operation pipeline and the S3 output registers; each
//   datapath holds its own S1 and S2 registers. Data outputs that do not belong
//   to the operation, and all of them for an invalid one, are 0.
// -----------------------------------------------------------------------------
module mx_mac_top
  import mx_mac_pkg::*;
(
  input  logic                clk,
  input  logic                rst_n,
  input  logic                in_valid,
  input  logic [1:0]          in_op,
  input  logic [2:0]          in_fmt_a,
  input  logic [2:0]          in_fmt_b,
  input  logic                in_acc_clr,
  input  logic [BUS_W-1:0]    in_a,
  input  logic [BUS_W-1:0]    in_b,
  input  logic [7:0]          in_xa,
  input  logic [7:0]          in_xb,
  input  logic [FP_BUS_W-1:0] in_fp,
  output logic                out_valid,
  output logic                out_err,
  output logic [FP_W-1:0]     out_dot,
  output logic [BUS_W-1:0]    out_mx,
  output logic [7:0]          out_scale,
  output logic [FP_BUS_W-1:0] out_fp
);

  logic                in_invalid;
  logic                s1_valid_q, s2_valid_q;
  logic                s1_err_q, s2_err_q;
  op_e                 s1_op_q, s2_op_q;
  logic                s2_ok, sel_dot, sel_quant, sel_deq;
  logic [FP_W-1:0]     dot_result;
  logic [BUS_W-1:0]    quant_mx;
  logic [7:0]          quant_scale;
  logic [FP_BUS_W-1:0] deq_fp;

  // Invalid-operation check (spec 4.4); in_fmt_b matters for DOT only.
  always_comb begin
    in_invalid = (op_e'(in_op) == OP_RSVD) || (in_fmt_a > FMT_LAST)
                 || ((op_e'(in_op) == OP_DOT) && (in_fmt_b > FMT_LAST));
  end

  // Valid bits of S1 and S2; reset flushes everything in flight.
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      s1_valid_q <= 1'b0;
      s2_valid_q <= 1'b0;
    end else begin
      s1_valid_q <= in_valid;
      s2_valid_q <= s1_valid_q;
    end
  end

  // Operation and error flag travel with the valid bits; no reset needed.
  always_ff @(posedge clk) begin
    s1_op_q  <= op_e'(in_op);
    s1_err_q <= in_invalid;
    s2_op_q  <= s1_op_q;
    s2_err_q <= s1_err_q;
  end

  mx_dot u_dot (
    .clk        (clk),
    .rst_n      (rst_n),
    .in_a       (in_a),
    .in_b       (in_b),
    .in_xa      (in_xa),
    .in_xb      (in_xb),
    .in_fmt_a   (in_fmt_a),
    .in_fmt_b   (in_fmt_b),
    .in_acc_clr (in_acc_clr),
    .acc_we     (sel_dot),
    .result     (dot_result)
  );

  mx_quant u_quant (
    .clk       (clk),
    .in_fp     (in_fp),
    .in_fmt    (in_fmt_a),
    .out_mx    (quant_mx),
    .out_scale (quant_scale)
  );

  mx_deq u_deq (
    .clk    (clk),
    .in_a   (in_a),
    .in_xa  (in_xa),
    .in_fmt (in_fmt_a),
    .out_fp (deq_fp)
  );

  // Which result S3 takes. An invalid operation selects none, so it neither
  // drives data nor writes the accumulator.
  always_comb begin
    s2_ok     = s2_valid_q && !s2_err_q;
    sel_dot   = s2_ok && (s2_op_q == OP_DOT);
    sel_quant = s2_ok && (s2_op_q == OP_QUANT);
    sel_deq   = s2_ok && (s2_op_q == OP_DEQ);
  end

  // S3 control outputs.
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      out_valid <= 1'b0;
      out_err   <= 1'b0;
    end else begin
      out_valid <= s2_valid_q;
      out_err   <= s2_valid_q && s2_err_q;
    end
  end

  // S3 data outputs, zeroed unless they belong to the operation.
  always_ff @(posedge clk) begin
    out_dot   <= sel_dot   ? dot_result  : '0;
    out_mx    <= sel_quant ? quant_mx    : '0;
    out_scale <= sel_quant ? quant_scale : '0;
    out_fp    <= sel_deq   ? deq_fp      : '0;
  end

endmodule
