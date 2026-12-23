"""Generate cycle-indexed stimulus and expected response vectors.

Parameters:
    output: Path to the generated text file under sim_out.
    test, seed, pair: Campaign controls.
Operation:
    Each row describes the inputs and the response sampled at the same posedge.
    Reset flushes the queue before the cycle is sampled.
"""

import argparse
from collections import Counter, deque
import json
from pathlib import Path

from .coverage import observe
from .mx_model import deq, dot, is_invalid, quant
from .scenarios import requests


BUBBLE = (0, 0, 0, 0, 0, 0)


# Compute the selected response group and leave other groups cleared.
def expected(req, acc):
    if is_invalid(req.op, req.fa, req.fb):
        return (1, 1, 0, 0, 0, 0), acc
    if req.op == 0:
        acc = dot(req.fa, req.fb, req.a, req.b, req.xa, req.xb, 0 if req.clear else acc)
        return (1, 0, acc, 0, 0, 0), acc
    if req.op == 1:
        mx, scale = quant(req.fa, req.fp)
        return (1, 0, 0, mx, scale, 0), acc
    return (1, 0, 0, 0, 0, deq(req.fa, req.a, req.xa)), acc


# Pair each response with its observation cycle and retain reset history.
def generate(output, test, seed=1, pair=None):
    pending = deque([BUBBLE] * 3)
    history = deque(maxlen=4)
    acc = 0
    bins = Counter()
    with output.open("w", encoding="ascii", newline="\n") as stream:
        for req in requests(test, seed, pair):
            if not req.rst:
                pending = deque([BUBBLE] * 3)
            response = pending.popleft()
            if req.rst and req.valid and pair is not None:
                # Sparse exhaustive rows carry exactly one live pair. Move it
                # to lane zero in the oracle to avoid scanning the zero prefix.
                shift = max((req.a | req.b).bit_length() - 1, 0) // 8 * 8
                next_response, next_acc = expected(req._replace(a=req.a >> shift, b=req.b >> shift), acc)
            elif req.rst and req.valid:
                next_response, next_acc = expected(req, acc)
            else:
                next_response, next_acc = BUBBLE, acc if req.rst else 0
            observe(bins, req, next_response, response, acc, history, pair)
            history.append(req)
            acc = next_acc
            pending.append(next_response)
            stream.write(" ".join(f"{word:x}" for word in (*req, *response)) + "\n")
    output.with_suffix(".json").write_text(json.dumps(bins, sort_keys=True), encoding="ascii")
    return bins


# Provide the same independent campaign selection used by regression.
def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--test", required=True, type=int, choices=range(1, 24))
    parser.add_argument("--seed", default=1, type=int)
    parser.add_argument("--pair", nargs=2, type=int, choices=range(6))
    args = parser.parse_args()
    if (args.test == 5) != bool(args.pair):
        parser.error("--pair is required only for T05")
    generate(args.output, args.test, args.seed, tuple(args.pair) if args.pair else None)


if __name__ == "__main__":
    main()
