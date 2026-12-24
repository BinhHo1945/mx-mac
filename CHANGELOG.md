# Changelog

All notable changes to this project are documented in this file.

## [0.1.8] - 2026-12-23

### Changed

- Shortened the specification title.

## [0.1.7] - 2026-12-23

### Changed

- Specification 1.1: section 3 states the bit positions of the sign, exponent and mantissa of an element; no behavior change.

## [0.1.6] - 2026-12-23

### Added

- Frozen specification `docs/SPEC.md` version 1.0.
- README with the operation summary, repository layout, requirements and build and test commands.

## [0.1.5] - 2026-12-23

### Added

- Complete T01–T23 campaign with exhaustive DOT pairs, exhaustive DEQ code/scale sweeps, and directed QUANT and FP32 rounding boundaries.
- Seeded mixed-operation regression, checker mutation test, and merged functional coverage with closure gates.

### Changed

- Use cycle-indexed vectors and reset-qualified black-box assertions for the full RTL regression.

## [0.1.4] - 2026-12-23

### Added

- Exact rational DOT, QUANT and DEQ reference arithmetic with FP32 rounding tests.
- Questa vector regression for the accumulator example, QUANT format checks, and all raw DEQ element codes at unit scale.

### Fixed

- Decode the sign at the format-specific bit position for right-aligned MX elements.

## [0.1.3] - 2026-12-23

### Changed

- Switched the Questa smoke flow from the temporary stub to the real RTL source list.
- Corrected testbench and SVA sampling to use the port value for specification cycle c+3.

### Fixed

- Corrected the rejected latency report after confirming the sampling error was in DV.

### Removed

- Deleted the temporary dead `mx_mac_top` stub after RTL delivery.

## [0.1.2] - 2026-12-23

### Added

- RTL of `mx_mac_top`: DOT with a fused FP32 accumulator, QUANT and DEQ in a 3-cycle pipeline for all MX element formats.
- `rtl/rtl.f` source list and `rtl/Makefile` targets for Verilator lint and Questa compile.

## [0.1.1] - 2026-12-23

### Added

- Temporary protocol-only dead stub, testbench skeleton, and black-box SVA foundation.
- Initial specification-only Python MX format decoder and pytest unit suite.
- Make targets for model tests and a temporary-stub Questa smoke test.

## [0.1.0] - 2026-12-23

### Added

- Initial comprehensive black-box verification plan for `mx_mac_top`.
- Git ignore policy for local instruction files, reports, generated simulation data, and Python caches.
