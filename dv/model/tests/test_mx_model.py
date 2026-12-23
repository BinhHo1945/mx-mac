"""Unit tests for the specification-only MX format decoder."""

from fractions import Fraction

from model.mx_model import decode_element, decode_scale, is_invalid, lane_word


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
