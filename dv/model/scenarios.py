"""Directed and seeded pin-level stimuli for T01–T23.

Parameters:
    test selects a numbered campaign; seed selects a reproducible random stream.
    pair selects an ordered DOT format pair for the exhaustive campaign.
Operation:
    Each yielded request represents one cycle, including bubbles and reset.
"""

from fractions import Fraction
from itertools import product
from random import Random
from typing import NamedTuple

from .mx_model import FORMATS, encode_fp32, positive_codes


class Request(NamedTuple):
    """Input ports for one cycle, in vector-file order."""

    rst: int = 1
    valid: int = 1
    op: int = 0
    fa: int = 5
    fb: int = 5
    clear: int = 0
    a: int = 0
    b: int = 0
    xa: int = 127
    xb: int = 127
    fp: int = 0


IDLE = Request(valid=0)
RESET = Request(rst=0, valid=0)
ONE = Request(clear=1, a=64, b=64)
EXAMPLE = Request(fa=4, fb=4, clear=1, a=0x06010C03, b=0x020F0406, xa=128, xb=124)
SCALES = (0, 1, 126, 127, 128, 254, 255)
NSIGN = (128, 128, 32, 32, 8, 128)


# Lane zero occupies the least significant bits.
def pack(words, width=8):
    return sum(word << (width * lane) for lane, word in enumerate(words))


# Build exact FP32 stimulus words without host floating point.
def fp32(*values):
    return pack((encode_fp32(Fraction(value)) for value in values), 32)


# Exercise every legal DOT format pair and all raw encodings per selected shard.
def exhaustive(fa, fb):
    for a, b in product(range(256), repeat=2):
        lane = (a + b) % 32
        yield Request(fa=fa, fb=fb, clear=1, a=a << (8 * lane), b=b << (8 * lane))


# Cover the FP32 tie neighborhood with a second signed contribution as sticky.
def dot_rounding():
    for acc_odd, sticky, negative in product((False, True), (-1, 0, 1), (False, True)):
        yield ONE._replace(a=192 if negative else 64)
        if acc_odd:
            yield Request(a=192 if negative else 64, b=64, xa=104)
        # E5M2 lanes hold 1 and signed 2^-16, multiplied by two unit lanes.
        sign = 128 if negative else 0
        tail = 0 if not sticky else 1 | (sign ^ (128 if sticky < 0 else 0))
        yield Request(fa=1, a=pack([0x3C | sign, tail]), b=pack([64, 64]), xa=103)
    for exp, negative in product((-151, -150, -149, -127, -126, 127, 128), (False, True)):
        first = max(-127, min(127, exp))
        yield ONE._replace(a=192 if negative else 64, xa=first + 127, xb=exp - first + 127)
    yield ONE
    yield ONE._replace(clear=0, a=192)
    for negative in (False, True):
        sign = 128 if negative else 0
        # A halfway product sum would round back to one on its own.
        # The exact fused cancellation instead leaves signed 2^-24.
        yield ONE._replace(a=64 if negative else 192)
        yield Request(fa=1, fb=1, a=pack([0x3C | sign, 0x14 | sign]), b=pack([0x3C, 0x04]))
        for sticky in (-1, 0, 1):
            tail = (sign ^ (128 if sticky < 0 else 0)) | 1 if sticky else 0
            a = pack([0x3C | sign, 0x14 | (sign ^ 128), tail])
            b = pack([0x3C, 0x04, 1])
            # Probe both sides of the finite-to-infinite midpoint with acc=2^127.
            yield ONE._replace(a=192 if negative else 64, xa=254)
            yield Request(fa=1, fb=1, a=a, b=b, xa=254)
            # Reuse the same significand at the subnormal-to-normal midpoint.
            yield Request(fa=1, fb=1, clear=1, a=a, b=b, xa=1)


# Sweep exact midpoints, adjacent FP32 values and both saturation signs.
def quant_rounding():
    for fmt in range(6):
        codes = positive_codes(fmt)
        emax = FORMATS[fmt][3] if fmt < 5 else 0
        anchor = encode_fp32(Fraction(2) ** emax)
        words = []
        for lo, hi in zip(codes, codes[1:]):
            middle = encode_fp32((lo + hi) / 2)
            words.extend(word | sign for word, sign in product(range(middle - 1, middle + 2), (0, 0x80000000)))
        maximum = encode_fp32(codes[-1])
        words.extend(word | sign for word, sign in product(range(maximum - 1, maximum + 2), (0, 0x80000000)))
        for start in range(0, len(words), 31):
            yield Request(op=1, fa=fmt, fp=pack([anchor, *words[start:start + 31]], 32))


# Generate varied full blocks with deterministic mix of finite and special values.
def random_requests(seed, count, stress=False):
    rng = Random(seed)
    for i in range(count):
        if stress and i % 193 == 192:
            yield RESET._replace(valid=1, a=rng.getrandbits(256))
            continue
        op = rng.randrange(4 if stress else 3)
        fa = rng.randrange(8 if stress else 6)
        fb = rng.randrange(8 if stress or op != 0 else 6)
        fp = pack((rng.choice((rng.getrandbits(32), rng.getrandbits(23),
                              0x3F800000 | rng.getrandbits(23))) for _ in range(32)), 32)
        yield Request(valid=int(not stress or rng.randrange(8) != 0), op=op, fa=fa, fb=fb,
                      clear=rng.randrange(2), a=rng.getrandbits(256), b=rng.getrandbits(256),
                      xa=rng.choice((*SCALES, rng.randrange(256))),
                      xb=rng.choice((*SCALES, rng.randrange(256))), fp=fp)


# Keep each campaign independently reproducible and wrap it in reset/drain rows.
def requests(test, seed=1, pair=None):
    yield RESET
    yield RESET
    if test == 1:
        yield from (ONE._replace(clear=0), IDLE, IDLE, IDLE, RESET, RESET, ONE)
    elif test == 2:
        for request in (ONE, Request(op=1, fp=fp32(1)), Request(op=2, a=64), Request(op=3)):
            yield request
            yield from (IDLE,) * 5
    elif test == 3:
        ops = (ONE, Request(op=1, fp=fp32(4, -1)), Request(op=2, a=192), Request(op=3))
        for left, right in product(ops, repeat=2):
            yield from (left, right, left, right, IDLE)
    elif test == 4:
        yield from (EXAMPLE, EXAMPLE._replace(clear=0), Request(op=1, fp=fp32(1)),
                    EXAMPLE._replace(clear=0))
    elif test == 5:
        yield from exhaustive(*pair)
    elif test == 6:
        for fmt, code in product(range(6), range(256)):
            lane = code % 32
            mask = 255 ^ (2 * NSIGN[fmt] - 1)
            noise = pack([mask] * 32)
            arg = noise | (code << (8 * lane))
            unit = 64 << (8 * lane)
            yield Request(fa=fmt, clear=1, a=arg, b=unit)
            yield Request(fb=fmt, clear=1, a=unit, b=arg)
    elif test == 7:
        for xa, xb, a in product(SCALES, SCALES, (0, 1, 64, 192, 128)):
            yield ONE._replace(a=a, xa=xa, xb=xb)
    elif test == 8:
        for a, b in product((0, 128, 0x3C, 0xBC, 0x7C, 0xFC, 0x7D), repeat=2):
            yield Request(fa=1, fb=1, clear=1, a=a, b=b)
        yield Request(fa=1, clear=1, a=0xFC7C, b=0x4040)  # opposing lane infinities
        for special in (0x7C, 0xFC, 0x7D):
            for follow in (0x3C, 0x7C, 0xFC, 0x7D):
                yield Request(fa=1, clear=1, a=special, b=64)
                yield Request(fa=1, a=follow, b=64)
                yield Request(fa=1, a=follow, b=0, xa=255)
                yield ONE
    elif test == 9:
        yield from dot_rounding()
    elif test == 10:
        for first in (ONE, ONE._replace(xa=0, xb=105),
                      ONE._replace(xa=254, xb=254), ONE._replace(xa=255)):
            yield first
            for middle in (IDLE, Request(op=1, fp=fp32(1)), Request(op=2, a=64), Request(op=3)):
                yield middle
                yield Request(a=1, b=1, xa=0)
            yield ONE
            yield ONE._replace(clear=0, a=192)
    elif test in (11, 12):
        scales = (127,) if test == 11 else range(256)
        for fmt, scale, start in product(range(6), scales, range(0, 256, 32)):
            yield Request(op=2, fa=fmt, a=pack(range(start, start + 32)), xa=scale)
    elif test == 13:
        for fmt in range(6):
            yield Request(op=1, fa=fmt)
            yield Request(op=1, fa=fmt, fp=pack([0x80000000, 0] * 16, 32))
            for exp in range(-149, 128):
                word = encode_fp32(Fraction(2) ** exp)
                lane = (exp + 149) % 32
                yield Request(op=1, fa=fmt, fp=word << (32 * lane))
                yield Request(op=1, fa=fmt, fp=pack([word, word | 0x80000000], 32))
    elif test == 14:
        for fmt in range(6):
            for magnitude in (Fraction(2)**-126, Fraction(1), Fraction(2)**120):
                words = [encode_fp32(magnitude * Fraction(i - 16, 8)) for i in range(32)]
                for rotation in range(32):
                    yield Request(op=1, fa=fmt, fp=pack(words[rotation:] + words[:rotation], 32))
    elif test == 15:
        yield from quant_rounding()
    elif test == 16:
        for fmt, lane, word in product(range(6), range(32),
                                      (0x7F800001, 0xFFC00001, 0x7F800000, 0xFF800000)):
            words = [0xBF800000 if k % 2 else 0x40000000 for k in range(32)]
            words[lane] = word
            yield Request(op=1, fa=fmt, fp=pack(words, 32))
    elif test == 17:
        for values in (range(-260, 261), range(-263, 264, 2)):
            words = [encode_fp32(Fraction(n, 128)) for n in values if abs(n) < 256]
            for start in range(0, len(words), 31):
                yield Request(op=1, fp=pack([0x3F800000, *words[start:start + 31]], 32))
        for start in range(0, 256, 32):
            yield Request(op=2, a=pack(range(start, start + 32)))
    elif test == 18:
        noise = (1 << 256) - 1
        for fmt in range(6):
            upper = pack([255 ^ (2 * NSIGN[fmt] - 1)] * 32)
            a = positive_codes(fmt).index(Fraction(1))
            items = (Request(fa=fmt, fb=fmt, clear=1, a=a, b=a),
                     Request(op=1, fa=fmt, fp=fp32(1)), Request(op=2, fa=fmt, a=a))
            changed = (items[0]._replace(a=a | upper, b=a | upper, fp=(1 << 1024) - 1),
                       items[1]._replace(fb=7, clear=1, a=noise, b=noise, xa=255, xb=255),
                       items[2]._replace(fb=7, clear=1, a=a | upper, b=noise, xb=255, fp=0x7F800000))
            for base, varied in zip(items, changed):
                yield from (ONE, base, ONE, varied)
            yield Request(valid=0, op=3, fa=7, fb=7, clear=1, a=noise, b=noise, xa=255, xb=255)
            yield Request(a=64, b=64)
    elif test == 19:
        for prior in (ONE, ONE._replace(xa=255), ONE._replace(xa=254, xb=254)):
            yield prior
            for op, fa, fb in product(range(4), range(8), range(8)):
                if op == 3 or fa > 5 or (op == 0 and fb > 5):
                    yield Request(op=op, fa=fa, fb=fb, clear=1, xa=255)
            yield Request(a=64, b=64)
    elif test == 20:
        traffic = (ONE, Request(op=1, fp=fp32(1)), Request(op=2, a=64), Request(op=3))
        for op, age, full in product(traffic, range(4), (False, True)):
            yield from (ONE, IDLE, IDLE, IDLE)
            yield op
            yield from ((op if full else IDLE),) * age
            yield RESET._replace(valid=1, op=3, clear=1)
            yield RESET
            yield ONE._replace(clear=0)
            yield from (IDLE,) * 4
    elif test == 21:
        yield from random_requests(seed, 1200)
    elif test == 22:
        yield from random_requests(seed, 6000, stress=True)
    elif test == 23:
        yield ONE
    else:
        raise ValueError(f"unknown test {test}")
    yield from (IDLE,) * 4
