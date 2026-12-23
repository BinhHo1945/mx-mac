# Purpose:
#   Run the temporary-stub smoke test and Python golden-model unit tests.
#
# Operation:
#   All build artefacts are placed beneath sim_out/. Replace STUB_DUT=1 with
#   RTL compilation through ../rtl/rtl.f when the RTL is delivered.

SIM_OUT ?= ../sim_out
PYTHON ?= python
QUESTA ?= vsim
VLOG ?= vlog
STUB_DUT ?= 1

.PHONY: model-test smoke clean

model-test:
	$(PYTHON) -m pytest model/tests -q

smoke:
	mkdir -p $(SIM_OUT)/smoke
	cd $(SIM_OUT)/smoke; $(VLOG) -sv ../../dv/mx_mac_stub.sv ../../dv/mx_mac_sva.sv ../../dv/tb_top.sv; $(QUESTA) -c tb_top -do "run -all; quit -f"

clean:
	rm -rf $(SIM_OUT)
