// -----------------------------------------------------------------------------
// Purpose:
//   Rounds a normalized non-zero magnitude to FP32, ties to even.
//
// Ports/Parameters:
//   WIDTH (parameter)     : magnitude width, at least 25.
//   sign  (in,  1)        : sign of the value.
//   mag   (in,  WIDTH)    : normalized magnitude, mag[WIDTH-1] = 1.
//   exp   (in,  EXP_W, s) : power of two weighted by mag[WIDTH-1].
//   fp    (out, 32)       : rounded FP32 value.
//
// Operation:
//   Combinational. Values below the normal range are shifted right first, so
//   subnormals are rounded once at their own precision. The rounded
//   significand, hidden bit included, is added to (biased exponent - 1): a
//   rounding carry then moves into the exponent field by itself, including
//   subnormal to normal and largest finite to infinity.
//   The LSB of mag may carry a sticky bit; it lies far below the guard bit.
// -----------------------------------------------------------------------------
module mx_fp32_round
  import mx_mac_pkg::*;
#(
  parameter int WIDTH = 73
) (
  input  logic                    sign,
  input  logic [WIDTH-1:0]        mag,
  input  logic signed [EXP_W-1:0] exp,
  output logic [FP_W-1:0]         fp
);

  localparam logic signed [EXP_W-1:0] EXP_MIN_NORM = -12'sd126;
  localparam logic signed [EXP_W-1:0] EXP_MAX      = 12'sd127;
  // A shift of 25 already leaves the whole magnitude in the sticky bit.
  localparam int MAX_SH = 25;

  logic [WIDTH+MAX_SH-1:0] shifted;
  logic signed [EXP_W-1:0] deficit;
  logic [4:0]              sh;
  logic [7:0]              base_exp;
  logic [23:0]             kept;
  logic                    guard, sticky, round_up;
  logic [FP_W-2:0]         packed_val;

  // Denormalization shift and exponent base; both are zero for subnormals.
  always_comb begin
    deficit = EXP_MIN_NORM - exp;
    if (exp < EXP_MIN_NORM) begin
      sh       = (deficit > EXP_W'(MAX_SH)) ? 5'(MAX_SH) : deficit[4:0];
      base_exp = 8'd0;
    end else begin
      sh       = 5'd0;
      base_exp = 8'(exp - EXP_MIN_NORM);  // biased exponent minus one
    end
  end

  // Split into kept bits, guard and sticky, then round to nearest even.
  always_comb begin
    shifted  = {mag, {MAX_SH{1'b0}}} >> sh;
    kept     = shifted[WIDTH+MAX_SH-1 -: 24];
    guard    = shifted[WIDTH+MAX_SH-25];
    sticky   = |shifted[WIDTH+MAX_SH-26:0];
    round_up = guard && (sticky || kept[0]);
  end

  // Pack; anything at or above 2^128 is infinity.
  always_comb begin
    packed_val = {base_exp, 23'b0} + 31'(kept) + 31'(round_up);
    if (exp > EXP_MAX) packed_val = FP32_INF;
    fp = {sign, packed_val};
  end

endmodule
