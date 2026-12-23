# Verification Plan: OCP MX / FP8 MAC

## 1. Purpose and scope

This plan verifies the port-visible behavior of `mx_mac_top` against
`docs/SPEC.md` version 1.0.  Verification is black-box only: tests drive and
observe top-level ports, and black-box assertions use top-level ports only.
The plan covers DOT, QUANT, DEQ, invalid operations, the architecturally
visible accumulator, reset, timing, ordering, and throughput.  Internal stage
partitioning and the implementation of the shared multiplier are not checked
directly.

The environment consists of one plain-SystemVerilog testbench (`dv/tb_top.sv`),
a bit-accurate Python model and vector generator, black-box SVA, manual
coverage counters, a Make-based run flow, and a regression/coverage merge
script.  Generated vectors and simulator outputs are kept under `sim_out/`.

## 2. References and assumptions

| Item | Reference | Verification interpretation |
|---|---|---|
| Functional behavior | SPEC sections 1-4 | The Python model is independently written from these rules and is the numerical oracle. |
| Acceptance and latency | SPEC sections 2, 5-7 | Every accepted request gets exactly one response three rising-edge cycles later, except when reset flushes it. |
| Formats | SPEC section 3 | All six legal element formats, scale encodings, subnormals, zeros, infinities, NaNs, reserved encodings, and unused lane bits are covered. |
| Reset | SPEC section 6.4 | Reset assertion is asynchronous; de-assertion is driven at a negedge so the following rising edge is the first eligible acceptance edge. |
| Testbench timing | DV instructions and testbench template | Each vector row describes the cycle ending at the next rising edge. The driver changes inputs at negedge and the scoreboard samples settled ports 1 ns later, before that rising edge. A request in row c is checked in row c+3. The SVA samples independently at the rising edge. T02, T04, T19 and T20 exercise the examples in SPEC sections 6.1–6.4. |

No RTL internals, hierarchy, or source files under `rtl/` are inspected. The
RTL is compiled only through `rtl/rtl.f`.

## 3. Verification architecture

### 3.1 Golden model and vectors

`dv/model/mx_model.py` will decode every element format, decode UE8M0 scales,
perform exact DOT arithmetic, apply the specified special-value priority, and
round to FP32 round-to-nearest ties-to-even. It will model FP32 input bits,
including subnormals, signed zero, infinities, and canonical NaN behavior;
host floating-point arithmetic is not accepted as the sole oracle for exact
arithmetic.

The model will implement QUANT scale selection, format-specific nearest-code
selection with even-code ties, saturation, signed zero, and INT8's exceptional
rules. It will emit transaction and expected-response vector files for the
testbench. Unit tests under `dv/model/tests/` will establish the model before
RTL comparisons.

### 3.2 Testbench

`dv/tb_top.sv` is the only testbench and exposes tests through `+TEST=Tnn`.
The generator places each expected response three rows after its request and
flushes the response queue on reset. The testbench compares valid and error
on every cycle and all payload bits on valid cycles. It reports numbered
cycles and accepted/observed counts. A separate T23 run flips one bit of the
expected DOT result after the vector is read and requires exactly one mismatch.
T21 and T22 combine seeded Python numerical vectors with SystemVerilog
`$urandom` on ports unused by the operation. The printed seed initializes
both sources; unused values can vary between simulator implementations.

### 3.3 Assertions and coverage

`dv/mx_mac_sva.sv` contains only port-level concurrent assertions. Assertions
check reset output quiescence, fixed latency, acceptance order, `out_err`
qualification, invalid response shape, and valid-response output exclusivity.
Manual counters collect request/response operation mixes, legal/invalid
formats, reset interruption point, pipeline occupancy, accumulator path,
element/scale/special-value bins, rounding bins, and cross bins calculated by
the model. `dv/run_regression.py` merges JSON counters across seeds and reports
stimulus coverage separately from coverage in cases with no scoreboard errors.

## 4. Test matrix

Each test is independently selectable. “Model” means all expected values come
from the bit-accurate vector generator; it never means calculation in RTL or
testbench logic.

| ID | Test | Stimulus and checks | Spec |
|---|---|---|---|
| T01 | Smoke and reset | Empty pipeline, asynchronous reset assertion, synchronous release, output quiescence, first accepted DOT with both accumulator-clear values. | 2, 6.1, 6.4 |
| T02 | Fixed latency/order | Single DOT, QUANT, DEQ, and invalid request separated by bubbles; require response exactly at c+3 and no spurious valid. | 2, 5, 6 |
| T03 | Full-throughput mixed stream | Long back-to-back mixed legal/invalid sequence, bubbles, and all output-zero-on-other-operation checks; scoreboard verifies FIFO response order. | 2, 5, 6.2 |
| T04 | DOT timing example | Reproduce the section 6.2 0.75/1.5/QUANT/2.25 sequence exactly, including no-gap accumulator forwarding. | 4.1, 6.2 |
| T05 | Exhaustive element pairs | For each legal A/B format pair, run all 65,536 8-bit code pairs in one rotating active lane with unit scales and cleared accumulator; compare exact DOT FP32 product. | 3, 4.1, 7 |
| T06 | DOT format decoding | Directed representatives for every normal, subnormal, zero sign, maximum finite, NaN, and Inf encoding in all legal formats; sweep inactive lane garbage bits. | 2, 3, 4.1 |
| T07 | DOT scale boundaries | `xa`/`xb` at 00, 01, 7E, 7F, 80, FE, FF; exact underflow to signed FP32 zero, FP32 subnormal, normal boundary, and overflow. | 3, 4.1 |
| T08 | DOT special priority | Scale NaN over all other conditions; element NaN and accumulator NaN; Inf×zero; opposite infinities; one-sign infinity; canonical NaN and signs. | 4.1 |
| T09 | DOT rounding | Exact half-ULP ties with even and odd retained LSB, just-below/just-above ties, cancellation, sticky-bit alignment, positive/negative overflow, and signed underflow to zero. | 4.1 |
| T10 | DOT accumulation | Clear/no-clear sequencing, positive/negative cancellation, accumulator subnormal, accumulator Inf/NaN, far exponent alignment, every-other-cycle DOTs, and mixed non-DOT insertion. | 4.1, 5, 6.2 |
| T11 | DEQ all formats | Decode all 256 raw codes per legal format at unit scale. Compare every 32-bit output lane and all inactive output groups. Unused element bits on input are varied by the raw code sweep. | 2, 3, 4.3, 7 |
| T12 | DEQ scales and specials | All 256 raw codes crossed with all 256 scales for each format, covering scale NaN precedence, canonical NaN, both Inf signs, signed zero, exact FP32 subnormals and overflow. | 3, 4.3 |
| T13 | QUANT basic scale | All-zero positive/negative inputs, single-lane powers of two, block amax selection, ties in max magnitude, scale clamp at -127, largest finite threshold. | 4.2 |
| T14 | QUANT format sweep | Every legal target format with representative signed normals, subnormals, extrema, saturation, and all 32 lanes independently checked. | 3, 4.2 |
| T15 | QUANT rounding | Midpoint between adjacent representable codes with even/odd code LSB, values just around midpoint, subnormal/zero midpoint, sign symmetry, and saturation boundary. | 4.2 |
| T16 | QUANT special input | NaN and both Infs in every lane position and with otherwise arbitrary lanes; require scale FF and all-zero element block. | 4.2 |
| T17 | INT8 semantics | Exhaustive relevant scaled inputs around -127..127, ensure `80` is never emitted, no negative-zero output, correct two's-complement DEQ and saturation. | 3, 4.2, 4.3 |
| T18 | Ignored inputs | For each operation, vary unused ports and unused upper lane bits while holding used inputs fixed; results and accumulator behavior must remain unchanged. | 2 |
| T19 | Invalid operations | `in_op=3`, reserved A format for all operations, reserved B format for DOT, consecutive invalids, data all zero, `out_err=1` only with valid, accumulator unchanged. | 4.4, 6.3 |
| T20 | Reset interruption | Assert reset with operations at each of the three pipeline ages and on a would-be response; flush pipeline, suppress input during reset, clear accumulator, then verify first post-reset operation. | 6.4 |
| T21 | Random-lite numerical regression | Seeded legal directed-random blocks for every op/format, varied lane patterns/scales/accumulator history; vectors and coverage are retained by seed. | 2-7 |
| T22 | Long stress regression | Thousands of back-to-back and bubble cycles mixing all legal operations, invalids, and reset epochs; compare every response and coverage closure. | 2-7 |
| T23 | Checker self-test | Deliberately alter one expected output after vector loading; require one reported mismatch and a failing simulation summary, then restore normal mode. | DV infrastructure |

## 5. Detailed functional coverage targets

### 5.1 Elements and scales

- Each format 0 through 5 is hit for A, B, DEQ, and QUANT target use; reserved
  values 6 and 7 are hit in every applicable invalid-op path.
- For every floating-point format, bins include positive/negative zero,
  smallest/largest subnormal, smallest normal, representative normals, largest
  finite, every NaN encoding, and every infinity encoding where supported.
- INT8 bins include 80, 81, FF, 00, 01, 7F, sign transitions, and all values
  used in the exhaustive DOT and DEQ campaigns.
- UE8M0 bins include 00, 01, 7E, 7F, 80, FE, and FF for A and B independently,
  including cross-products that exercise extreme result exponent ranges.

### 5.2 DOT numerical and state coverage

- Product classifications: finite nonzero, positive/negative zero, NaN,
  positive/negative infinity, and Inf×zero.
- Reduction classifications: finite, exact zero, one infinity sign, both
  infinity signs, NaN from element, NaN from scale, and NaN from accumulator.
- Final rounding classifications: exact, below half, half-even-down,
  half-even-up, above half, normal/subnormal boundary, underflow, overflow,
  positive zero, and negative zero before the exact-zero canonicalization rule.
  T09 also discriminates single rounding from a rounded block sum followed by
  accumulator cancellation. The signed-zero rule for exact zero in §7 is
  scoped to observing zero products. Negative nonzero underflow follows §4.1.
- Accumulator source: reset value, explicit clear, preceding DOT with no gap,
  preceding DOT separated by other operations, unchanged across QUANT/DEQ, and
  unchanged across invalid operation/reset flush semantics.

### 5.3 QUANT and DEQ coverage

- QUANT scale outcomes: FF special, 00 all-zero, clamped minimum exponent,
  regular low/mid/high exponents, and the format-specific largest reachable
  scale. SPEC §4.2 gives a maximum code of 254 minus the format's emax because
  the largest finite FP32 input has floor(log2(amax)) = 127.
- Quantization outcomes per format: positive/negative finite code, positive and
  negative zero where allowed, subnormal, normal, maximum finite, saturation,
  ties selecting both even alternatives, and INT8 exclusions.
- DEQ outcomes: canonical NaN, signed Inf, signed float zero, positive INT8
  zero, finite normal, finite subnormal, and signed FP32 overflow.

### 5.4 Protocol coverage and closure

- Input traffic covers one request, bubbles, runs of two/three/four+, and long
  full-rate streams for every operation pair transition.
- Pipeline occupancy bins cover empty, one, two, and three in-flight requests;
  output valid/invalid transitions and consecutive error responses are counted.
- Reset is asserted while pipeline is empty and at each in-flight age; release
  accepts a request at the first eligible rising edge.
- Required cross coverage includes operation×format, DOT-format-A×format-B,
  operation×scale-class, operation×special-class, QUANT-format×rounding-class,
  DEQ-format×element-class, invalid-reason×accumulator-state, and
  reset-age×traffic-pattern.

Coverage is complete when every reachable planned bin/cross is hit. Any
unreachable bin requires a documented spec-based rationale; coverage is never
waived merely because a random seed did not reach it.

The regression enforces the following closure gates for the defined campaigns:
36 DOT pair shards with 65,536 accepted raw pairs each, every DEQ format/code
and format/scale combination with the exact DEQ block totals, each legal
operation/format, all operation transitions and pipeline depths, directed
reset age/occupancy bins, DOT product and precedence bins, both FP32 result
signs where applicable, QUANT rounding/scale/special bins per format, and
invalid reason crossed with representative accumulator states. Coverage JSON
also retains the detailed result-class histograms for review.

## 6. Assertion plan

Assertions are disabled while reset is asserted and use a sampled input-valid
history to prove the three-cycle response relationship when reset has remained
inactive. They check:

1. `out_valid` and `out_err` are zero throughout reset.
2. A reset-free accepted request produces exactly one valid response three
   cycles later; no response can appear without such a request.
3. `out_err` implies `out_valid`; an invalid response has error asserted and
   all data ports zero.
4. On every valid DOT response, `out_mx`, `out_scale`, and `out_fp` are zero;
   similarly, non-selected output groups are zero for QUANT and DEQ.
5. Response ordering follows acceptance ordering under consecutive requests.

Numerical equality remains in the testbench scoreboard, because port-only SVA
does not reproduce the full bit-exact arithmetic model.

## 7. Regression and sign-off

Run `make -C dv regress` from the repository root in MSYS2. This runs pytest,
generates vector files, compiles through `rtl/rtl.f` and executes Questa Starter
in batch mode. T05 uses 36 independent shards of 65,536 raw pairs. T21 uses
seeds 1–10. T23 runs once with intact expectations and once with the checker
mutation. Generated vectors, logs, coverage JSON and the run summary are in
`sim_out/regress/`. The latest summary is also copied to `dv/results/summary.md`.

To reproduce a campaign, run `python dv/run_regression.py --out sim_out/repro
--test 9` from the repository root. For one T05 shard, generate it from the
`dv/` directory with `python -m model.gen_vectors ../sim_out/pair.hex --test 5
--pair 0 1` and select it using `+TEST=T05 +SEED=1 +VECTORS=<path>`.

Sign-off requires all of the following:

- Python model unit tests pass.
- `tb_top.sv` and black-box SVA compile in Questa Starter.
- Each regression test reports `ALL TESTS PASSED`; there are no timeout,
  assertion, checker, or scoreboard failures.
- T23 proves a deliberately corrupted expected value is detected.
- Planned functional and protocol coverage is closed or each exception is
  documented with a SPEC section rationale.
- Any RTL mismatch is reproducible and recorded in `bug_reports/BUG-NNN.md`
  with test, seed, SPEC section, stimulus, expected/observed value, and cycle.

## 8. Deliverables and milestones

1. This plan and the ignore policy.
2. RTL-independent vector generation, scoreboard, and assertion infrastructure.
3. One real-RTL Questa smoke test.
4. Golden model and pytest unit suite.
5. Directed testbench, SVA, counters, and deterministic vector generation.
6. Exhaustive, random-lite, regression, coverage summary, and bug reports as
   applicable.
