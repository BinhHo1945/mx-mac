# Purpose:
#   Run Python model tests and the real-RTL Questa smoke or full regression.
#
# Parameters:
#   SIM_OUT selects the artifact directory. PYTHON, QUESTA, VLOG and VLIB
#   select the corresponding tool executables.
#
# Operation:
#   All build artefacts are placed beneath sim_out/. RTL is compiled only by
#   the ordered source list in ../rtl/rtl.f; this flow never uses a stub DUT.

SIM_OUT ?= ../sim_out
PYTHON ?= python
QUESTA ?= vsim
VLOG ?= vlog
VLIB ?= vlib
.PHONY: model-test smoke regress clean

model-test:
	$(PYTHON) -m pytest model/tests -q

smoke:
	$(PYTHON) run_regression.py --out "$(SIM_OUT)/smoke" --test 1 --test 2 --test 3 --test 4 \
		--vlib "$(VLIB)" --vlog "$(VLOG)" --vsim "$(QUESTA)"

regress: model-test
	$(PYTHON) run_regression.py --out "$(SIM_OUT)/regress" \
		--vlib "$(VLIB)" --vlog "$(VLOG)" --vsim "$(QUESTA)"

clean:
	rm -rf $(SIM_OUT)
