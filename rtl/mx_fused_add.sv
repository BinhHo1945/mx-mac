// -----------------------------------------------------------------------------
// Purpose:
//   Fused addition of the scaled block sum and an FP32 addend, rounded once.
//
// Ports/Parameters:
//   sum     (in,  SUM_W, s) : block sum, two's complement fixed point.
//   sum_exp (in,  EXP_W, s) : power of two weighted by sum[0].
//   addend  (in,  32)       : finite FP32 addend (Inf/NaN handled outside).
//   result  (out, 32)       : FP32 of sum * 2^sum_exp + addend.
//
// Operation:
//   Combinational. Both operands are normalized to the same top bit position
//   and the one with the smaller exponent is shifted right with a sticky bit.
//   With ALIGN_G guard bits, bits are only lost when the exponents differ by
//   more than ALIGN_G; then the subtraction cancels at most one leading bit, so
//   the sticky bit stays far below the FP32 rounding position. When cancellation
//   can be large, the alignment is exact. An exact zero gives +0.0.
// -----------------------------------------------------------------------------
module mx_fused_add
  import mx_mac_pkg::*;
(
  input  logic signed [SUM_W-1:0] sum,
  input  logic signed [EXP_W-1:0] sum_exp,
  input  logic [FP_W-1:0]         addend,
  output logic [FP_W-1:0]         result
);

  localparam int MAG_W   = SUM_W - 1;        // sum magnitude
  localparam int SIG_W   = 24;               // FP32 significand
  localparam int ALIGN_G = 3;                // guard bits below the sum
  localparam int OP_W    = MAG_W + ALIGN_G;  // aligned operand
  localparam int RES_W   = OP_W + 1;         // with carry

  // Exponent given to a zero operand: below every non-zero value.
  localparam logic signed [EXP_W-1:0] EXP_ZERO = -12'sd1024;

  logic                         sum_neg;
  logic [MAG_W-1:0]             sum_mag, sum_norm;
  logic [$clog2(MAG_W+1)-1:0]   sum_lz;
  logic [SIG_W-1:0]             add_sig, add_norm;
  logic [$clog2(SIG_W+1)-1:0]   add_lz;
  logic signed [EXP_W-1:0]      s_exp, a_exp, hi_exp, diff;
  logic [OP_W-1:0]              s_op, a_op, hi_op, lo_op, lo_aligned;
  logic                         swap, hi_neg, lo_neg, sticky;
  logic [$clog2(OP_W+1)-1:0]    sh;
  logic [RES_W-1:0]             res_mag, res_norm;
  logic [$clog2(RES_W+1)-1:0]   res_lz;
  logic signed [EXP_W-1:0]      res_exp;
  logic [FP_W-1:0]              rounded;

  // Sign-magnitude view of both operands. The sum never reaches -2^MAG_W.
  always_comb begin
    sum_neg = sum[SUM_W-1];
    sum_mag = sum_neg ? MAG_W'(-sum) : sum[MAG_W-1:0];
    add_sig = {addend[30:23] != 8'd0, addend[22:0]};
  end

  mx_lzc #(.WIDTH(MAG_W)) u_lzc_sum (.value(sum_mag), .count(sum_lz));
  mx_lzc #(.WIDTH(SIG_W)) u_lzc_add (.value(add_sig), .count(add_lz));

  // Normalize; each exponent is the weight of the operand's top bit.
  always_comb begin
    sum_norm = sum_mag << sum_lz;
    add_norm = add_sig << add_lz;

    if (sum_mag == '0) s_exp = EXP_ZERO;
    else s_exp = sum_exp + EXP_W'(MAG_W - 1) - $signed(EXP_W'(sum_lz));

    if (add_sig == '0) begin
      a_exp = EXP_ZERO;
    end else begin
      // Subnormals share the exponent of field value 1.
      a_exp = $signed(EXP_W'((addend[30:23] == 8'd0) ? 8'd1 : addend[30:23]))
              - EXP_W'(SCALE_BIAS) - $signed(EXP_W'(add_lz));
    end

    s_op = {sum_norm, {ALIGN_G{1'b0}}};
    a_op = {add_norm, {(OP_W-SIG_W){1'b0}}};
  end

  // Order the operands by magnitude.
  always_comb begin
    swap   = (a_exp > s_exp) || ((a_exp == s_exp) && (a_op > s_op));
    hi_op  = swap ? a_op : s_op;
    lo_op  = swap ? s_op : a_op;
    hi_exp = swap ? a_exp : s_exp;
    diff   = swap ? (a_exp - s_exp) : (s_exp - a_exp);
    hi_neg = swap ? addend[31] : sum_neg;
    lo_neg = swap ? sum_neg : addend[31];
  end

  // Align the smaller operand, keeping lost bits as a sticky LSB.
  always_comb begin
    sh = (diff > EXP_W'(OP_W)) ? $bits(sh)'(OP_W) : $bits(sh)'(diff);
    sticky     = |(lo_op & ~({OP_W{1'b1}} << sh));
    lo_aligned = (lo_op >> sh) | OP_W'(sticky);
  end

  // Effective add or subtract; hi >= lo, so the result keeps the sign of hi.
  always_comb begin
    if (hi_neg == lo_neg) res_mag = RES_W'(hi_op) + RES_W'(lo_aligned);
    else                  res_mag = RES_W'(hi_op) - RES_W'(lo_aligned);
  end

  mx_lzc #(.WIDTH(RES_W)) u_lzc_res (.value(res_mag), .count(res_lz));

  // Renormalize; the top bit of res_mag weighs one above the top of hi_op.
  always_comb begin
    res_norm = res_mag << res_lz;
    res_exp  = hi_exp + 12'sd1 - $signed(EXP_W'(res_lz));
  end

  mx_fp32_round #(.WIDTH(RES_W)) u_round (
    .sign (hi_neg),
    .mag  (res_norm),
    .exp  (res_exp),
    .fp   (rounded)
  );

  // An exact zero is +0.0 whatever the operand signs.
  always_comb begin
    result = (res_mag == '0) ? '0 : rounded;
  end

endmodule
