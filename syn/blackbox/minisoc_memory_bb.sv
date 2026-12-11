// Caixa-preta da memória 1024 x 32 para a síntese e a equivalência.
// Só as portas: o conteúdo seria uma macro de SRAM do PDK.
module minisoc_memory (
  input  logic        i_clk,
  input  logic [9:0]  i_addr,
  input  logic [31:0] i_data,
  input  logic        i_wr_en,
  output logic [31:0] o_data
);
endmodule
