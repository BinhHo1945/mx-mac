# Purpose:
#   Run the real-RTL Questa smoke test and Python golden-model unit tests.
#
# Operation:
#   All build artefacts are placed beneath sim_out/. RTL is compiled only by
#   the ordered source list in ../rtl/rtl.f; this flow never uses a stub DUT.

SIM_OUT ?= ../sim_out
PYTHON ?= python
QUESTA ?= vsim
VLOG ?= vlog
VLIB ?= vlib
.PHONY: model-test smoke regress vectors clean

model-test:
	$(PYTHON) -m pytest model/tests -q

smoke:
	mkdir -p $(SIM_OUT)/smoke
	cd "$(SIM_OUT)/smoke" && $(VLIB) work
	cd .. && $(VLOG) -work "$(abspath $(SIM_OUT)/smoke/work)" -sv -f rtl/rtl.f dv/mx_mac_sva.sv dv/tb_top.sv
	cd "$(SIM_OUT)/smoke" && $(QUESTA) -c -lib work tb_top -do "run -all; quit -f"

vectors:
	mkdir -p "$(SIM_OUT)/regress"
	$(PYTHON) -m model.gen_vectors "$(SIM_OUT)/regress/arithmetic.hex"

regress: model-test vectors
	cd "$(SIM_OUT)/regress" && $(VLIB) work
	cd .. && $(VLOG) -work "$(abspath $(SIM_OUT)/regress/work)" -sv -f rtl/rtl.f dv/mx_mac_sva.sv dv/tb_top.sv
	cd "$(SIM_OUT)/regress" && $(QUESTA) -c -lib work tb_top +TEST=ALL +VECTORS=arithmetic.hex -do "run -all; quit -f"
	grep -q 'ALL TESTS PASSED' "$(SIM_OUT)/regress/transcript"
	! grep -Eq '(^|[[:space:]])FAIL:|\*\* (Error|Fatal)|TIMEOUT:|TEST FINISHED WITH' "$(SIM_OUT)/regress/transcript"

clean:
	rm -rf $(SIM_OUT)
