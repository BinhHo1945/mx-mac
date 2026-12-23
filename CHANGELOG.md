# Changelog

All notable changes to this project are documented in this file.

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
