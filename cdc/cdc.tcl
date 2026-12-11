# Análise de CDC do minisoc_top com o VC SpyGlass CDC.
# Uso (na raiz do projeto): make cdc
set_app_var enable_cdc true

set rtl_files [list \
  rtl/minisoc_aes/minisoc_aes_sbox.sv \
  rtl/minisoc_aes/minisoc_aes_inv_sbox.sv \
  rtl/minisoc_aes/minisoc_aes_sub_bytes.sv \
  rtl/minisoc_aes/minisoc_aes_inv_sub_bytes.sv \
  rtl/minisoc_aes/minisoc_aes_shift_rows.sv \
  rtl/minisoc_aes/minisoc_aes_inv_shift_rows.sv \
  rtl/minisoc_aes/minisoc_aes_mix_columns.sv \
  rtl/minisoc_aes/minisoc_aes_inv_mix_columns.sv \
  rtl/minisoc_aes/minisoc_aes_add_round_key.sv \
  rtl/minisoc_aes/minisoc_aes_key_exp.sv \
  rtl/minisoc_aes/minisoc_aes_dp.sv \
  rtl/minisoc_aes/minisoc_aes_top.sv \
  rtl/minisoc_spi/minisoc_spi.sv \
  rtl/minisoc_pll/minisoc_pll_mock.sv \
  rtl/minisoc_mem/minisoc_memory.sv \
  rtl/minisoc_mem/minisoc_mem_mux.sv \
  rtl/minisoc_top.sv]

analyze -format sverilog $rtl_files
elaborate minisoc_top

# clocks (Block Guide, seção 4.3); sys_clk sai do PLL mock
create_clock -name clk      -period 0.5  [get_ports clk]
create_clock -name spi_sclk -period 40.0 [get_ports spi_sclk]
create_clock -name mem_clk  -period 5.0  [get_ports mem_clk]
create_clock -name sys_clk  -period 0.5  [get_pins u_pll/o_sys_clk]
set_clock_groups -asynchronous -group clk -group spi_sclk -group mem_clk -group sys_clk

create_reset [get_ports rst_n] -sense low

# portas de topo associadas ao clock de cada interface
set_input_delay  -clock spi_sclk 0 [get_ports {spi_mosi spi_cs_n}]
set_output_delay -clock spi_sclk 0 [get_ports spi_miso]
set_input_delay  -clock mem_clk  0 [get_ports {mem_i_data mem_i_wr_en mem_i_addr}]
set_output_delay -clock mem_clk  0 [get_ports mem_o_data]

source cdc/cdc_waivers.tcl

check_cdc
report_violations -app cdc -verbose -file cdc/reports/cdc_violations.rpt
report_violations -app cdc -verbose -include_waived -file cdc/reports/cdc_violations_waived.rpt
