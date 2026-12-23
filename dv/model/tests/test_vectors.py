"""Verify vector scheduling and independent anchors from the frozen SPEC.

Tests:
    SPEC §6.2 request order and accumulated FP32 outputs.
    SPEC §6.4 reset flush and first request without explicit clear.
    SPEC §4.1 fused cancellation and FP32 boundary bit patterns.
    T05 cardinality and raw pair uniqueness for a shard.
"""

from model.gen_vectors import generate
from model.scenarios import requests


# Convert the actual serialized format so field ordering is covered.
def read_rows(path):
    return [tuple(int(word, 16) for word in line.split()) for line in path.read_text().splitlines()]


# Anchor the three response cycles independently of the generator's queue calculation.
def test_worked_spec_sequence(tmp_path):
    path = tmp_path / "example.hex"
    generate(path, 4)
    rows = read_rows(path)
    valid = [(cycle, row[13]) for cycle, row in enumerate(rows) if row[11]]
    assert valid == [(5, 0x3F400000), (6, 0x3FC00000), (7, 0), (8, 0x40100000)]


# The second DOT is issued on the first post-reset edge with clear deasserted.
def test_reset_flush(tmp_path):
    path = tmp_path / "reset.hex"
    generate(path, 20)
    rows = read_rows(path)
    refill_count = 0
    for cycle, row in enumerate(rows):
        if not row[0]:
            assert row[11:13] == (0, 0)
        if cycle > 2 and row[0] and row[1] and not rows[cycle - 1][0]:
            assert row[5] == 0
            assert rows[cycle + 3][11:14] == (1, 0, 0x3F800000)
            refill_count += 1
    assert refill_count == 32


# Keep expected constants independent of the FP32 encoder under test.
def test_fused_rounding_boundary_vectors(tmp_path):
    path = tmp_path / "dot_rounding.hex"
    generate(path, 9)
    outputs = [row[13] for row in read_rows(path) if row[11]]
    assert outputs[-22:] == [
        0xBF800000, 0x33800000,
        0x7F000000, 0x7F7FFFFF, 0x007FFFFF,
        0x7F000000, 0x7F800000, 0x00800000,
        0x7F000000, 0x7F800000, 0x00800000,
        0x3F800000, 0xB3800000,
        0xFF000000, 0xFF7FFFFF, 0x807FFFFF,
        0xFF000000, 0xFF800000, 0x80800000,
        0xFF000000, 0xFF800000, 0x80800000,
    ]


# Removing the sparse lane position should recover each original byte pair once.
def test_exhaustive_shard():
    raw_pairs = set()
    lanes = set()
    count = 0
    for row in requests(5, pair=(0, 1)):
        if not (row.rst and row.valid):
            continue
        shift = max((row.a | row.b).bit_length() - 1, 0) // 8
        raw_pairs.add((row.a >> (8 * shift), row.b >> (8 * shift)))
        lanes.add(shift)
        count += 1
    assert count == len(raw_pairs) == 65536
    assert lanes == set(range(32))
