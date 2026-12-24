# OCP MX / FP8 MAC (`mx_mac_top`)

- Version: 1.1 (FROZEN)
- Date: 2026-12-23
- Status: Approved. Any change requires a version bump and a changelog entry.

## Changelog
| Version | Date | Change |
|---|---|---|
| 1.0 | 2026-12-23 | Initial frozen spec. |
| 1.1 | 2026-12-23 | Section 3: state the sign, exponent and mantissa bit positions of an element. Shorten the title. No behavior change. |

---

## 1. Goal and scope

One top module, `mx_mac_top`, performs three operations on 32-element blocks:

- **DOT:** dot product of two MX blocks, fused-accumulated into an FP32 accumulator.
- **QUANT:** 32 FP32 values to one MX block.
- **DEQ:** one MX block to 32 FP32 values.

Reference standard: OCP Microscaling Formats (MX) Specification v1.1. Where the standard leaves behavior implementation-defined, this spec decides. This spec is the only source of truth for arbitration.

Scope: synthesizable SystemVerilog RTL and simulation only. No synthesis, STA, FPGA, PPA, backend.

Out of scope for v1: backpressure, multiple accumulators, multi-PE arrays, FP16/BF16 outputs, `expAdj`, non-saturating FP8 conversion, other rounding modes. A BF16 input is handled by the host, which appends 16 zero bits to form FP32. Plain (non-MX) FP8 is obtained with scale 1.0 (`0x7F`).

## 2. Interface

Single clock domain, rising edge of `clk`. `BLOCK = 32` is a fixed `localparam`; the top has no configurable parameters.

| Port | Dir | Width | Description |
|---|---|---|---|
| `clk` | in | 1 | Clock |
| `rst_n` | in | 1 | Active-low reset. Asynchronous assert, de-assert synchronous to `clk` |
| `in_valid` | in | 1 | A new operation is presented in this cycle |
| `in_op` | in | 2 | 0 = DOT, 1 = QUANT, 2 = DEQ, 3 = reserved |
| `in_fmt_a` | in | 3 | Format of A (DOT, DEQ) or target format (QUANT) |
| `in_fmt_b` | in | 3 | Format of B (DOT only) |
| `in_acc_clr` | in | 1 | DOT only: 1 = use +0.0 instead of the accumulator |
| `in_a` | in | 256 | Block A, 32 lanes x 8 bit |
| `in_b` | in | 256 | Block B, 32 lanes x 8 bit |
| `in_xa` | in | 8 | UE8M0 scale of A |
| `in_xb` | in | 8 | UE8M0 scale of B |
| `in_fp` | in | 1024 | 32 FP32 values (QUANT only) |
| `out_valid` | out | 1 | Outputs are valid |
| `out_err` | out | 1 | Invalid operation; may be 1 only when `out_valid = 1` |
| `out_dot` | out | 32 | DOT result, FP32 |
| `out_mx` | out | 256 | QUANT element block |
| `out_scale` | out | 8 | QUANT scale |
| `out_fp` | out | 1024 | DEQ result, 32 FP32 values |

- Lane `i` of an 8-bit-per-lane bus is `[8i+7 : 8i]`. Lane `i` of an FP32 bus is `[32i+31 : 32i]`.
- When `out_valid = 1`, data outputs that do not belong to the operation are 0.
- When `out_valid = 0`, data outputs are not checked.
- Inputs not used by the presented operation are ignored. All inputs are ignored when `in_valid = 0`.
- There is no ready signal. Every operation presented with `in_valid = 1` (outside reset) is accepted.

## 3. Element and scale formats

An element is right-aligned in its 8-bit lane. Unused upper bits are ignored on inputs and are 0 on outputs.

For an element of width `w` (8, 6 or 4 bits), the sign bit is lane bit `w-1`, followed by the exponent field and then the mantissa field in bit 0 upward order: `[w-1]` = S, `[w-2 : m]` = E, `[m-1 : 0]` = M.

| `fmt` | Format | Bits (S, E, M) | Bias | emax | Largest value (code) | Special values |
|---|---|---|---|---|---|---|
| 0 | E4M3 | 1, 4, 3 | 7 | 8 | 448 (`0x7E`) | `E=15, M=7` is NaN; no Inf |
| 1 | E5M2 | 1, 5, 2 | 15 | 15 | 57344 (`0x7B`) | `E=31`: `M=0` is Inf, otherwise NaN |
| 2 | E3M2 | 1, 3, 2 | 3 | 4 | 28 (`0x1F`) | none |
| 3 | E2M3 | 1, 2, 3 | 1 | 2 | 7.5 (`0x1F`) | none |
| 4 | E2M1 | 1, 2, 1 | 1 | 2 | 6 (`0x07`) | none |
| 5 | INT8 | two's complement | - | 0 | 127/64 (`0x7F`) | `0x80` = -2.0 |
| 6, 7 | reserved | | | | | |

- Floating-point element with `m` mantissa bits: if `E = 0` the value is `(-1)^S * 2^(1-bias) * M/2^m` (subnormal), otherwise `(-1)^S * 2^(E-bias) * (1 + M/2^m)`.
- INT8 element: value = signed integer * 2^-6.
- Scale (UE8M0): `X = 2^(x-127)` for `x` in `0x00`..`0xFE`. `x = 0xFF` is NaN.

## 4. Arithmetic

### 4.1 DOT

`r = round_fp32(c + Xa * Xb * sum_{i=0..31}(a_i * b_i))`

- `c = +0.0` if `in_acc_clr = 1`, otherwise `c = acc`.
- Products, the sum and the addition of `c` are exact. There is exactly **one** rounding.
- `r` is written to both `out_dot` and `acc`.

Result selection, in priority order:

| # | Condition | Result |
|---|---|---|
| 1 | `in_xa` or `in_xb` is `0xFF` | NaN |
| 2 | Any element is NaN, or `c` is NaN | NaN |
| 3 | Any product is Inf * 0 (zero of either sign) | NaN |
| 4 | Both +Inf and -Inf occur among the products and `c` | NaN |
| 5 | +Inf or -Inf occurs | Inf with that sign |
| 6 | The exact value is zero | +0.0 (`0x00000000`) |
| 7 | Otherwise | Round to nearest, ties to even, to FP32 |

- NaN is always `0x7FC00000`.
- FP32 subnormals are produced and consumed exactly (no flush to zero).
- Overflow after rounding gives Inf with the sign of the value.
- A negative non-zero exact value that rounds to zero gives `0x80000000`.

### 4.2 QUANT (FP32 to MX, format `in_fmt_a`)

1. If any input is NaN or Inf: `out_scale = 0xFF` and all 32 elements are 0.
2. `amax = max |v_i|`, subnormals included.
3. If `amax = 0`: `out_scale = 0x00`. Otherwise `x = max(floor(log2(amax)) - emax, -127)` and `out_scale = x + 127`.
4. For each element, `q_i` = `|v_i| / 2^x` rounded to the nearest representable value of the format; on a tie, choose the code whose least significant bit is 0. (With `amax = 0`, every `q_i` is 0.)
5. A value above the largest finite value saturates to the largest value. QUANT never produces an Inf or NaN element.
6. The element keeps the sign of `v_i`, also when `q_i = 0` (negative zero). INT8 exception: the result is two's complement in the range -127..127; `0x80` is never produced and there is no negative zero.

### 4.3 DEQ (MX to FP32; uses `in_a`, `in_xa`, `in_fmt_a`)

- `in_xa = 0xFF`: all 32 outputs are `0x7FC00000`.
- NaN element: `0x7FC00000`. Inf element: Inf with its sign.
- Otherwise `Xa * a_i`. The product is always exact in FP32 unless it overflows, which gives Inf with its sign.
- A zero float element gives a zero of the same sign. A zero INT8 element gives +0.0.

### 4.4 Invalid operation

An operation is invalid if `in_op = 3`, or `in_fmt_a > 5`, or (`in_op = 0` and `in_fmt_b > 5`).

Response: `out_valid = 1`, `out_err = 1`, all data outputs 0, `acc` unchanged (even if `in_acc_clr = 1`).

## 5. Microarchitecture

A 3-stage pipeline that accepts one operation per cycle. The split of logic between stages is informative; latency and port behavior are normative. Internal signals are not an interface and are not verified directly.

| Stage | DOT | QUANT | DEQ |
|---|---|---|---|
| S1 | Decode 64 elements, 32 multipliers, special-value detection | NaN/Inf detection, max tree, scale | Decode |
| S2 | Adder tree, exponent sum | Shift and round 32 elements | Convert to FP32 |
| S3 | Add `acc`, normalize, round, write `acc` | Register outputs | Register outputs |

- One set of 32 unsigned 8x8 magnitude multipliers is shared by all element formats.
- The block sum (before scaling) is held in signed 70-bit fixed point with LSB = 2^-32, which covers the worst case (E5M2 x E5M2).
- The addition of `acc` must give the result of section 4.1 for any exponent distance (for example with an alignment window and a sticky bit).
- The only architecturally visible state is `acc` (32 bit). There is no FSM; the control state is the pipeline valid bits.

## 6. Timing

**Cycle numbering:** a signal "is 1 in cycle c" when it is 1 at the rising edge that **ends** cycle c. All ports use this convention.

An operation accepted in cycle `c` has `out_valid = 1` in exactly cycle `c+3`. Example: if `in_valid` is sampled 1 at edge E, `out_valid` is sampled 1 at edge E+3.

For every cycle outside reset: `out_valid(c+3) = in_valid(c)`, provided no reset occurs in cycles `c..c+3`. Results leave in acceptance order.

### 6.1 Single operation

| Cycle | `in_valid` | Work | `out_valid` |
|---|---|---|---|
| 0 | 1 | S1 | 0 |
| 1 | 0 | S2 | 0 |
| 2 | 0 | S3; `acc` updates at the edge ending this cycle | 0 |
| 3 | 0 | Outputs valid | 1 |
| 4 | 0 | Idle | 0 |

### 6.2 Back-to-back and accumulation

Example blocks (all MXFP4, other lanes 0): A lanes 0..3 = `0x3, 0xC, 0x1, 0x6`, `xa = 0x80`; B lanes 0..3 = `0x6, 0x4, 0xF, 0x2`, `xb = 0x7C`. Their block dot product is 0.75.

| Cycle | Input | `out_valid` | `out_dot` |
|---|---|---|---|
| 0 | DOT, `acc_clr = 1` | 0 | |
| 1 | DOT, `acc_clr = 0` | 0 | |
| 2 | QUANT | 0 | |
| 3 | DOT, `acc_clr = 0` | 1 | `0x3F400000` (0.75) |
| 4 | none | 1 | `0x3FC00000` (1.5) |
| 5 | none | 1 | 0 (QUANT result on `out_mx`/`out_scale`) |
| 6 | none | 1 | `0x40100000` (2.25) |
| 7 | none | 0 | |

- A DOT sees the `acc` written by the DOT immediately before it; no gap is required.
- QUANT, DEQ and invalid operations do not change `acc`.

### 6.3 Invalid operation

| Cycle | Input | `out_valid` | `out_err` |
|---|---|---|---|
| 0 | `in_op = 3` | 0 | 0 |
| 1, 2 | none | 0 | 0 |
| 3 | none | 1 | 1 |
| 4 | none | 0 | 0 |

Consecutive invalid operations give consecutive `out_err = 1` cycles.

### 6.4 Reset during operation

| Cycle | `rst_n` | `in_valid` | `out_valid` | State |
|---|---|---|---|---|
| 0 | 1 | 1 (DOT) | 0 | Accepted |
| 1 | 1 | 0 | 0 | In flight |
| 2 | 0 | 1 | 0 | Pipeline flushed, `acc = +0.0`, input ignored |
| 3 | 0 | 0 | 0 | The cycle-0 operation never appears |
| 4 | 1 | 1 (DOT) | 0 | Accepted normally |
| 7 | 1 | 0 | 1 | Result of the cycle-4 operation |

- While `rst_n = 0`: `out_valid = 0`, `out_err = 0`.
- After reset `acc = +0.0`, so the first DOT gives the same result with `in_acc_clr` 0 or 1.
- The first rising edge at which `rst_n = 1` can accept an operation.

## 7. Driving and observing through the top

| Target | Method |
|---|---|
| Exhaustive multiplier (65,536 pairs for 8-bit elements) | DOT with `in_acc_clr = 1`, `in_xa = in_xb = 0x7F`; one lane carries the pair, the other 31 lanes are code 0; rotate the lane. The product is exact in `out_dot` |
| Accumulation, NaN/Inf, overflow, underflow | DOT sequences, controlled through scales and elements |
| Element decoders | DEQ with `in_xa = 0x7F` |
| Quantizer | QUANT, read `out_mx` and `out_scale` |

A zero DOT result is always +0.0, so the sign of a zero product is not observable and is not a behavior to check.
