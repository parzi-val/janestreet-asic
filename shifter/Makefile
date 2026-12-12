HDL ?=
PYTHON ?= python3
CLOCK_HZ ?= 60000000
BUILD := build/$(CLOCK_HZ)
PROGRAMS := $(patsubst examples/%.asm,$(BUILD)/%.hex,$(wildcard examples/*.asm))
SPI_HALF := $(shell $(PYTHON) -c 'from tools.assemble import duration; print(duration("spi", $(CLOCK_HZ)))')
UART_HALF := $(shell $(PYTHON) -c 'from tools.assemble import duration; print(duration("baud=115200", $(CLOCK_HZ)))')
TIMING := +spi-half=$(SPI_HALF) +uart-half=$(UART_HALF)
RUN := $(HDL) vvp $(BUILD)/protocol.vvp $(TIMING)

.PHONY: test synth

test: $(BUILD)/protocol.vvp $(PROGRAMS)
	@set -e; for mode in 0 1 2 3; do \
	    $(RUN) +case=spi +mode=$$mode +program=$(BUILD)/spi_mode$$mode.hex; \
	    $(RUN) +case=stream +mode=$$mode +program=$(BUILD)/spi_mode$$mode.hex; \
	done
	$(RUN) +case=underflow +program=$(BUILD)/spi_mode0.hex
	$(RUN) +case=overflow +program=$(BUILD)/spi_mode0.hex
	@set -e; for reject in 0 1 2 3; do \
	    $(RUN) +case=i2c +reject=$$reject +program=$(BUILD)/i2c_read.hex; \
	done
	$(RUN) +case=i2c_stop +program=$(BUILD)/i2c_read.hex
	$(RUN) +case=uart_tx +program=$(BUILD)/uart_tx.hex
	$(RUN) +case=uart_rx +program=$(BUILD)/uart_rx.hex
	$(RUN) +case=raw +program=$(BUILD)/framed_link.hex

synth:
	$(HDL) yosys -Q -T -p 'read_verilog rtl/candidate_core.v; synth -top candidate_core; check; stat'

$(BUILD)/protocol.vvp: rtl/candidate_core.v tests/protocol_tb.sv | $(BUILD)
	$(HDL) iverilog -g2012 -s protocol_tb -o $@ $^

$(BUILD)/%.hex: examples/%.asm tools/assemble.py | $(BUILD)
	$(PYTHON) tools/assemble.py $< -o $@ --clock-hz $(CLOCK_HZ)

$(BUILD):
	mkdir -p $@
