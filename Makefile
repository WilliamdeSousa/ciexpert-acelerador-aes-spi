# ==========================================================
# Diretórios
# ==========================================================
RTL_DIR   = rtl
TB_DIR    = tb
SYNTH_DIR = syn
FM_DIR      = formal
FM_TCL      = $(FM_DIR)/formality.tcl
SVF_FILE    = $(SYNTH_DIR)/reports/default.svf

# ==========================================================
# Arquivos RTL e Pacotes (Ordem estrita de dependência)
# ==========================================================
PKG_FILES =

RTL_FILES = \
    $(RTL_DIR)/minisoc_aes/minisoc_aes_sbox.sv \
    $(RTL_DIR)/minisoc_aes/minisoc_aes_inv_sbox.sv \
    $(RTL_DIR)/minisoc_aes/minisoc_aes_sub_bytes.sv \
    $(RTL_DIR)/minisoc_aes/minisoc_aes_inv_sub_bytes.sv \
    $(RTL_DIR)/minisoc_aes/minisoc_aes_shift_rows.sv \
    $(RTL_DIR)/minisoc_aes/minisoc_aes_inv_shift_rows.sv \
    $(RTL_DIR)/minisoc_aes/minisoc_aes_mix_columns.sv \
    $(RTL_DIR)/minisoc_aes/minisoc_aes_inv_mix_columns.sv \
    $(RTL_DIR)/minisoc_aes/minisoc_aes_add_round_key.sv \
    $(RTL_DIR)/minisoc_aes/minisoc_aes_key_exp.sv \
    $(RTL_DIR)/minisoc_aes/minisoc_aes_dp.sv \
    $(RTL_DIR)/minisoc_aes/minisoc_aes_top.sv \
    $(RTL_DIR)/minisoc_spi/minisoc_spi.sv \
    $(RTL_DIR)/minisoc_pll/minisoc_pll_mock.sv \
    $(RTL_DIR)/minisoc_mem/minisoc_memory.sv \
    $(RTL_DIR)/minisoc_mem/minisoc_mem_mux.sv \
    $(RTL_DIR)/minisoc_top.sv

# ==========================================================
# Arquivos de Testbench
# ==========================================================
TB_FILES = \
    $(TB_DIR)/minisoc_aes_sub_shift_tb.sv \
    $(TB_DIR)/minisoc_aes_round_tb.sv \
    $(TB_DIR)/minisoc_aes_dp_tb.sv \
    $(TB_DIR)/minisoc_spi_pll_tb.sv \
    $(TB_DIR)/minisoc_aes_top_tb.sv \
    $(TB_DIR)/minisoc_top_tb.sv

# ==========================================================
# Top do testbench (outros: make run TOP=minisoc_aes_top_tb)
# ==========================================================
TOP ?= minisoc_top_tb

# ==========================================================
# Flags de Compilação e Simulação (Fluxo Unificado)
# ==========================================================
TIMESCALE = 1ns/1ps

VCS_FLAGS = -full64 \
            -sverilog \
            -timescale=$(TIMESCALE) \
            -debug_access+all \
            -kdb \
            -ntb_opts uvm \
            +lint=all,noWMIA-L,noNS \
			-debug_all

LINT_FLAGS = -full64 \
             -sverilog \
             +lint=all,noWMIA-L,noNS \
             -o simv_lint

# ==========================================================
# Lint (somente RTL, sem testbench)
# ==========================================================
lint:
	vcs $(LINT_FLAGS) $(PKG_FILES) $(RTL_FILES) -l lint.log

# ==========================================================
# Compilação / Elaboração Unificada (Gera o executável simv)
# ==========================================================
# Compilamos todos os arquivos diretamente com o vcs para que
# o pacote UVM seja visível globalmente durante todo o parsing.
compile:
	vcs $(VCS_FLAGS) -top $(TOP) $(PKG_FILES) $(RTL_FILES) $(TB_FILES)

# ==========================================================
# Simulação (Executa os cenários de teste)
# ==========================================================
run: compile
	./simv

# ==========================================================
# Análise de CDC (VC SpyGlass CDC)
# ==========================================================
cdc:
	mkdir -p cdc/reports
	vc_static_shell -f cdc/cdc.tcl -batch | tee cdc/reports/cdc_run.log

# ==========================================================
# Abrir ondas no Synopsys Verdi
# ==========================================================
wave:
	verdi -ssf $(TOP).fsdb &

# ==========================================================
# Síntese Lógica no Design Compiler
# ==========================================================
synth:
	setarch `uname -m` -R dc_shell -f $(SYNTH_DIR)/synth.tcl

synth_ff:
	CORNER=ff setarch `uname -m` -R dc_shell -f $(SYNTH_DIR)/synth.tcl

# ==========================================================
# Regra de Arquivo: Gera o TCL BASE apenas se ele NÃO existir
# ==========================================================
$(FM_TCL):
	@echo "==> [Formality] $(FM_TCL) não encontrado. Gerando esqueleto inicial..."
	@mkdir -p $(FM_DIR)
	fm_mk_script -output $(FM_TCL) $(SVF_FILE)
	@echo "==> [ATENÇÃO] Altere o arquivo $(FM_TCL) para incluir a Netlist (read_verilog -i ...) antes de rodar o 'make formality'."

# Alvo para forçar a regeração do script TCL se necessário no futuro
fm_gen:
	@echo "==> [Formality] Regerando o script TCL base..."
	@mkdir -p $(FM_DIR)
	fm_mk_script -output $(FM_TCL) $(SVF_FILE)

# ==========================================================
# Alvo Principal: Roda a Verificação sem Sobrescrever
# ==========================================================
formality: $(FM_TCL)
	@echo "==> [Formality] Executando verificação de equivalência com o script customizado..."
	fm_shell -f $(FM_TCL) | tee formality_run.log
# ==========================================================
# Limpeza da síntese
# ==========================================================
clean_synth:
	rm -rf \
		work \
		$(SYNTH_DIR)/work \
		$(SYNTH_DIR)/reports/*.rpt \
		$(SYNTH_DIR)/reports/ff/*.rpt \
		$(SYNTH_DIR)/*.rpt \
		$(SYNTH_DIR)/*.ddc \
		$(SYNTH_DIR)/*.db \
		$(SYNTH_DIR)/*_syn.v \
		Synopsys_stack_trace* \
		crte_*

# ==========================================================
# Limpeza da simulação
# ==========================================================
clean_sim:
	rm -rf \
		csrc \
		simv* \
		*.daidir \
		novas* \
		AN.DB \
		ucli.key \
		verdi* \
		DVEfiles \
		.vlogan* \
		*.fsdb \
		*.vcd \
		*.log \
		command.log \
		filename.log \
		default.svf \
		vc_hdrs.h \
		vcst_rtdb \
		vcst_*.log \
		.vcstPref

# ==========================================================
# Limpeza do Formality
# ==========================================================
clean_fm:
	rm -rf \
		$(FM_DIR)/*.log \
		$(FM_DIR)/FM_WORK* \
		$(FM_DIR)/reports \
		$(FM_DIR)/formality_svf \
		FM_WORK* \
		*.log
# ==========================================================
# Limpeza total
# ==========================================================
clean: clean_sim clean_synth clean_fm

.PHONY: lint compile run cdc wave synth synth_ff fm_gen formality clean clean_sim clean_synth clean_fm