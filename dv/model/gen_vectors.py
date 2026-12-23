"""Generate directed DOT, QUANT and DEQ vectors for the RTL scoreboard.

Parameters:
    output: Path to the generated text file under sim_out.
Operation:
    Each line supplies one request and one expected response as hex fields.
    Requests are issued consecutively. The accumulator follows acceptance order.
"""

import argparse
from pathlib import Path

from .mx_model import deq, dot, quant


# Exercise the worked DOT sequence, all raw DEQ codes at unit scale, and QUANT
# on the same signed FP32 block for every format.
def requests():
    yield 0, 4, 4, 1, 0x06010C03, 0x020F0406, 0x80, 0x7C, 0
    yield 0, 4, 4, 0, 0x06010C03, 0x020F0406, 0x80, 0x7C, 0
    fp = 0x40800000 | (0x3F400000 << 32) | (0x3FE00000 << 64) | (0x80000000 << 96)
    yield 1, 4, 7, 1, 0, 0, 255, 255, fp
    yield 0, 4, 4, 0, 0x06010C03, 0x020F0406, 0x80, 0x7C, 0
    for fmt in range(6):
        yield 1, fmt, 7, 0, 0, 0, 255, 255, fp
        for start in range(0, 256, 32):
            a = sum((start + lane) << (8 * lane) for lane in range(32))
            yield 2, fmt, 7, 0, a, 0, 127, 255, 0


# Write zeroes for inactive response groups and update state only for DOT.
def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    output = parser.parse_args().output
    acc = 0
    with output.open("w", encoding="ascii") as stream:
        for request in requests():
            op, fmt_a, fmt_b, clear, a, b, xa, xb, fp = request
            out_dot = out_mx = out_scale = out_fp = 0
            if op == 0:
                acc = out_dot = dot(fmt_a, fmt_b, a, b, xa, xb, 0 if clear else acc)
            elif op == 1:
                out_mx, out_scale = quant(fmt_a, fp)
            else:
                out_fp = deq(fmt_a, a, xa)
            print(*(f"{word:x}" for word in (*request, out_dot, out_mx, out_scale, out_fp)), file=stream)


if __name__ == "__main__":
    main()
