// -----------------------------------------------------------------------------
// Purpose:
//   Leading-zero counter used by the normalizers.
//
// Ports/Parameters:
//   WIDTH   (parameter)          : input width.
//   value   (in,  WIDTH)         : vector to inspect.
//   count   (out, $clog2(WIDTH+1)): number of zeros above the highest one;
//                                   WIDTH when value is zero.
//
// Operation:
//   Combinational priority scan from the least significant bit upwards, so the
//   highest set bit is assigned last and wins.
// -----------------------------------------------------------------------------
module mx_lzc #(
  parameter int WIDTH = 8
) (
  input  logic [WIDTH-1:0]           value,
  output logic [$clog2(WIDTH+1)-1:0] count
);

  localparam int CNT_W = $clog2(WIDTH + 1);

  // Priority scan: later iterations override earlier ones.
  always_comb begin
    count = CNT_W'(WIDTH);
    for (int i = 0; i < WIDTH; i++) begin
      if (value[i]) count = CNT_W'(WIDTH - 1 - i);
    end
  end

endmodule
