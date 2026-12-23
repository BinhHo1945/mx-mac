"""Unit tests for the specification-only MX format decoder."""

from fractions import Fraction

import pytest

from model.mx_model import decode_element, decode_scale, deq, dot, encode_fp32, is_invalid, lane_word, quant


def test_e4m3_known_values_and_nan():
    assert decode_element(0, 0x00).value == Fraction(0)
    assert decode_element(0, 0x80).value == Fraction(0)
    assert decode_element(0, 0x01).value == Fraction(1, 512)
    assert decode_element(0, 0x7E).value == Fraction(448)
    assert decode_element(0, 0x7F).kind == "nan"


def test_e5m2_special_encodings():
    assert decode_element(1, 0x7C).kind == "inf"
    assert decode_element(1, 0xFC).negative
    assert decode_element(1, 0x7D).kind == "nan"


def test_low_precision_and_int8_values():
    assert decode_element(2, 0x1F).value == Fraction(28)
    assert decode_element(3, 0x1F).value == Fraction(15, 2)
    assert decode_element(4, 0x07).value == Fraction(6)
    assert decode_element(5, 0x80).value == Fraction(-2)
    assert decode_element(5, 0x7F).value == Fraction(127, 64)


def test_scale_and_bus_layout():
    assert decode_scale(0x7F).value == Fraction(1)
    assert decode_scale(0x80).value == Fraction(2)
    assert decode_scale(0xFF).kind == "nan"
    assert lane_word(0xAB << 8 | 0x12, 0) == 0x12
    assert lane_word(0xAB << 8 | 0x12, 1) == 0xAB


def test_invalid_operation_rules():
    assert is_invalid(3, 0, 0)
    assert is_invalid(0, 6, 0)
    assert is_invalid(0, 0, 6)
    assert not is_invalid(1, 0, 7)


# Upper-bit noise must not change the sign of a right-aligned element.
@pytest.mark.parametrize("code", [0x03, 0x13, 0x83, 0xF3])
def test_mxfp4_ignores_upper_bits(code):
    assert decode_element(4, code).value == Fraction(3, 2)
    assert decode_element(4, code | 8).value == Fraction(-3, 2)


# Anchor the accumulator oracle to the worked SPEC §6.2 example.
def test_spec_dot_sequence():
    acc = 0
    for expected in (0x3F400000, 0x3FC00000, 0x40100000):
        acc = dot(4, 4, 0x06010C03, 0x020F0406, 0x80, 0x7C, acc)
        assert acc == expected


# Verify result encodings at FP32 parity and subnormal boundaries.
def test_fp32_ties_and_underflow():
    assert encode_fp32(1 + Fraction(1, 1 << 24)) == 0x3F800000
    assert encode_fp32(1 + Fraction(3, 1 << 24)) == 0x3F800002
    assert encode_fp32(-Fraction(1, 1 << 150)) == 0x80000000
    assert encode_fp32(Fraction((1 << 24) - 1, 1 << 150)) == 0x00800000


# QUANT must retain floating-point zero sign and use even-code midpoint rounding.
def test_quant_signed_zero_and_midpoints():
    fp = 0x40800000 | (0x3F400000 << 32) | (0x3FE00000 << 64) | (0x80000000 << 96)
    assert quant(4, fp) == (0x08040206, 0x7F)
    assert quant(5, 0x80000000) == (0, 0)
    assert quant(0, 0xFF800000 << (31 * 32)) == (0, 0xFF)


# The smallest scaled MX element still fits exactly on the FP32 subnormal grid.
def test_deq_exact_subnormal():
    assert deq(5, 0x80, 0x7F) == 0xC0000000
    assert deq(4, 0x08, 0x00) == 0x80000000
    assert deq(1, 0x01, 0x00) == 0x40
