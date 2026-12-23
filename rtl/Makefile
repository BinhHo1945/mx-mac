# -----------------------------------------------------------------------------
# Purpose:
#   RTL static checks: Verilator lint and Questa compile.
#
# Ports/Parameters (make variables):
#   VERILATOR : Verilator executable.
#   VLIB/VLOG : Questa library and compile executables.
#
# Operation:
#   make -f rtl/Makefile [lint|questa|all]
#   Every recipe runs from the repository root, so the paths in rtl/rtl.f
#   resolve. All build output goes under sim_out/.
# -----------------------------------------------------------------------------
ROOT := $(abspath $(dir $(lastword $(MAKEFILE_LIST)))..)

VERILATOR ?= verilator
VLIB      ?= vlib
VLOG      ?= vlog

FILELIST := rtl/rtl.f
TOP      := mx_mac_top
QLIB     := sim_out/rtl_questa/work

.PHONY: all lint questa

# Both checks.
all: lint questa

# Verilator lint with all warnings.
lint:
	cd "$(ROOT)" && $(VERILATOR) --lint-only -Wall -f $(FILELIST) --top-module $(TOP)

# Questa compile into a fresh library.
questa:
	cd "$(ROOT)" && rm -rf $(QLIB) && mkdir -p $(dir $(QLIB)) && $(VLIB) $(QLIB)
	cd "$(ROOT)" && $(VLOG) -sv -work $(QLIB) -f $(FILELIST)
