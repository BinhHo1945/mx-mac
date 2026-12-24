# mx-mac

SystemVerilog RTL and verification of `mx_mac_top`, a multiply-accumulate unit
for the OCP Microscaling (MX) formats. The behavior is defined by
[docs/SPEC.md](docs/SPEC.md).

## Operations

Each operation works on a block of 32 elements.

| `in_op` | Operation | Input | Output |
|---|---|---|---|
| 0 | DOT | Two MX blocks and their scales | FP32 dot product, fused-accumulated (`out_dot`) |
| 1 | QUANT | 32 FP32 values | MX block and scale (`out_mx`, `out_scale`) |
| 2 | DEQ | One MX block and its scale | 32 FP32 values (`out_fp`) |
| 3 | Reserved | | `out_err` |

Element formats (`in_fmt_a`, `in_fmt_b`): 0 E4M3, 1 E5M2, 2 E3M2, 3 E2M3,
4 E2M1, 5 INT8. Scales are UE8M0.

- One operation per cycle, fixed latency of 3 cycles, no backpressure.
- Single clock, asynchronous-assert active-low reset.
- DOT rounds once, to nearest even, with FP32 subnormals kept.

Ports and exact numeric rules are in sections 2 to 6 of the spec.

## Repository layout

| Path | Content |
|---|---|
| `rtl/` | Synthesizable RTL; `rtl/rtl.f` lists the sources in compile order |
| `dv/` | Testbench, assertions, Python reference model, regression runner |
| `docs/` | Specification and verification plan |

## Requirements

- Verilator 5.054 or newer (lint).
- Questa Altera Starter FSE 2025.2 with a valid license (simulation).
- GNU Make and Python 3 with `pytest`.

On Windows, Verilator, Make and Python come from MSYS2 UCRT64.

## Build and test

Run all commands from the repository root. From PowerShell, put the tools on
`PATH` first (adjust the install directories if needed):

```powershell
$env:PATH = "C:\msys64\ucrt64\bin;C:\msys64\usr\bin;C:\altera_lite\25.1std\questa_fse\win64;" + $env:PATH
```

| Command | Action |
|---|---|
| `make -f rtl/Makefile lint` | Verilator lint with `-Wall` |
| `make -f rtl/Makefile questa` | Compile the RTL with Questa |
| `make -C dv model-test` | Unit tests of the reference model |
| `make -C dv smoke` | Tests T01 to T04 on Questa |
| `make -C dv regress` | Model tests and the full campaign, T01 to T23 |

To run selected tests only:

```powershell
python dv/run_regression.py --out sim_out/repro --test 9
```

Build output and vectors go to `sim_out/`. A full campaign also writes
`dv/results/summary.md`. Both are ignored by git.

If `vsim` reports `Unable to checkout a license`, check that the shell has the
license variable (`SALT_LICENSE_SERVER` or `LM_LICENSE_FILE`) and `TMP` set. A
shell started without the Windows environment loses them.

## Verification

The testbench drives the top-level ports from vector files produced by an exact
rational-arithmetic model, and black-box assertions check the protocol. Test
list and coverage goals are in
[docs/VERIFICATION_PLAN.md](docs/VERIFICATION_PLAN.md).

## Scope

RTL design and simulation only. Synthesis, timing analysis, FPGA, backpressure
and multiple accumulators are out of scope.
