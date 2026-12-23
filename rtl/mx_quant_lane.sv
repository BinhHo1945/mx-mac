// -----------------------------------------------------------------------------
// Purpose:
//   Quantizes one finite FP32 value with a given block scale (spec 4.2).
//
// Ports/Parameters:
//   value (in,  32) : FP32 input; Inf/NaN blocks are overridden outside.
//   scale (in,  8)  : UE8M0 scale code, 0x00..0xFE.
//   fmt   (in,  3)  : target format.
//   code  (out, 8)  : element, right-aligned, unused upper bits 0.
//
// Operation:
//   Combinational. q = |value| / 2^(scale-127). For a floating-point target
//   with m mantissa bits, q is rounded (ties to even) in units of
//   2^(k-m), k = max(floor(log2 q), 1-bias). The code is then
//   ((k + bias - 1) << m) + units, so a rounding carry moves into the exponent
//   field, and the code LSB equals the LSB of units. INT8 rounds in units of
//   2^-6. Results above the largest finite code saturate to it.
// -----------------------------------------------------------------------------
module mx_quant_lane
  import mx_mac_pkg::*;
(
  input  logic [FP_W-1:0]   value,
  input  logic [7:0]        scale,
  input  logic [2:0]        fmt,
  output logic [LANE_W-1:0] code
);

  localparam int SIG_W  = 24;
  localparam int CODE_W = 10;  // wide enough to detect saturation
  localparam int MAX_SH = 25;  // shifts beyond this always round to zero

  logic [SIG_W-1:0]        sig, sig_n;
  logic [4:0]              lz;
  logic signed [EXP_W-1:0] p;          // floor(log2 |value|)
  logic signed [EXP_W-1:0] lq;         // floor(log2 q)
  logic signed [EXP_W-1:0] k, k_min;
  logic signed [EXP_W-1:0] sh_full;
  logic [4:0]              sh;
  logic [2:0]              mant_w;
  logic signed [EXP_W-1:0] bias;
  logic [CODE_W-1:0]       max_code, mag_code, units;
  logic [LANE_W-1:0]       sat_code;
  logic [SIG_W+MAX_SH-1:0] shifted;
  logic                    guard, sticky, is_int;

  // Per-format constants.
  always_comb begin
    is_int = (fmt == FMT_INT8);
    unique case (fmt)
      FMT_E4M3: begin mant_w = 3'd3; bias = 12'sd7;  max_code = 10'h07E; end
      FMT_E5M2: begin mant_w = 3'd2; bias = 12'sd15; max_code = 10'h07B; end
      FMT_E3M2: begin mant_w = 3'd2; bias = 12'sd3;  max_code = 10'h01F; end
      FMT_E2M3: begin mant_w = 3'd3; bias = 12'sd1;  max_code = 10'h01F; end
      FMT_E2M1: begin mant_w = 3'd1; bias = 12'sd1;  max_code = 10'h007; end
      default:  begin mant_w = 3'd0; bias = 12'sd1;  max_code = 10'h07F; end
    endcase
  end

  // Significand; subnormal inputs are normalized so that lq is exact.
  always_comb begin
    sig = {value[30:23] != 8'd0, value[22:0]};
  end

  mx_lzc #(.WIDTH(SIG_W)) u_lzc (.value(sig), .count(lz));

  // Exponent of q and the right shift that leaves "units" above the point.
  always_comb begin
    sig_n = sig << lz;
    p = $signed(EXP_W'((value[30:23] == 8'd0) ? 8'd1 : value[30:23]))
        - EXP_W'(SCALE_BIAS) - $signed(EXP_W'(lz));
    lq    = p - $signed(EXP_W'(scale)) + EXP_W'(SCALE_BIAS);
    k_min = 12'sd1 - bias;
    k     = (lq > k_min) ? lq : k_min;
    // INT8: units of 2^-6. Floating point: units of 2^(k - mant_w).
    if (is_int) sh_full = 12'sd17 - lq;
    else        sh_full = 12'sd23 - $signed(EXP_W'(mant_w)) + (k - lq);
    sh = (sh_full > EXP_W'(MAX_SH)) ? 5'(MAX_SH) : sh_full[4:0];
  end

  // Round to nearest, ties to even, and assemble the magnitude code.
  always_comb begin
    shifted = {sig_n, {MAX_SH{1'b0}}} >> sh;
    units   = CODE_W'(shifted[SIG_W+MAX_SH-1:MAX_SH]);
    guard   = shifted[MAX_SH-1];
    sticky  = |shifted[MAX_SH-2:0];
    units   = units + CODE_W'(guard && (sticky || units[0]));

    if (is_int) mag_code = units;
    else        mag_code = (CODE_W'(k + bias - 12'sd1) << mant_w) + units;

    if (sig == '0)                 sat_code = '0;
    else if (mag_code > max_code)  sat_code = max_code[LANE_W-1:0];
    else                           sat_code = mag_code[LANE_W-1:0];
  end

  // Attach the sign: two's complement for INT8 (no negative zero), otherwise
  // the sign bit of the format, kept also for a zero magnitude.
  always_comb begin
    code = sat_code;
    unique case (fmt)
      FMT_E4M3, FMT_E5M2: code[7] = value[31];
      FMT_E3M2, FMT_E2M3: code[5] = value[31];
      FMT_E2M1:           code[3] = value[31];
      default: if (value[31]) code = ~sat_code + 8'd1;
    endcase
  end

endmodule
