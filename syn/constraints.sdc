# ==========================================================
# Restrições de timing do minisoc_top (RTL v1.0)
# ==========================================================
# Frequências-alvo: pior caso de cada clock (Block Guide, seção 4).
# O sys_clk é o /1 do PLL (2 GHz): se fechar nele, fecha em /2, /4 e /8.

# ----------------------------------------------------------
# Clocks
# ----------------------------------------------------------
create_clock -name clk      -period 0.5  [get_ports clk]
create_clock -name spi_sclk -period 40.0 [get_ports spi_sclk]
create_clock -name mem_clk  -period 5.0  [get_ports mem_clk]
# sys_clk nasce na saída do PLL (caixa-preta)
create_clock -name sys_clk  -period 0.5  [get_pins u_pll/o_sys_clk]

# clocks ideais (sem árvore de clock): margem para jitter e skew
set_clock_uncertainty 0.05 [get_clocks {clk sys_clk}]
set_clock_uncertainty 0.20 [get_clocks {spi_sclk mem_clk}]

# sem relação de fase: os cruzamentos são tratados pelos
# sincronizadores e verificados na análise de CDC (make cdc)
set_clock_groups -asynchronous \
  -group clk -group sys_clk -group spi_sclk -group mem_clk

# ----------------------------------------------------------
# Entradas e saídas: 20% do período do clock da interface
# ----------------------------------------------------------
set_input_delay  8.0 -clock spi_sclk [get_ports {spi_mosi spi_cs_n}]
# MISO sai na borda de descida e o mestre amostra na subida seguinte
set_output_delay 8.0 -clock spi_sclk [get_ports spi_miso]
set_input_delay  1.0 -clock mem_clk  [get_ports {mem_i_data mem_i_wr_en mem_i_addr}]
set_output_delay 1.0 -clock mem_clk  [get_ports mem_o_data]

# reset assíncrono: liberação tratada pelos sincronizadores de reset
set_false_path -from [get_ports rst_n]

# ----------------------------------------------------------
# Ambiente
# ----------------------------------------------------------
set_driving_cell -lib_cell NBUFFX2_RVT [remove_from_collection [all_inputs] [get_ports {clk spi_sclk mem_clk}]]
set_load 0.01 [all_outputs]
