# Filelist for Verilator Simulation
# Comments start with #
# One file per line

# Include directories (for `include statements)
#+incdir+./rtl/include

# Define macros
+define+SIMULATION

# Package files (should come first if other files depend on them)

# Submodule files

# RTL source files
./rtl/axi_skid_bwd_pipe.sv
./rtl/axi_skid_fwd_pipe.sv
./rtl/axi_skid_buffer.sv

# Testbench files (if needed)
./tb/tb_axi_skid_buffer.sv
