"""Bit-oriented reference helpers for the OCP MX / FP8 MAC verification flow.

Purpose:
    Decode MX element and UE8M0 scale encodings directly from SPEC section 3.
    This first model increment is deliberately independent of RTL and provides
    exact rational values for finite FP8/INT8 elements.

Operation:
    Finite values are represented as fractions so product and reduction tests
    do not silently depend on host binary floating-point behavior.  Special
    encodings retain a symbolic classification for later DOT/QUANT operations.
"""

from dataclasses import dataclass
from fractions import Fraction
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
    sign = bool(code >> 7)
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
