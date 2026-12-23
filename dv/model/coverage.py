"""Collect spec-level stimulus and expected-response coverage.

Parameters:
    Coverage keys describe observable operations, formats, state and results.
Operation:
    The regression reports exercised bins separately from passing-run bins.
"""

from fractions import Fraction

from .mx_model import FORMATS, decode_element, decode_fp32, floor_log2, lane_word, positive_codes


# Classify raw element codes using the format width before inspecting fields.
def element_class(fmt, code):
    decoded = decode_element(fmt, code)
    sign = "-" if decoded.negative else "+"
    if decoded.kind != "finite":
        return decoded.kind + sign if decoded.kind == "inf" else "nan"
    if not decoded.value:
        return "zero" + sign
    if fmt == 5:
        return "int8" + sign
    e_bits, m_bits, _, _ = FORMATS[fmt]
    exponent = (code >> m_bits) & ((1 << e_bits) - 1)
    return ("normal" if exponent else "subnormal") + sign


# Label each FP32 result, including signed zero and subnormals.
def fp_class(bits):
    exp = (bits >> 23) & 255
    fraction = bits & 0x7FFFFF
    sign = "-" if bits >> 31 else "+"
    if exp == 255:
        return "nan" if fraction else "inf" + sign
    if exp == 0:
        return ("subnormal" if fraction else "zero") + sign
    return "normal" + sign


# Count exact RNE position using the FP32 spacing at the magnitude being rounded.
def dot_round_class(value):
    if not value:
        return "exact-zero"
    exponent = max(-126, floor_log2(abs(value)))
    grid = abs(value) / Fraction(2) ** (exponent - 23)
    whole = grid.numerator // grid.denominator
    remain = grid - whole
    if not remain:
        return "exact"
    if remain == Fraction(1, 2):
        return "tie-up" if whole % 2 else "tie-down"
    return "above-half" if remain > Fraction(1, 2) else "below-half"


# Preserve product-class observations separately from reduction precedence.
def dot_bins(bins, req, acc, output):
    c = decode_fp32(0 if req.clear else acc)
    infinities = {c.negative} if c.kind == "inf" else set()
    total = Fraction(0)
    nan = invalid_product = False
    for lane in range(32):
        a = decode_element(req.fa, lane_word(req.a, lane))
        b = decode_element(req.fb, lane_word(req.b, lane))
        negative = a.negative != b.negative
        if "nan" in (a.kind, b.kind):
            kind = "nan"
            nan = True
        elif "inf" in (a.kind, b.kind):
            if a.value == 0 or b.value == 0:
                kind = "inf-times-zero"
                invalid_product = True
            else:
                kind = "inf-" if negative else "inf+"
                infinities.add(negative)
        else:
            value = a.value * b.value
            kind = "finite" if value else ("zero-" if negative else "zero+")
            total += value
        bins[f"dot.product.{kind}"] += 1
    if 255 in (req.xa, req.xb):
        reason = "scale-nan"
    elif nan or c.kind == "nan":
        reason = "element-nan" if nan else "acc-nan"
    elif invalid_product:
        reason = "inf-times-zero"
    elif infinities:
        reason = "both-infinity-signs" if len(infinities) == 2 else "single-infinity-sign"
    else:
        exact = c.value + total * Fraction(2) ** (req.xa + req.xb - 254)
        reason = "exact-zero" if not exact else "finite"
        bins[f"dot.round.{dot_round_class(exact)}"] += 1
        if exact and fp_class(output).startswith(("zero", "inf")):
            kind = "underflow" if output & 0x7FFFFFFF == 0 else "overflow"
            bins[f"dot.round.{kind}"] += 1
        if abs(exact) == Fraction(2) ** -126:
            bins["dot.round.normal-boundary"] += 1
    bins[f"dot.reduction.{reason}"] += 1


# Count ties and saturation on the actual block-selected QUANT scale.
def quant_bins(bins, req, mx, scale):
    lanes = [decode_fp32(lane_word(req.fp, i, 32)) for i in range(32)]
    if scale == 255:
        for lane in lanes:
            if lane.kind != "finite":
                bins[f"quant.special.{req.fa}.{lane.kind}"] += 1
        return
    scale_value = Fraction(2) ** (scale - 127)
    values = positive_codes(req.fa)
    amax = max(abs(lane.value) for lane in lanes)
    emax = FORMATS[req.fa][3] if req.fa < 5 else 0
    scale_class = "all-zero" if not amax else "clamped" if floor_log2(amax) - emax < -127 else "regular"
    bins[f"quant.scale-class.{req.fa}.{scale_class}"] += 1
    for i, lane in enumerate(lanes):
        raw = lane_word(mx, i)
        bins[f"quant.result.{req.fa}.{element_class(req.fa, raw)}"] += 1
        if req.fa == 5:
            assert raw != 128, "INT8 saturation must never emit 0x80"
        code = abs(raw if raw < 128 else raw - 256) if req.fa == 5 else raw & (2 ** (len(values) - 1).bit_length() - 1)
        scaled = abs(lane.value) / scale_value
        if scaled > values[-1]:
            rounding = "saturate"
        elif scaled == values[code]:
            rounding = "exact"
        else:
            below = scaled < values[code]
            adjacent = code - 1 if below else code + 1
            assert 0 <= adjacent < len(values)
            tie = scaled * 2 == values[code] + values[adjacent]
            rounding = ("tie-up" if below else "tie-down") if tie else ("up" if below else "down")
        bins[f"quant.round.{req.fa}.{rounding}"] += 1


# Use history to bin pipeline traffic without looking into DUT hierarchy.
def observe(bins, req, expected, response, acc, history, pair):
    bins["cycles"] += 1
    bins[f"response.{response[0]}.{response[1]}"] += 1
    pending = []
    for age, previous in enumerate(reversed(history), 1):
        if not previous.rst or age > 3:
            break
        if previous.valid:
            pending.append(age)
    bins[f"occupancy.{len(pending)}"] += 1
    if not req.rst:
        for age in pending or [0]:
            bins[f"reset.age.{age}.occupancy.{len(pending)}"] += 1
        bins[f"reset.valid.{req.valid}"] += 1
        return
    if not req.valid:
        bins["bubble"] += 1
        return
    if history and history[-1].rst and history[-1].valid:
        bins[f"transition.{history[-1].op}.{req.op}"] += 1
    if expected[1]:
        acc_class = fp_class(acc)
        for key, applies in (("op", req.op == 3), ("fa", req.fa > 5),
                             ("fb", req.op == 0 and req.fb > 5)):
            if applies:
                bins[f"invalid.{key}.{acc_class}"] += 1
        return
    bins[f"format.{req.op}.{req.fa}"] += 1
    if req.op == 0:
        bins[f"dot.pair.{req.fa}.{req.fb}"] += 1
        bins[f"dot.scales.{req.xa}.{req.xb}"] += 1
        bins[f"dot.result.{fp_class(expected[2])}"] += 1
        source = "clear" if req.clear else "reset" if not pending else "history"
        bins[f"dot.acc.{source}.{fp_class(acc)}"] += 1
        if pair is None:
            dot_bins(bins, req, acc, expected[2])
    elif req.op == 1:
        bins[f"quant.scale.{req.fa}.{expected[4]}"] += 1
        quant_bins(bins, req, expected[3], expected[4])
    else:
        bins[f"deq.scale.{req.fa}.{req.xa}"] += 1
        for lane in range(32):
            code = lane_word(req.a, lane)
            result = lane_word(expected[5], lane, 32)
            bins[f"deq.code.{req.fa}.{code}"] += 1
            bins[f"deq.cross.{req.fa}.{element_class(req.fa, code)}.{fp_class(result)}"] += 1
