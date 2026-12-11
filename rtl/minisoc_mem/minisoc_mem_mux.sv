// Arbitragem do porto da memória (Mem Mux, Block Guide, seção 7.2).
// MEM_SEL_AES define quem possui o porto: endereço, dado, write-enable
// e clock vêm da interface MEMORY DATA (0) ou do AES engine (1).
module minisoc_mem_mux (
  input  logic        i_mem_sel_aes,   // domínio clk, quase estático

  // interface MEMORY DATA
  input  logic        i_ext_clk,
  input  logic        i_ext_rst_n,     // reset sincronizado no mem_clk
  input  logic [9:0]  i_ext_addr,
  input  logic [31:0] i_ext_data,
  input  logic        i_ext_wr_en,

  // AES engine
  input  logic        i_aes_clk,
  input  logic        i_aes_rst_n,     // reset do domínio sys_clk
  input  logic [9:0]  i_aes_addr,
  input  logic [31:0] i_aes_data,
  input  logic        i_aes_wr_en,

  // porto da memória
  output logic        o_mem_clk,
  output logic [9:0]  o_mem_addr,
  output logic [31:0] o_mem_data,
  output logic        o_mem_wr_en
);
  // ========================================================
  // Mux de clock sem glitch
  // ========================================================
  // Cada lado sincroniza, em 2 FF no próprio clock, a seleção e o
  // enable do outro lado (cada sinal no seu sincronizador). O enable
  // só é liberado na borda de descida, com o clock em 0, e só depois
  // de o outro lado ter desligado o dele.
  logic [1:0] aes_sel_q, aes_oth_q;   // sel e ext_en no sys_clk
  logic [1:0] ext_sel_q, ext_oth_q;   // ~sel e aes_en no mem_clk
  logic       aes_en_q, ext_en_q;

  always_ff @(posedge i_aes_clk or negedge i_aes_rst_n) begin
    if (!i_aes_rst_n) begin
      aes_sel_q <= 2'b00;
      aes_oth_q <= 2'b11;
    end else begin
      aes_sel_q <= {aes_sel_q[0], i_mem_sel_aes};
      aes_oth_q <= {aes_oth_q[0], ext_en_q};
    end
  end

  always_ff @(negedge i_aes_clk or negedge i_aes_rst_n) begin
    if (!i_aes_rst_n) aes_en_q <= 1'b0;
    else              aes_en_q <= aes_sel_q[1] & ~aes_oth_q[1];
  end

  always_ff @(posedge i_ext_clk or negedge i_ext_rst_n) begin
    if (!i_ext_rst_n) begin
      ext_sel_q <= 2'b00;
      ext_oth_q <= 2'b11;
    end else begin
      ext_sel_q <= {ext_sel_q[0], ~i_mem_sel_aes};
      ext_oth_q <= {ext_oth_q[0], aes_en_q};
    end
  end

  always_ff @(negedge i_ext_clk or negedge i_ext_rst_n) begin
    if (!i_ext_rst_n) ext_en_q <= 1'b0;
    else              ext_en_q <= ext_sel_q[1] & ~ext_oth_q[1];
  end

  assign o_mem_clk = (i_aes_clk & aes_en_q) | (i_ext_clk & ext_en_q);

  // ========================================================
  // Mux do porto: segue o clock que está habilitado
  // ========================================================
  assign o_mem_addr  = aes_en_q ? i_aes_addr  : i_ext_addr;
  assign o_mem_data  = aes_en_q ? i_aes_data  : i_ext_data;
  assign o_mem_wr_en = aes_en_q ? i_aes_wr_en : i_ext_wr_en;
endmodule
