"""Bit-oriented reference helpers for the OCP MX / FP8 MAC verification flow.

Purpose:
    Predict the DOT, QUANT and DEQ results from SPEC sections 2–4.

Operation:
    Finite values are represented as fractions so product and reduction tests
    do not depend on host floating-point behavior. Packed buses are unsigned
    integers with lane zero at the LSB. The model has no cycle timing.
"""

from dataclasses import dataclass
from bisect import bisect_left
from fractions import Fraction
from functools import lru_cache
from typing import Literal


Kind = Literal["finite", "inf", "nan"]


@dataclass(frozen=True)
class Decoded:
    """One decoded element or scale with an exact finite value when applicable."""

    kind: Kind
    value: Fraction | None = None
    negative: bool = False


FORMATS = {
    0: (4, 3, 7, 8),
    1: (5, 2, 15, 15),
    2: (3, 2, 3, 4),
    3: (2, 3, 1, 2),
    4: (2, 1, 1, 2),
}
NAN = 0x7FC00000
INF = 0x7F800000
SIGN = 0x80000000


@lru_cache(maxsize=1536)
def decode_element(fmt: int, code: int) -> Decoded:
    """Decode an 8-bit lane according to SPEC section 3.

    Args:
        fmt: Legal format number 0 through 5.
        code: Low eight lane bits; upper caller bits are intentionally ignored.

    Returns:
        A finite exact fraction, infinity, or NaN classification.
    """
    code &= 0xFF
    if fmt == 5:
        signed = code if code < 0x80 else code - 0x100
        return Decoded("finite", Fraction(signed, 64), signed < 0)
    if fmt not in FORMATS:
        raise ValueError(f"reserved format {fmt}")

    e_bits, m_bits, bias, _ = FORMATS[fmt]
    sign = bool(code & (1 << (e_bits + m_bits)))
    exponent = (code >> m_bits) & ((1 << e_bits) - 1)
    mantissa = code & ((1 << m_bits) - 1)
    max_exp = (1 << e_bits) - 1

    if fmt == 0 and exponent == max_exp and mantissa == (1 << m_bits) - 1:
        return Decoded("nan")
    if fmt == 1 and exponent == max_exp:
        return Decoded("inf", negative=sign) if mantissa == 0 else Decoded("nan")

    if exponent == 0:
        magnitude = Fraction(mantissa, 1 << m_bits) * Fraction(2) ** (1 - bias)
    else:
        magnitude = Fraction((1 << m_bits) + mantissa, 1 << m_bits) * Fraction(2) ** (exponent - bias)
    return Decoded("finite", -magnitude if sign else magnitude, sign)


def decode_scale(code: int) -> Decoded:
    """Decode a UE8M0 scale from SPEC section 3, preserving the NaN encoding."""
    code &= 0xFF
    if code == 0xFF:
        return Decoded("nan")
    return Decoded("finite", Fraction(2) ** (code - 127))


def lane_word(bus: int, lane: int, width: int = 8) -> int:
    """Return lane i from a packed little-lane-first bus as defined in section 2."""
    if not 0 <= lane < 32:
        raise ValueError(f"lane out of range: {lane}")
    return (bus >> (lane * width)) & ((1 << width) - 1)


def is_invalid(op: int, fmt_a: int, fmt_b: int) -> bool:
    """Implement invalid operation qualification from SPEC section 4.4."""
    return op == 3 or fmt_a > 5 or (op == 0 and fmt_b > 5)


# Decode fields directly so signed zero and special encodings are retained.
def decode_fp32(bits: int) -> Decoded:
    negative = bool(bits & SIGN)
    exponent = (bits >> 23) & 0xFF
    fraction = bits & 0x7FFFFF
    if exponent == 255:
        return Decoded("nan") if fraction else Decoded("inf", negative=negative)
    significand = ((1 << 23) | fraction) if exponent else fraction
    value = Fraction(significand) * Fraction(2) ** (max(1, exponent) - 150)
    return Decoded("finite", -value if negative else value, negative)


# Derive the candidate from integer widths and correct for a ratio below it.
def floor_log2(value: Fraction) -> int:
    exponent = value.numerator.bit_length() - value.denominator.bit_length()
    return exponent - (value < Fraction(2) ** exponent)


# Round exact ratios by comparing the remainder to half the denominator.
def round_even(value: Fraction) -> int:
    quotient, remainder = divmod(value.numerator, value.denominator)
    return quotient + (2 * remainder > value.denominator or
                       (2 * remainder == value.denominator and quotient % 2 == 1))


# Round once on the FP32 grid, including the shared subnormal spacing.
def encode_fp32(value: Fraction, negative_zero: bool = False) -> int:
    sign = SIGN if value < 0 or (not value and negative_zero) else 0
    if not value:
        return sign
    exponent = max(-126, floor_log2(abs(value)))
    significand = round_even(abs(value) / Fraction(2) ** (exponent - 23))
    if significand == 1 << 24:
        exponent += 1
        significand >>= 1
    if exponent > 127:
        return sign | INF
    if significand < 1 << 23:
        return sign | significand
    return sign | ((exponent + 127) << 23) | (significand - (1 << 23))


# Combine the exact block sum and prior FP32 result before any rounding.
def dot(fmt_a: int, fmt_b: int, a: int, b: int, xa: int, xb: int, acc: int = 0) -> int:
    c = decode_fp32(acc)
    if xa == 255 or xb == 255 or c.kind == "nan":
        return NAN
    infinities = {c.negative} if c.kind == "inf" else set()
    total = Fraction(0)
    while a or b:
        left = decode_element(fmt_a, a & 255)
        right = decode_element(fmt_b, b & 255)
        a >>= 8
        b >>= 8
        if left.kind == "nan" or right.kind == "nan":
            return NAN
        if left.kind == "inf" or right.kind == "inf":
            if left.value == 0 or right.value == 0:
                return NAN
            infinities.add(left.negative != right.negative)
        elif left.value and right.value:
            total += left.value * right.value
    if len(infinities) == 2:
        return NAN
    if infinities:
        return INF | (SIGN if True in infinities else 0)
    return encode_fp32(c.value + total * Fraction(2) ** (xa + xb - 254))


# Cache the monotonic positive codebook so ties use encoding parity.
@lru_cache(maxsize=6)
def positive_codes(fmt: int) -> tuple[Fraction, ...]:
    last = (0x7E, 0x7B, 0x1F, 0x1F, 0x07, 0x7F)[fmt]
    return tuple(decode_element(fmt, code).value for code in range(last + 1))


# Apply one scale to the whole block and preserve each lane's input sign.
def quant(fmt: int, fp: int) -> tuple[int, int]:
    lanes = [decode_fp32(lane_word(fp, lane, 32)) for lane in range(32)]
    if any(lane.kind != "finite" for lane in lanes):
        return 0, 255
    amax = max(abs(lane.value) for lane in lanes)
    emax = FORMATS[fmt][3] if fmt < 5 else 0
    x = max(floor_log2(amax) - emax, -127) if amax else -127
    scale = Fraction(2) ** x
    values = positive_codes(fmt)
    sign_bit = len(values).bit_length() - 1 if fmt in (2, 3, 4) else 7
    block = 0
    for i, lane in enumerate(lanes):
        magnitude = abs(lane.value) / scale
        code = min(bisect_left(values, magnitude), len(values) - 1)
        if code:
            below = magnitude - values[code - 1]
            above = values[code] - magnitude
            if below < above or (below == above and code & 1):
                code -= 1
        if lane.negative:
            code = (-code & 255) if fmt == 5 else code | (1 << sign_bit)
        block |= code << (8 * i)
    return block, x + 127


# Convert the exact scaled lane, preserving signed zero and overflow.
def deq(fmt: int, a: int, xa: int) -> int:
    scale = decode_scale(xa)
    result = 0
    for i in range(32):
        lane = decode_element(fmt, lane_word(a, i))
        if scale.kind == "nan" or lane.kind == "nan":
            bits = NAN
        elif lane.kind == "inf":
            bits = INF | (SIGN if lane.negative else 0)
        else:
            product = lane.value * scale.value
            bits = encode_fp32(product, lane.negative)
        result |= bits << (32 * i)
    return result
