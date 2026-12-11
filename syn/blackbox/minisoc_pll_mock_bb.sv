// Caixa-preta do PLL mock para a síntese e a equivalência.
// Só as portas: o PLL real seria uma macro analógica (LIM-PLL-01).
module minisoc_pll_mock (
  input  logic       i_clk,
  input  logic       i_rst_n,
  input  logic       i_enable,
  input  logic [1:0] i_div_sel,
  output logic       o_sys_clk,
  output logic       o_locked
);
endmodule
