// -----------------------------------------------------------------------------
// Purpose:
//   Converts one decoded element times its block scale to FP32 (spec 4.3).
//
// Ports/Parameters:
//   elem  (in,  elem_t) : decoded element.
//   scale (in,  8)      : UE8M0 scale code.
//   fp    (out, 32)     : FP32 result.
//
// Operation:
//   Combinational. The product is exact: the significand has at most 8 bits and
//   the smallest weight (2^-143) is above the FP32 subnormal LSB (2^-149), so
//   no rounding exists. Only overflow can change the value (to infinity).
// -----------------------------------------------------------------------------
module mx_deq_lane
  import mx_mac_pkg::*;
(
  input  var elem_t       elem,
  input  logic [7:0]      scale,
  output logic [FP_W-1:0] fp
);

  logic [3:0]              lz;
  logic signed [EXP_W-1:0] lsb_exp;  // weight of sig[0]
  logic signed [EXP_W-1:0] msb_exp;  // weight of the highest set bit of sig
  logic [LANE_W-2:0]       frac_n;   // bits below the leading one
  logic [22:0]             sub_mant;

  mx_lzc #(.WIDTH(LANE_W)) u_lzc (.value(elem.sig), .count(lz));

  // Exponents of the product and both candidate mantissas.
  always_comb begin
    lsb_exp = $signed(EXP_W'(elem.exp)) + $signed(EXP_W'(scale))
              - EXP_W'(ELEM_EXP_BIAS + SCALE_BIAS);
    msb_exp = lsb_exp + EXP_W'(LANE_W - 1) - $signed(EXP_W'(lz));
    frac_n  = (LANE_W-1)'(elem.sig << lz);
    // Subnormal mantissa: sig aligned to an LSB weight of 2^-149.
    sub_mant = 23'(elem.sig) << 5'(lsb_exp + 12'sd149);
  end

  // Special values first, in the priority order of spec 4.3.
  always_comb begin
    if (scale == SCALE_NAN || elem.nan) begin
      fp = FP32_QNAN;
    end else if (elem.inf) begin
      fp = {elem.sign, FP32_INF};
    end else if (elem.sig == '0) begin
      fp = {elem.sign, 31'b0};
    end else if (msb_exp > 12'sd127) begin
      fp = {elem.sign, FP32_INF};
    end else if (msb_exp >= -12'sd126) begin
      fp = {elem.sign, 8'(msb_exp + 12'sd127), frac_n, 16'b0};
    end else begin
      fp = {elem.sign, 8'd0, sub_mant};
    end
  end

endmodule
