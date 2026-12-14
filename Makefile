# ====================================================
# Makefile for Verilator simulation of axi_skid_buffer.sv
# ====================================================

TOP     = tb_axi_skid_buffer
FILELIST = filelist.f
OUTDIR  = build
EXE     = $(OUTDIR)/$(TOP)
WAVES   = $(TOP).vcd
SRCS    = $(wildcard rtl/*.sv tb/*.sv)

# Verilator flags
#VERILATOR_FLAGS = -Wall -Wno-fatal --cc --exe --build --trace
VERILATOR_FLAGS = -Wall -Wno-fatal --binary --trace \
                  -O3 -CFLAGS "-std=c++17" \
                  --trace-structs \
                  --assert \
                  --timing \
                  --top-module $(TOP) -f $(FILELIST)

# Default target
all: run

# Build simulation
$(EXE): $(FILELIST) $(SRCS)
	@mkdir -p $(OUTDIR)
	verilator $(VERILATOR_FLAGS) -o $(TOP)
	mv obj_dir/$(TOP) $(EXE)

# Run simulation
run: $(EXE)
	@echo "=== Running $(TOP) Simulation ==="
	$(EXE)
	@echo "=== Simulation Complete ==="

# View waveform
wave: 
	@echo "Opening GTKWave..."
	gtkwave $(WAVES) &

# Clean generated files
clean:
	rm -rf $(OUTDIR) obj_dir logs *.vcd

.PHONY: all run wave clean
