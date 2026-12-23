// -----------------------------------------------------------------------------
// Purpose:
//   QUANT datapath: 32 FP32 values to one MX block (spec 4.2).
//
// Ports/Parameters:
//   clk       (in,  1)    : clock.
//   in_fp     (in,  1024) : FP32 values.
//   in_fmt    (in,  3)    : target format.
//   out_mx    (out, 256)  : element block, two clock edges after the inputs.
//   out_scale (out, 8)    : block scale, same timing.
//
// Operation:
//   S1 detects NaN/Inf, finds the largest magnitude with a comparator tree and
//   derives the scale. S2 quantizes all lanes. The top registers the result
//   once more (S3). Data registers have no reset: they are only observed when
//   the pipeline valid bit, which is reset, says so.
// -----------------------------------------------------------------------------
module mx_quant
  import mx_mac_pkg::*;
(
  input  logic                clk,
  input  logic [FP_BUS_W-1:0] in_fp,
  input  logic [2:0]          in_fmt,
  output logic [BUS_W-1:0]    out_mx,
  output logic [7:0]          out_scale
);

  localparam int ABS_W  = FP_W - 1;
  localparam int LEVELS = $clog2(BLOCK);
  localparam int FRAC_W = 23;

  logic [2*BLOCK-1:1][ABS_W-1:0] tree;
  logic [BLOCK-1:0]              lane_bad;
  logic [ABS_W-1:0]              amax;
  logic [$clog2(FRAC_W+1)-1:0]   frac_lz;
  logic signed [EXP_W-1:0]       p_max, emax, x;
  logic                          s1_bad_d, s1_bad_q;
  logic [7:0]                    s1_scale_d, s1_scale_q;
  logic [FP_BUS_W-1:0]           s1_fp_q;
  logic [2:0]                    s1_fmt_q;
  logic [BUS_W-1:0]              lane_code;

  // S1: leaves of the comparator tree. FP32 magnitudes order like integers.
  for (genvar i = 0; i < BLOCK; i++) begin : g_leaf
    assign tree[BLOCK + i] = in_fp[i*FP_W +: ABS_W];
    assign lane_bad[i]     = (in_fp[i*FP_W + FRAC_W +: 8] == 8'hFF);
  end

  // S1: internal nodes, node n takes the larger of nodes 2n and 2n+1.
  for (genvar lvl = 0; lvl < LEVELS; lvl++) begin : g_level
    for (genvar n = (1 << lvl); n < (2 << lvl); n++) begin : g_node
      assign tree[n] = (tree[2*n] > tree[2*n+1]) ? tree[2*n] : tree[2*n+1];
    end
  end

  assign amax     = tree[1];
  assign s1_bad_d = |lane_bad;

  mx_lzc #(.WIDTH(FRAC_W)) u_lzc (.value(amax[FRAC_W-1:0]), .count(frac_lz));

  // S1: largest exponent of the target format.
  always_comb begin
    unique case (in_fmt)
      FMT_E4M3:           emax = 12'sd8;
      FMT_E5M2:           emax = 12'sd15;
      FMT_E3M2:           emax = 12'sd4;
      FMT_E2M3, FMT_E2M1: emax = 12'sd2;
      default:            emax = 12'sd0;  // INT8
    endcase
  end

  // S1: scale = floor(log2 amax) - emax, clamped at -127, then biased.
  always_comb begin
    if (amax[ABS_W-1:FRAC_W] != 8'd0) begin
      p_max = $signed(EXP_W'(amax[ABS_W-1:FRAC_W])) - EXP_W'(SCALE_BIAS);
    end else begin
      // Subnormal maximum: the leading fraction bit sets the exponent.
      p_max = -12'sd127 - $signed(EXP_W'(frac_lz));
    end
    x = p_max - emax;
    if (x < -12'sd127) x = -12'sd127;

    if (s1_bad_d)         s1_scale_d = SCALE_NAN;
    else if (amax == '0)  s1_scale_d = 8'd0;
    else                  s1_scale_d = 8'(x + EXP_W'(SCALE_BIAS));
  end

  // S1 registers.
  always_ff @(posedge clk) begin
    s1_fp_q    <= in_fp;
    s1_fmt_q   <= in_fmt;
    s1_bad_q   <= s1_bad_d;
    s1_scale_q <= s1_scale_d;
  end

  // S2: one quantizer per lane.
  for (genvar i = 0; i < BLOCK; i++) begin : g_lane
    mx_quant_lane u_lane (
      .value (s1_fp_q[i*FP_W +: FP_W]),
      .scale (s1_scale_q),
      .fmt   (s1_fmt_q),
      .code  (lane_code[i*LANE_W +: LANE_W])
    );
  end

  // S2 registers; a block with NaN or Inf gives all-zero elements.
  always_ff @(posedge clk) begin
    out_mx    <= s1_bad_q ? '0 : lane_code;
    out_scale <= s1_scale_q;
  end

endmodule
