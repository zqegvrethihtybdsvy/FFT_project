create_clock -name CLOCK_50 -period 20.000 [get_ports CLOCK_50]
derive_pll_clocks
derive_clock_uncertainty
# SPI inputs are asynchronous, oversampled using two flip-flops per input.
set_false_path -from [get_ports {SPI_CS_N SPI_SCLK SPI_MOSI}] -to [get_registers {*|cs_pipe[0] *|sclk_pipe[0] *|mosi_pipe[0]}]
