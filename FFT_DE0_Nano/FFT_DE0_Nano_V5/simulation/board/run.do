# Run from the FFT project root: vsim -c -do simulation/board/run.do
onerror {quit -code 1}
onbreak {quit -code 1}
if {![file isdirectory work]} {vlib work}
vlog -sv src/math.sv src/memory.sv src/fft_control.sv src/fft.sv board/MyARM_Pipelined.sv board/spi_mailbox.sv board/fft_peripheral.sv board/system_pll.sv board/fft_de0_nano.sv simulation/board/fft_board_tb.sv
vsim -L altera_mf_ver -L cycloneive_ver -L altera_lnsim_ver -voptargs=+acc work.fft_board_tb
run 100 ms
set passed [examine -radix binary sim:/fft_board_tb/test_passed]
quit -code [expr {$passed ne "1"}]
