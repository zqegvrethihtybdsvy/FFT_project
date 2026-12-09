# Standalone FFT test. Generate the notebook test vectors first.
# Execute from simulation/modelsim.
if {![file isdirectory rtl_work]} {vlib rtl_work}
vmap work rtl_work
vlog -sv ../../src/math.sv ../../src/memory.sv ../../src/fft_control.sv ../../src/fft.sv ../../src/testbenches.sv
vsim -t 1ps -voptargs=+acc work.fft_testbench
add wave *
run -all
