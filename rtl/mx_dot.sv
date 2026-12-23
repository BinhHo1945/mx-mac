// -----------------------------------------------------------------------------
// Purpose:
//   DOT datapath with the FP32 accumulator (spec 4.1).
//
// Ports/Parameters:
//   clk        (in,  1)   : clock.
//   rst_n      (in,  1)   : asynchronous active-low reset (accumulator only).
//   in_a, in_b (in,  256) : element blocks.
//   in_xa      (in,  8)   : scale of A.
//   in_xb      (in,  8)   : scale of B.
//   in_fmt_a   (in,  3)   : format of A.
//   in_fmt_b   (in,  3)   : format of B.
//   in_acc_clr (in,  1)   : use +0.0 instead of the accumulator.
//   acc_we     (in,  1)   : a valid DOT is in S3; write the accumulator.
//   result     (out, 32)  : S3 result, combinational, two edges after inputs.
//
// Operation:
//   S1 decodes 64 elements, multiplies 32 significand pairs and detects special
//   values. S2 aligns the products into a signed fixed-point sum (exact) and
//   adds the scale exponents. S3 fuses the sum with the accumulator, rounds
//   once and applies the special-value priority. The accumulator is read and
//   written in S3, so back-to-back DOTs need no forwarding.
// -----------------------------------------------------------------------------
module mx_dot
  import mx_mac_pkg::*;
(
  input  logic             clk,
  input  logic             rst_n,
  input  logic [BUS_W-1:0] in_a,
  input  logic [BUS_W-1:0] in_b,
  input  logic [7:0]       in_xa,
  input  logic [7:0]       in_xb,
  input  logic [2:0]       in_fmt_a,
  input  logic [2:0]       in_fmt_b,
  input  logic             in_acc_clr,
  input  logic             acc_we,
  output logic [FP_W-1:0]  result
);

  localparam int PROD_W  = 2 * LANE_W;
  localparam int SHIFT_W = ELEM_EXP_W + 1;
  // Exponent of the sum LSB is xa + xb - 2*SCALE_BIAS - 2*ELEM_EXP_BIAS.
  localparam int SUM_EXP_OFFSET = 2 * SCALE_BIAS + 2 * ELEM_EXP_BIAS;

  // ---------------------------------------------------------------- S1 signals
  logic [BLOCK-1:0][PROD_W-1:0]  s1_prod_d,  s1_prod_q;
  logic [BLOCK-1:0][SHIFT_W-1:0] s1_shift_d, s1_shift_q;
  logic [BLOCK-1:0]              s1_neg_d,   s1_neg_q;
  logic                          s1_nan_d,   s1_nan_q;
  logic                          s1_pinf_d,  s1_pinf_q;
  logic                          s1_ninf_d,  s1_ninf_q;
  logic [7:0]                    s1_xa_q, s1_xb_q;
  logic                          s1_clr_q;

  // S1: decode, multiply and collect special values. A NaN scale, a NaN element
  // and Inf * 0 all give NaN (spec 4.1 rows 1 to 3), so one flag holds them.
  always_comb begin
    elem_t a, b;
    s1_nan_d  = (in_xa == SCALE_NAN) || (in_xb == SCALE_NAN);
    s1_pinf_d = 1'b0;
    s1_ninf_d = 1'b0;
    for (int i = 0; i < BLOCK; i++) begin
      a = decode_elem(in_a[i*LANE_W +: LANE_W], in_fmt_a);
      b = decode_elem(in_b[i*LANE_W +: LANE_W], in_fmt_b);
      s1_prod_d[i]  = PROD_W'(a.sig) * PROD_W'(b.sig);
      s1_shift_d[i] = SHIFT_W'(a.exp) + SHIFT_W'(b.exp);
      s1_neg_d[i]   = a.sign ^ b.sign;
      s1_nan_d      = s1_nan_d | a.nan | b.nan
                      | (a.inf & (b.sig == '0)) | (b.inf & (a.sig == '0));
      s1_pinf_d     = s1_pinf_d | ((a.inf | b.inf) & ~s1_neg_d[i]);
      s1_ninf_d     = s1_ninf_d | ((a.inf | b.inf) &  s1_neg_d[i]);
    end
  end

  // S1 registers.
  always_ff @(posedge clk) begin
    s1_prod_q  <= s1_prod_d;
    s1_shift_q <= s1_shift_d;
    s1_neg_q   <= s1_neg_d;
    s1_nan_q   <= s1_nan_d;
    s1_pinf_q  <= s1_pinf_d;
    s1_ninf_q  <= s1_ninf_d;
    s1_xa_q    <= in_xa;
    s1_xb_q    <= in_xb;
    s1_clr_q   <= in_acc_clr;
  end

  // ---------------------------------------------------------------- S2 signals
  logic signed [SUM_W-1:0] s2_sum_d, s2_sum_q;
  logic signed [EXP_W-1:0] s2_exp_d, s2_exp_q;
  logic                    s2_nan_q, s2_pinf_q, s2_ninf_q, s2_clr_q;

  // S2: exact signed sum of the aligned products.
  always_comb begin
    logic signed [SUM_W-1:0] term;
    s2_sum_d = '0;
    for (int i = 0; i < BLOCK; i++) begin
      term     = $signed(SUM_W'(s1_prod_q[i]) << s1_shift_q[i]);
      s2_sum_d = s1_neg_q[i] ? (s2_sum_d - term) : (s2_sum_d + term);
    end
  end

  // S2: exponent of the sum LSB including both scales.
  always_comb begin
    s2_exp_d = $signed(EXP_W'(s1_xa_q)) + $signed(EXP_W'(s1_xb_q))
               - EXP_W'(SUM_EXP_OFFSET);
  end

  // S2 registers.
  always_ff @(posedge clk) begin
    s2_sum_q  <= s2_sum_d;
    s2_exp_q  <= s2_exp_d;
    s2_nan_q  <= s1_nan_q;
    s2_pinf_q <= s1_pinf_q;
    s2_ninf_q <= s1_ninf_q;
    s2_clr_q  <= s1_clr_q;
  end

  // ---------------------------------------------------------------- S3 signals
  logic [FP_W-1:0] acc_q;
  logic [FP_W-1:0] addend;
  logic [FP_W-1:0] finite_result;
  logic            c_nan, c_inf, pos_inf, neg_inf;

  // S3: select the addend.
  always_comb begin
    addend = s2_clr_q ? '0 : acc_q;
  end

  // S3: fused add and single rounding, meaningful for finite inputs only.
  mx_fused_add u_fused_add (
    .sum     (s2_sum_q),
    .sum_exp (s2_exp_q),
    .addend  (addend),
    .result  (finite_result)
  );

  // S3: merge the addend into the special-value flags, then apply the priority
  // of spec 4.1: NaN, then opposite infinities, then infinity, then finite.
  always_comb begin
    c_nan   = (addend[30:23] == 8'hFF) && (addend[22:0] != '0);
    c_inf   = (addend[30:23] == 8'hFF) && (addend[22:0] == '0);
    pos_inf = s2_pinf_q | (c_inf & ~addend[31]);
    neg_inf = s2_ninf_q | (c_inf &  addend[31]);

    if (s2_nan_q || c_nan || (pos_inf && neg_inf)) result = FP32_QNAN;
    else if (pos_inf)                              result = {1'b0, FP32_INF};
    else if (neg_inf)                              result = {1'b1, FP32_INF};
    else                                           result = finite_result;
  end

  // Accumulator: the only architectural state.
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n)      acc_q <= '0;
    else if (acc_we) acc_q <= result;
  end

endmodule
