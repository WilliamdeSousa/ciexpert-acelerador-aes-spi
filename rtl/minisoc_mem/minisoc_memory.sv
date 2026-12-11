// Memória compartilhada 1024 x 32 (Block Guide, seção 7).
// Single-port síncrona, sem reset no conteúdo. O porto (endereço, dado,
// write-enable e clock) vem do minisoc_mem_mux, que faz a arbitragem.
// Na síntese, este módulo é tratado como caixa-preta.
module minisoc_memory (
  input  logic        i_clk,
  input  logic [9:0]  i_addr,
  input  logic [31:0] i_data,
  input  logic        i_wr_en,   // 1 = escrita; 0 = leitura
  output logic [31:0] o_data     // dado lido, 1 ciclo depois do endereço
);
  logic [31:0] mem_q [1024];
  logic [31:0] rdata_q;

  always_ff @(posedge i_clk) begin
    if (i_wr_en)
      mem_q[i_addr] <= i_data;
    else
      rdata_q <= mem_q[i_addr];
  end

  assign o_data = rdata_q;
endmodule
