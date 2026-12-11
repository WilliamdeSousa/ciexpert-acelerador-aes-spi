# Waivers da análise de CDC do minisoc_top.
# Cada waiver corresponde a um cruzamento intencional, justificado no
# relatório da semana 7 (seção de CDC) e na microarquitetura (seção 7).

# W1. Porto da memória: a matriz é acessada pelo dono do porto, com o
# clock do dono (mux de clock sem glitch). A posse é exclusiva
# (REQ-MEM-03) e só troca com os dois lados ociosos (seção 7.2).
waive_violation -add W1_mem_port_ext -tag CDC_UNSYNC_NOSCHEME \
  -filter {DestObject =~ "u_mem/*"} \
  -comment "Porto da memória: posse exclusiva por MEM_SEL_AES, clock do dono via mux sem glitch"
waive_violation -add W1_mem_rdata -tag CDC_UNSYNC_NOSCHEME \
  -filter {SrcObject =~ "u_mem/rdata_q*"} \
  -comment "Dado lido da memória: gerado pelo clock do dono do porto e lido só pelo dono"

# W2. Dado de leitura do SPI: rdata_q só muda no fim do READ request e
# fica parado durante toda a transação de retorno (seção 4 da microarquitetura).
waive_violation -add W2_spi_rdata -tag CDC_UNSYNC_NOSCHEME \
  -filter {SrcObject =~ "u_spi/rdata_q*"} \
  -comment "rdata_q estável durante a 2ª transação SPI por protocolo"

# W3. Reset do domínio spi_sclk: o spi_sclk só existe durante uma
# transação (CPOL = 0, parado com CS alto), então não há como sincronizar
# a liberação; o contador e o MISO também são zerados pelo CS alto.
waive_violation -add W3_spi_reset -tag CDC_UNSYNC_ASYNCRESET \
  -filter {DestObject =~ "u_spi/*"} \
  -comment "spi_sclk parado na liberação do reset (barramento ocioso)"

# W4. Reconvergência intencional: status lido como amostra (BUSY, DONE,
# ERROR independentes e BLOCKS_DONE em Gray) e a lógica de exclusão do mux
# de clock, que depende da ordem dos enables e não de coerência no mesmo ciclo.
waive_violation -add W4_reconv_status -tag CDC_COHERENCY_RECONV_COMB \
  -comment "Status amostrado; BLOCKS_DONE em Gray"
waive_violation -add W4_reconv_bus -tag CDC_COHERENCY_BUS_NOCONV \
  -comment "Status amostrado; BLOCKS_DONE em Gray"
waive_violation -add W4_reconv_async_comb -tag CDC_COHERENCY_ASYNCSRCS_RECONV_COMB \
  -comment "Mux de clock: seleção e enable do outro lado sincronizados separadamente; exclusão pela ordem dos enables"
waive_violation -add W4_reconv_async_seq -tag CDC_COHERENCY_ASYNCSRCS_RECONV_SEQ \
  -comment "Toggles de frame e START e status: eventos independentes, sem relação de coerência"

# W5. Estrutura de clock e reset intencional: clock gating do PLL mock e
# mux de clock da memória (sem glitch por construção), rst_n distribuído
# para os sincronizadores de reset de cada domínio.
waive_violation -add W5_clock_glitch -tag SETUP_CLOCK_GLITCH \
  -comment "Clock gating do PLL e mux de clock da memória com enables na borda de descida"
waive_violation -add W5_clock_overlap -tag SETUP_ASYNC_CLOCK_OVERLAP \
  -comment "Mux de clock da memória: enables mutuamente exclusivos"
waive_violation -add W5_rst_multiclock -tag SETUP_INPUT_MULTICLOCK_LOAD \
  -comment "rst_n vai ao sincronizador de reset de cada domínio"
waive_violation -add W5_rst_port -tag SETUP_PORT_PARTIALLY_CONSTRAINED \
  -comment "rst_n é assíncrono, sem clock associado"

# W6. Resets compostos de propósito: sys_arst_n = reset & PLL_LOCKED
# (domínio do sistema em reset sem lock, seção 4.2) e o reset do contador
# de bits do SPI = reset & ~CS. As duas entradas de cada AND vêm de
# flip-flops ou portas que não mudam juntas em sentidos opostos.
waive_violation -add W6_reset_combo -tag INTEGRITY_ASYNCRESET_COMBO_MUX \
  -comment "Resets compostos intencionais: rst & PLL_LOCKED e rst & ~spi_cs_n"
# O clk chega ao sys_clk pelo /1 do PLL mock; sys_clk é declarado na saída do PLL.
waive_violation -add W6_clock_overwrite -tag SETUP_ASYNC_CLOCK_OVERWRITE \
  -comment "sys_clk declarado na saída do PLL mock sobrescreve o clk propagado pelo /1"
