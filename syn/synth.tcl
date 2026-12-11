# ==========================================================
# Síntese lógica do minisoc_top (Design Compiler)
# ==========================================================
# Uso (na raiz do projeto): make synth
# Biblioteca: SAED32 RVT, corner típica (tt, 1,05 V, 25 °C).
# minisoc_memory e minisoc_pll_mock entram como caixas-pretas.

set LIB_DIR  /Tools/PDK/SAED32/EDK_Digital/lib/stdcell_rvt/db_nldm
set LIB_NAME saed32rvt_tt1p05v25c
set TOP      minisoc_top
set OUT      syn/reports
set NET      syn/netlist

file mkdir $OUT $NET syn/work

set_app_var search_path    ". $LIB_DIR"
set_app_var target_library "$LIB_NAME.db"
set_app_var link_library   "* $LIB_NAME.db"

# guia para o Formality (semana 9)
set_svf $OUT/default.svf

define_design_lib WORK -path syn/work

# ----------------------------------------------------------
# Leitura: RTL v1.0, com a memória e o PLL como caixas-pretas
# ----------------------------------------------------------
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
  rtl/minisoc_mem/minisoc_mem_mux.sv \
  syn/blackbox/minisoc_memory_bb.sv \
  syn/blackbox/minisoc_pll_mock_bb.sv \
  rtl/minisoc_top.sv]

analyze -format sverilog $rtl_files
elaborate $TOP
current_design $TOP
link

# caixas-pretas: preservadas como estão, sem otimização através delas
set_dont_touch [get_cells {u_mem u_pll}]

check_design > $OUT/check_design_pre.rpt

# ----------------------------------------------------------
# Restrições e compilação
# ----------------------------------------------------------
source syn/constraints.sdc

# hierarquia preservada: área e potência por bloco e equivalência mais simples
if {[catch {compile_ultra -no_autoungroup} msg]} {
  puts "compile_ultra indisponível ($msg); usando compile"
  compile -map_effort high
}

# ----------------------------------------------------------
# Relatórios
# ----------------------------------------------------------
check_design                                   > $OUT/check_design.rpt
report_qor                                     > $OUT/qor.rpt
report_area -hierarchy                         > $OUT/area.rpt
report_reference -hierarchy                    > $OUT/reference.rpt
report_timing -delay_type max -max_paths 10 -nworst 1 -input_pins -nets \
                                               > $OUT/timing_max.rpt
report_timing -delay_type min -max_paths 5     > $OUT/timing_min.rpt
report_constraint -all_violators               > $OUT/violators.rpt
report_clock -attributes                       > $OUT/clocks.rpt
report_power -hierarchy                        > $OUT/power.rpt
report_clock_gating                            > $OUT/clock_gating.rpt

# latches: o critério de aceite exige zero
set latches [all_registers -level_sensitive]
set fd [open $OUT/latches.rpt w]
puts $fd "Latches inferidos: [sizeof_collection $latches]"
foreach_in_collection l $latches { puts $fd [get_object_name $l] }
close $fd

# ----------------------------------------------------------
# Saídas
# ----------------------------------------------------------
change_names -rules verilog -hierarchy
write -format verilog -hierarchy -output $NET/${TOP}_syn.v
write -format ddc     -hierarchy -output $NET/${TOP}_syn.ddc
write_sdc $NET/${TOP}_syn.sdc
set_svf -off

exit
