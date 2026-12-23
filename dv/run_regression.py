"""Build and run all MX MAC verification campaigns on Questa.

Parameters:
    --out chooses the output directory. --test selects campaigns to reproduce.
    --jobs bounds parallel vector generation. The simulator is run serially.
Operation:
    Compiles through rtl/rtl.f, checks each case result, runs the T23 mutation
    separately, and merges planned and passing-run coverage counters.
"""

import argparse
from collections import Counter
from concurrent.futures import ProcessPoolExecutor
from itertools import product
import json
from pathlib import Path
import re
import subprocess
import sys

from model.gen_vectors import generate


ROOT = Path(__file__).resolve().parents[1]
CASE = re.compile(r"^# CASE_RESULT (T\d+) seed=(\d+) vectors=(\S+) cycles=(\d+) accepted=(\d+) responses=(\d+) errors=(\d+)$", re.M)
SIM_ERROR = re.compile(r"\*\* (Error|Fatal)|TIMEOUT:|^# FAIL:", re.M)


# Give each exhaustive format pair and random seed a distinct artifact path.
def jobs_for(tests):
    for test in tests:
        tag = f"T{test:02d}"
        if test == 5:
            for a, b in product(range(6), repeat=2):
                yield test, 1, (a, b), f"{tag}_{a}_{b}.hex"
        elif test == 21:
            for seed in range(1, 11):
                yield test, seed, None, f"{tag}_{seed}.hex"
        else:
            yield test, 1, None, f"{tag}.hex"


# Write one vector shard in a worker process.
def write_job(args):
    directory, test, seed, pair, name = args
    generate(directory / name, test, seed, pair)
    return name


# Save simulator stdout separately from the default transcript for reruns.
def run(command, cwd, log, timeout):
    with log.open("w", encoding="utf-8") as stream:
        try:
            return subprocess.run(command, cwd=cwd, stdout=stream, stderr=subprocess.STDOUT,
                                  timeout=timeout, check=False).returncode
        except subprocess.TimeoutExpired:
            print(f"TIMEOUT: process exceeded {timeout} seconds", file=stream)
            return 124


# Assert measurable closure gates on the exercised bins and per-case totals.
def coverage_gaps(rows, bins):
    required = {f"format.{op}.{fmt}" for op, fmt in product(range(3), range(6))}
    required |= {f"dot.pair.{a}.{b}" for a, b in product(range(6), repeat=2)}
    required |= {f"deq.code.{fmt}.{code}" for fmt, code in product(range(6), range(256))}
    required |= {f"deq.scale.{fmt}.{scale}" for fmt, scale in product(range(6), range(256))}
    required |= {f"occupancy.{depth}" for depth in range(4)}
    required |= {f"transition.{a}.{b}" for a, b in product(range(4), repeat=2)}
    required |= {f"dot.scales.{a}.{b}" for a, b in product((0, 1, 126, 127, 128, 254, 255), repeat=2)}
    required |= {f"dot.round.{kind}" for kind in ("exact", "exact-zero", "tie-up", "tie-down",
                                                  "above-half", "below-half", "underflow", "overflow",
                                                  "normal-boundary")}
    required |= {f"dot.product.{kind}" for kind in
                 ("finite", "zero+", "zero-", "inf+", "inf-", "nan", "inf-times-zero")}
    required |= {f"dot.reduction.{kind}" for kind in
                 ("finite", "exact-zero", "single-infinity-sign", "both-infinity-signs",
                  "element-nan", "scale-nan", "acc-nan", "inf-times-zero")}
    required |= {f"dot.result.{kind}" for kind in
                 ("normal+", "normal-", "inf+", "inf-", "nan", "zero+", "zero-", "subnormal+", "subnormal-")}
    required |= {f"quant.round.{fmt}.{kind}" for fmt, kind in product(range(6),
                 ("exact", "tie-up", "tie-down", "up", "down", "saturate"))}
    required |= {f"quant.special.{fmt}.{kind}" for fmt, kind in product(range(6), ("inf", "nan"))}
    required |= {f"quant.scale-class.{fmt}.{kind}" for fmt, kind in
                 product(range(6), ("all-zero", "clamped", "regular"))}
    required |= {f"quant.scale.{fmt}.{code}" for fmt in range(6)
                 for code in (0, 127, 254 - (8, 15, 4, 2, 2, 0)[fmt], 255)}
    required |= {f"invalid.{reason}.{state}" for reason, state in
                 product(("op", "fa", "fb"), ("zero+", "normal+", "nan", "inf+"))}
    required |= {f"reset.age.{age}.occupancy.{depth}" for age, depth in
                 ((0, 0), (1, 1), (2, 1), (3, 1), (2, 2), (3, 3))}
    gaps = sorted(required - bins.keys())
    exhaustive = {row[2]: int(row[4]) for row in rows if row[0] == "T05"}
    for a, b in product(range(6), repeat=2):
        name = f"T05_{a}_{b}.hex"
        if exhaustive.get(name) != 65536:
            gaps.append(f"{name}: expected 65536 accepted pairs")
    if {int(row[1]) for row in rows if row[0] == "T21"} != set(range(1, 11)):
        gaps.append("T21: expected ten seeds")
    totals = {row[0]: int(row[4]) for row in rows if row[0] in ("T11", "T12")}
    for test, count in (("T11", 48), ("T12", 12288)):
        if totals.get(test) != count:
            gaps.append(f"{test}: expected {count} accepted blocks")
    return gaps


# Run all cases in one elaboration and check mutation detection independently.
def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", required=True, type=Path)
    parser.add_argument("--test", action="append", type=int, choices=range(1, 24))
    parser.add_argument("--jobs", type=int, default=4)
    parser.add_argument("--vlib", default="vlib")
    parser.add_argument("--vlog", default="vlog")
    parser.add_argument("--vsim", default="vsim")
    args = parser.parse_args()
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    tests = sorted(set(args.test or range(1, 24)))
    jobs = list(jobs_for(tests))
    if args.jobs < 1:
        parser.error("--jobs must be positive")
    with ProcessPoolExecutor(max_workers=args.jobs) as pool:
        names = list(pool.map(write_job, ((out, *job) for job in jobs)))
    print(f"Generated {len(names)} shards", flush=True)
    manifest = "".join(f"T{test:02d} {seed} {name}\n" for test, seed, _, name in jobs)
    (out / "manifest.txt").write_text(manifest, encoding="ascii")
    if not (out / "work").exists() and run([args.vlib, "work"], out, out / "vlib.log", 60):
        return 1
    if run([args.vlog, "-work", str(out / "work"), "-sv", "-f", "rtl/rtl.f",
            "dv/mx_mac_sva.sv", "dv/tb_top.sv"], ROOT, out / "compile.log", 120):
        print(f"Compile failed. See {out / 'compile.log'}", flush=True)
        return 1
    sim = [args.vsim, "-c", "-lib", "work", "tb_top"]
    do = ["-do", "run -all; quit -f"]
    print("Running Questa", flush=True)
    rc = run([*sim, "+MANIFEST=manifest.txt", *do], out, out / "regression.log", 1800)
    log = (out / "regression.log").read_text(encoding="utf-8", errors="replace")
    rows = CASE.findall(log)
    passing = set(row[2] for row in rows if row[-1] == "0")
    sim_ok = not rc and "ALL TESTS PASSED" in log and not SIM_ERROR.search(log)
    case_list_ok = [row[2] for row in rows] == names
    checker_ok = True
    if 23 in tests:
        neg = out / "checker_negative.log"
        neg_rc = run([*sim, "+TEST=T23", "+SEED=1", "+VECTORS=T23.hex",
                      "+INJECT_EXPECTED_ERROR", *do], out, neg, 120)
        neg_log = neg.read_text(encoding="utf-8", errors="replace")
        checker_ok = (neg_rc == 0 and neg_log.count("FAIL: T23 seed=1") == 1
                      and "TEST FINISHED WITH 1 ERRORS" in neg_log
                      and not re.search(r"\*\* (Error|Fatal)|TIMEOUT:", neg_log))
    exercised = Counter()
    passed = Counter()
    for name in names:
        bins = json.loads((out / name).with_suffix(".json").read_text(encoding="ascii"))
        exercised.update(bins)
        if name in passing:
            passed.update(bins)
    gaps = coverage_gaps(rows, exercised) if len(tests) == 23 else []
    (out / "coverage.json").write_text(json.dumps({"exercised": exercised, "scoreboard_passed": passed,
                                                   "missing_required_bins": gaps}, indent=2), encoding="ascii")
    summary = ["# MX MAC regression", "", f"- Cases with zero scoreboard errors: {len(passing)}/{len(names)}",
               f"- Simulator and SVA status: {'PASS' if sim_ok else 'FAIL'}",
               f"- Manifest case accounting: {'PASS' if case_list_ok else 'FAIL'}",
               f"- Accepted: {sum(int(row[4]) for row in rows)}",
               f"- Observed responses: {sum(int(row[5]) for row in rows)}",
               f"- T23 checker mutation detected: {checker_ok if 23 in tests else 'not selected'}",
               f"- Exercised coverage bins: {len(exercised)}",
               f"- Missing required bins: {len(gaps) if len(tests) == 23 else 'partial run'}",
               "", "| Test | Seed | Vectors | Cycles | Accepted | Responses | Errors |",
               "|---|---:|---|---:|---:|---:|---:|"]
    summary.extend("| " + " | ".join(row) + " |" for row in rows)
    if gaps:
        summary.extend(("", "Missing closure bins", "", *(f"- {gap}" for gap in gaps)))
    summary_file = out / "summary.md"
    summary_file.write_text("\n".join(summary) + "\n", encoding="ascii")
    if len(tests) == 23:
        results = ROOT / "dv" / "results"
        results.mkdir(exist_ok=True)
        (results / "summary.md").write_text(summary_file.read_text(encoding="ascii"), encoding="ascii")
    print(f"Scoreboard cases: {len(passing)}/{len(names)}. Coverage gaps: {len(gaps)}. Summary: {summary_file}")
    return 0 if sim_ok and case_list_ok and checker_ok and not gaps else 1


if __name__ == "__main__":
    sys.exit(main())
