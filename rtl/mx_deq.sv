// -----------------------------------------------------------------------------
// Purpose:
//   DEQ datapath: one MX block to 32 FP32 values (spec 4.3).
//
// Ports/Parameters:
//   clk    (in,  1)    : clock.
//   in_a   (in,  256)  : element block.
//   in_xa  (in,  8)    : block scale.
//   in_fmt (in,  3)    : element format.
//   out_fp (out, 1024) : result, valid two clock edges after the inputs.
//
// Operation:
//   S1 decodes all lanes and registers them; S2 converts them to FP32 and
//   registers the result. The top registers it once more (S3), which gives the
//   common latency of 3 cycles. Data registers have no reset: they are only
//   observed when the pipeline valid bit, which is reset, says so.
// -----------------------------------------------------------------------------
module mx_deq
  import mx_mac_pkg::*;
(
  input  logic                clk,
  input  logic [BUS_W-1:0]    in_a,
  input  logic [7:0]          in_xa,
  input  logic [2:0]          in_fmt,
  output logic [FP_BUS_W-1:0] out_fp
);

  elem_t [BLOCK-1:0]   s1_elem_d, s1_elem_q;
  logic [7:0]          s1_scale_q;
  logic [FP_BUS_W-1:0] s2_fp_d;

  // S1: decode every lane.
  always_comb begin
    for (int i = 0; i < BLOCK; i++) begin
      s1_elem_d[i] = decode_elem(in_a[i*LANE_W +: LANE_W], in_fmt);
    end
  end

  // S1 registers.
  always_ff @(posedge clk) begin
    s1_elem_q  <= s1_elem_d;
    s1_scale_q <= in_xa;
  end

  // S2: one converter per lane.
  for (genvar i = 0; i < BLOCK; i++) begin : g_lane
    mx_deq_lane u_lane (
      .elem  (s1_elem_q[i]),
      .scale (s1_scale_q),
      .fp    (s2_fp_d[i*FP_W +: FP_W])
    );
  end

  // S2 registers.
  always_ff @(posedge clk) begin
    out_fp <= s2_fp_d;
  end

endmodule
