VERILATOR = verilator
VERILATOR_FLAGS = --binary -j 0 -Wall -Wno-fatal -Wno-TIMESCALEMOD --trace 

SRC_DIR = design
TB_DIR  = tb
COMMON_DIR = ../common
BUILD_DIR = build

TOP   = karnaphuli_wb_spi_top
MODES_TOP = karnaphuli_modes_test

DESIGN_SRCS = $(COMMON_DIR)/wishbone_interface.sv \
              $(COMMON_DIR)/cdc_sync.sv \
              $(SRC_DIR)/karnaphuli_wb_spi.sv

.PHONY: all compile run clean

all: compile

compile:
	@mkdir -p $(BUILD_DIR)
	$(VERILATOR) $(VERILATOR_FLAGS) \
		--Mdir $(BUILD_DIR)/top $(DESIGN_SRCS) $(TB_DIR)/$(TOP).sv \
		--top-module $(TOP)
	$(VERILATOR) $(VERILATOR_FLAGS) --assert \
		--Mdir $(BUILD_DIR)/modes $(DESIGN_SRCS) $(TB_DIR)/$(MODES_TOP).sv \
		--top-module $(MODES_TOP)

run: compile
	./$(BUILD_DIR)/top/V$(TOP)
	./$(BUILD_DIR)/modes/V$(MODES_TOP)

clean:
	rm -rf $(BUILD_DIR)
	rm -f *.vcd
	rm -f *.fst
