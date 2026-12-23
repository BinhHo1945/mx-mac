// -----------------------------------------------------------------------------
// Purpose:
//   Shared types, constants and the element decoder of the MX MAC.
//
// Ports/Parameters:
//   Package only, no ports.
//     BLOCK    : number of lanes per block.
//     LANE_W   : bits per element lane.
//     FP_W     : bits of an FP32 value.
//     SUM_W    : signed fixed-point block sum, LSB weight 2^-32.
//
// Operation:
//   decode_elem() turns any element format into one sign-magnitude form:
//     value = (-1)^sign * sig * 2^(exp - ELEM_EXP_BIAS)
//   with an unsigned integer significand. One common form lets a single set of
//   8x8 multipliers and one converter serve every format. Purely combinational.
// -----------------------------------------------------------------------------
package mx_mac_pkg;

  localparam int BLOCK  = 32;
  localparam int LANE_W = 8;
  localparam int FP_W   = 32;

  localparam int BUS_W    = BLOCK * LANE_W;
  localparam int FP_BUS_W = BLOCK * FP_W;

  // Block sum before scaling: 70 bits cover 32 products of E5M2 x E5M2.
  localparam int SUM_W = 70;

  // Element exponents are stored with this bias so that they are never negative.
  // Two biased exponents add up to the shift amount of a product inside the
  // block sum (LSB weight 2^-(2*ELEM_EXP_BIAS) = 2^-32).
  localparam int ELEM_EXP_BIAS = 16;
  localparam int ELEM_EXP_W    = 5;

  // Signed exponent of the floating-point datapath.
  localparam int EXP_W = 12;

  localparam logic [7:0]      SCALE_NAN  = 8'hFF;
  localparam int              SCALE_BIAS = 127;
  localparam logic [FP_W-1:0] FP32_QNAN  = 32'h7FC0_0000;
  localparam logic [FP_W-2:0] FP32_INF   = 31'h7F80_0000;  // without sign

  // Operation code on in_op.
  typedef enum logic [1:0] {
    OP_DOT   = 2'd0,
    OP_QUANT = 2'd1,
    OP_DEQ   = 2'd2,
    OP_RSVD  = 2'd3
  } op_e;

  // Element format codes; 6 and 7 are reserved.
  localparam logic [2:0] FMT_E4M3 = 3'd0;
  localparam logic [2:0] FMT_E5M2 = 3'd1;
  localparam logic [2:0] FMT_E3M2 = 3'd2;
  localparam logic [2:0] FMT_E2M3 = 3'd3;
  localparam logic [2:0] FMT_E2M1 = 3'd4;
  localparam logic [2:0] FMT_INT8 = 3'd5;
  localparam logic [2:0] FMT_LAST = FMT_INT8;

  // Decoded element.
  typedef struct packed {
    logic                  sign;
    logic [LANE_W-1:0]     sig;
    logic [ELEM_EXP_W-1:0] exp;
    logic                  nan;
    logic                  inf;
  } elem_t;

  // Decodes one right-aligned element; unused upper lane bits are ignored.
  // Subnormals use exponent field 1 with a cleared hidden bit. The constant
  // added to the exponent field is ELEM_EXP_BIAS - bias - mantissa_bits.
  function automatic elem_t decode_elem(input logic [LANE_W-1:0] code,
                                        input logic [2:0]        fmt);
    elem_t      e;
    logic [4:0] ef;    // exponent field, zero extended
    logic [4:0] ef_n;  // exponent field with subnormals mapped to 1

    e  = '0;
    ef = '0;
    unique case (fmt)
      FMT_E4M3: ef = {1'b0, code[6:3]};
      FMT_E5M2: ef = code[6:2];
      FMT_E3M2: ef = {2'b0, code[4:2]};
      FMT_E2M3: ef = {3'b0, code[4:3]};
      FMT_E2M1: ef = {3'b0, code[2:1]};
      default:  ef = '0;
    endcase
    ef_n = (ef == 5'd0) ? 5'd1 : ef;

    unique case (fmt)
      FMT_E4M3: begin
        e.sign = code[7];
        e.sig  = {4'b0, ef != 5'd0, code[2:0]};
        e.exp  = ef_n + 5'd6;
        e.nan  = (ef == 5'd15) && (code[2:0] == 3'd7);
      end
      FMT_E5M2: begin
        e.sign = code[7];
        e.sig  = {5'b0, ef != 5'd0, code[1:0]};
        e.exp  = ef_n - 5'd1;
        e.nan  = (ef == 5'd31) && (code[1:0] != 2'd0);
        e.inf  = (ef == 5'd31) && (code[1:0] == 2'd0);
      end
      FMT_E3M2: begin
        e.sign = code[5];
        e.sig  = {5'b0, ef != 5'd0, code[1:0]};
        e.exp  = ef_n + 5'd11;
      end
      FMT_E2M3: begin
        e.sign = code[5];
        e.sig  = {4'b0, ef != 5'd0, code[2:0]};
        e.exp  = ef_n + 5'd12;
      end
      FMT_E2M1: begin
        e.sign = code[3];
        e.sig  = {6'b0, ef != 5'd0, code[0]};
        e.exp  = ef_n + 5'd14;
      end
      FMT_INT8: begin
        // value = integer * 2^-6; 0x80 negates to magnitude 128.
        e.sign = code[7];
        e.sig  = code[7] ? (~code + 8'd1) : code;
        e.exp  = 5'd10;
      end
      default: e = '0;  // reserved formats only occur in invalid operations
    endcase
    return e;
  endfunction

endpackage
