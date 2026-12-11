// Top-level do MiniSoC AES (Block Guide, seções 2, 3, 4.2 e 10).
// Conecta minisoc_spi, minisoc_pll_mock, minisoc_aes_top e a memória
// compartilhada, e expõe somente as interfaces CLK, RESET, SPI e MEMORY DATA.
module minisoc_top #(
  parameter int unsigned SYS_RST_CYCLES = 16  // ciclos de sys_clk após o lock
) (
  // CLK
  input  logic        clk,          // referência de 2 GHz, always-on
  // RESET
  input  logic        rst_n,
  // SPI
  input  logic        spi_sclk,
  input  logic        spi_cs_n,
  input  logic        spi_mosi,
  output logic        spi_miso,
  // MEMORY DATA
  input  logic        mem_clk,
  input  logic [31:0] mem_i_data,
  input  logic        mem_i_wr_en,
  input  logic [9:0]  mem_i_addr,
  output logic [31:0] mem_o_data
);
  // ========================================================
  // Reset do domínio clk: assíncrono na ativação, síncrono na liberação
  // ========================================================
  logic [1:0] clk_rst_q;
  logic       clk_rst_n;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) clk_rst_q <= 2'b00;
    else        clk_rst_q <= {clk_rst_q[0], 1'b1};
  end

  assign clk_rst_n = clk_rst_q[1];

  // ========================================================
  // Reset do domínio mem_clk (lado externo do mux da memória)
  // ========================================================
  logic [1:0] mem_rst_q;
  logic       mem_rst_n;

  always_ff @(posedge mem_clk or negedge rst_n) begin
    if (!rst_n) mem_rst_q <= 2'b00;
    else        mem_rst_q <= {mem_rst_q[0], 1'b1};
  end

  assign mem_rst_n = mem_rst_q[1];

  // ========================================================
  // SPI front-end e banco de registradores
  // ========================================================
  logic [127:0] cfg_key, cfg_iv;
  logic [63:0]  cfg_counter;
  logic [31:0]  cfg_num_blocks;
  logic [2:0]   cfg_mode;
  logic         cfg_decrypt, start_toggle;
  logic         aes_busy, aes_done, aes_error;
  logic [8:0]   aes_blocks_done_gray;
  logic         mem_sel_aes, pll_enable, pll_locked;
  logic [1:0]   pll_div_sel;

  minisoc_spi u_spi (
    .i_clk                  (clk),
    .i_rst_n                (clk_rst_n),
    .i_spi_sclk             (spi_sclk),
    .i_spi_cs_n             (spi_cs_n),
    .i_spi_mosi             (spi_mosi),
    .o_spi_miso             (spi_miso),
    .o_cfg_key              (cfg_key),
    .o_cfg_iv               (cfg_iv),
    .o_cfg_counter          (cfg_counter),
    .o_cfg_num_blocks       (cfg_num_blocks),
    .o_cfg_mode             (cfg_mode),
    .o_cfg_decrypt          (cfg_decrypt),
    .o_start_toggle         (start_toggle),
    .i_aes_busy             (aes_busy),
    .i_aes_done             (aes_done),
    .i_aes_error            (aes_error),
    .i_aes_blocks_done_gray (aes_blocks_done_gray),
    .o_mem_sel_aes          (mem_sel_aes),
    .o_pll_enable           (pll_enable),
    .o_pll_div_sel          (pll_div_sel),
    .i_pll_locked           (pll_locked)
  );

  // ========================================================
  // PLL mock
  // ========================================================
  logic sys_clk;

  minisoc_pll_mock u_pll (
    .i_clk     (clk),
    .i_rst_n   (clk_rst_n),
    .i_enable  (pll_enable),
    .i_div_sel (pll_div_sel),
    .o_sys_clk (sys_clk),
    .o_locked  (pll_locked)
  );

  // ========================================================
  // Reset do domínio sys_clk (Block Guide, seção 4.2)
  // ========================================================
  // Fica em reset enquanto o PLL não está travado (o sys_clk está
  // parado) e é liberado SYS_RST_CYCLES ciclos de sys_clk depois do lock.
  // Se o lock cair, o domínio volta ao reset imediatamente.
  localparam int unsigned CNT_W = $clog2(SYS_RST_CYCLES + 1);

  logic             sys_arst_n;
  logic [1:0]       sys_sync_q;
  logic [CNT_W-1:0] sys_cnt_q;
  logic             sys_rst_n;

  assign sys_arst_n = clk_rst_n & pll_locked;

  always_ff @(posedge sys_clk or negedge sys_arst_n) begin
    if (!sys_arst_n) sys_sync_q <= 2'b00;
    else             sys_sync_q <= {sys_sync_q[0], 1'b1};
  end

  // o contador usa o reset já sincronizado (liberação síncrona ao sys_clk)
  logic sys_sync_rst_n;
  assign sys_sync_rst_n = sys_sync_q[1];

  always_ff @(posedge sys_clk or negedge sys_sync_rst_n) begin
    if (!sys_sync_rst_n) begin
      sys_cnt_q <= '0;
      sys_rst_n <= 1'b0;
    end else if (!sys_rst_n) begin
      if (sys_cnt_q == CNT_W'(SYS_RST_CYCLES - 1))
        sys_rst_n <= 1'b1;
      else
        sys_cnt_q <= sys_cnt_q + 1'b1;
    end
  end

  // ========================================================
  // AES engine
  // ========================================================
  logic [9:0]  aes_mem_addr;
  logic [31:0] aes_mem_data, mem_rdata;
  logic        aes_mem_wr_en;

  minisoc_aes_top u_aes (
    .i_clk              (sys_clk),
    .i_rst_n            (sys_rst_n),
    .i_start_toggle     (start_toggle),
    .i_cfg_key          (cfg_key),
    .i_cfg_iv           (cfg_iv),
    .i_cfg_counter      (cfg_counter),
    .i_cfg_num_blocks   (cfg_num_blocks),
    .i_cfg_mode         (cfg_mode),
    .i_cfg_decrypt      (cfg_decrypt),
    .o_busy             (aes_busy),
    .o_done             (aes_done),
    .o_error            (aes_error),
    .o_blocks_done_gray (aes_blocks_done_gray),
    .o_mem_addr         (aes_mem_addr),
    .o_mem_data         (aes_mem_data),
    .o_mem_wr_en        (aes_mem_wr_en),
    .i_mem_rdata        (mem_rdata)
  );

  // ========================================================
  // Memória compartilhada: Mem Mux e matriz 1024 x 32
  // ========================================================
  logic        port_clk, port_wr_en;
  logic [9:0]  port_addr;
  logic [31:0] port_data;

  minisoc_mem_mux u_mem_mux (
    .i_mem_sel_aes (mem_sel_aes),
    .i_ext_clk     (mem_clk),
    .i_ext_rst_n   (mem_rst_n),
    .i_ext_addr    (mem_i_addr),
    .i_ext_data    (mem_i_data),
    .i_ext_wr_en   (mem_i_wr_en),
    .i_aes_clk     (sys_clk),
    .i_aes_rst_n   (sys_rst_n),
    .i_aes_addr    (aes_mem_addr),
    .i_aes_data    (aes_mem_data),
    .i_aes_wr_en   (aes_mem_wr_en),
    .o_mem_clk     (port_clk),
    .o_mem_addr    (port_addr),
    .o_mem_data    (port_data),
    .o_mem_wr_en   (port_wr_en)
  );

  minisoc_memory u_mem (
    .i_clk   (port_clk),
    .i_addr  (port_addr),
    .i_data  (port_data),
    .i_wr_en (port_wr_en),
    .o_data  (mem_rdata)
  );

  // o dado lido vai ao mesmo tempo para o AES e para a interface externa
  assign mem_o_data = mem_rdata;
endmodule
