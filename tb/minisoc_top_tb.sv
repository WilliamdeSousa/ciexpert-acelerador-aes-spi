// ==========================================================
// Teste de ponta a ponta do minisoc_top (Block Guide, seção 9)
// ==========================================================
// Só as interfaces de topo são usadas: SPI (mestre Mode 0 de 40 bits)
// e MEMORY DATA. Cada operação segue os 14 passos do modelo de
// programação, com os vetores do modelo de referência (tb/vectors) e
// um divisor do PLL diferente. Também confere:
//   - domínio do sistema em reset enquanto o PLL não trava e liberado
//     só depois de 16 ciclos de sys_clk;
//   - ERROR para configuração inválida programada via SPI.
`timescale 1ns/1ps

module minisoc_top_tb;

  localparam real CLK_HALF  = 0.25;   // clk de 2 GHz
  localparam real SCLK_HALF = 20.0;   // spi_sclk de 25 MHz
  localparam real MEM_HALF  = 2.5;    // mem_clk de 200 MHz
  localparam int  MEM_WORDS = 1024;
  localparam int  NUM_CASES = 18;
  localparam int  SYS_RST_CYCLES = 16;

  // endereços (Block Guide, seção 6)
  localparam logic [5:0] A_KEY0        = 6'h00;
  localparam logic [5:0] A_IV0         = 6'h04;
  localparam logic [5:0] A_COUNTER_HI  = 6'h08;
  localparam logic [5:0] A_COUNTER_LO  = 6'h09;
  localparam logic [5:0] A_NUM_BLOCKS  = 6'h0A;
  localparam logic [5:0] A_AES_CONTROL = 6'h0B;
  localparam logic [5:0] A_AES_STATUS  = 6'h0C;
  localparam logic [5:0] A_SYS_CONTROL = 6'h0E;
  localparam logic [5:0] A_SYS_STATUS  = 6'h0F;
  localparam logic [5:0] A_NOP         = 6'h3F;

  // ========================================================
  // Interfaces de topo
  // ========================================================
  logic        clk = 1'b0, mem_clk = 1'b0;
  logic        rst_n;
  logic        spi_sclk, spi_cs_n, spi_mosi, spi_miso;
  logic [31:0] mem_i_data, mem_o_data;
  logic        mem_i_wr_en;
  logic [9:0]  mem_i_addr;

  always #(CLK_HALF) clk = ~clk;
  always #(MEM_HALF) mem_clk = ~mem_clk;

  minisoc_top dut (
    .clk         (clk),
    .rst_n       (rst_n),
    .spi_sclk    (spi_sclk),
    .spi_cs_n    (spi_cs_n),
    .spi_mosi    (spi_mosi),
    .spi_miso    (spi_miso),
    .mem_clk     (mem_clk),
    .mem_i_data  (mem_i_data),
    .mem_i_wr_en (mem_i_wr_en),
    .mem_i_addr  (mem_i_addr),
    .mem_o_data  (mem_o_data)
  );

  // ========================================================
  // Vetores do modelo de referência
  // ========================================================
  logic [127:0] cfg_vec [NUM_CASES * 6];
  logic [31:0]  mem_in  [NUM_CASES * MEM_WORDS];
  logic [31:0]  mem_out [NUM_CASES * MEM_WORDS];
  string        case_name [NUM_CASES];

  initial begin
    int fd;
    $readmemh("tb/vectors/aes_top_cfg.hex", cfg_vec);
    $readmemh("tb/vectors/aes_top_mem_in.hex", mem_in);
    $readmemh("tb/vectors/aes_top_mem_out.hex", mem_out);
    fd = $fopen("tb/vectors/aes_top_cases.txt", "r");
    for (int i = 0; i < NUM_CASES; i++) begin
      void'($fgets(case_name[i], fd));
      case_name[i] = case_name[i].substr(4, case_name[i].len() - 2);
    end
    $fclose(fd);
  end

  // ========================================================
  // Verificação
  // ========================================================
  int checks = 0;
  int errors = 0;

  task automatic check(string what, logic [31:0] got, logic [31:0] exp);
    checks++;
    if (got !== exp) begin
      errors++;
      $display("[FAIL] %s: obtido %08h, esperado %08h", what, got, exp);
    end
  endtask

  // ========================================================
  // Mestre SPI: Mode 0, MSB-first, 40 bits
  // ========================================================
  task automatic spi_xfer(input logic [39:0] tx, output logic [39:0] rx);
    spi_cs_n = 1'b0;
    #(SCLK_HALF);
    for (int i = 39; i >= 0; i--) begin
      spi_mosi = tx[i];
      #(SCLK_HALF);
      spi_sclk = 1'b1;
      rx[i]    = spi_miso;
      #(SCLK_HALF);
      spi_sclk = 1'b0;
    end
    #(SCLK_HALF);
    spi_cs_n = 1'b1;
    #(2 * SCLK_HALF);
  endtask

  task automatic spi_write(input logic [5:0] addr, input logic [31:0] data);
    logic [39:0] rx;
    spi_xfer({1'b0, addr, 1'b0, data}, rx);
  endtask

  task automatic spi_read(input logic [5:0] addr, output logic [31:0] data);
    logic [39:0] rx;
    spi_xfer({1'b1, addr, 1'b0, 32'h0}, rx);
    spi_xfer({1'b1, A_NOP, 1'b0, 32'h0}, rx);
    data = rx[31:0];
  endtask

  // ========================================================
  // Interface MEMORY DATA
  // ========================================================
  task automatic mem_write(input logic [9:0] addr, input logic [31:0] data);
    @(negedge mem_clk);
    mem_i_addr  = addr;
    mem_i_data  = data;
    mem_i_wr_en = 1'b1;
    @(negedge mem_clk);
    mem_i_wr_en = 1'b0;
  endtask

  task automatic mem_read(input logic [9:0] addr, output logic [31:0] data);
    @(negedge mem_clk);
    mem_i_addr  = addr;
    mem_i_wr_en = 1'b0;
    @(negedge mem_clk);
    data = mem_o_data;
  endtask

  // ========================================================
  // Sequência de reset do domínio do sistema
  // ========================================================
  // Conta as bordas de sys_clk entre o lock e a liberação do reset.
  int  rst_cycles;
  logic sys_rst_released;

  always @(posedge dut.sys_clk or negedge dut.pll_locked) begin
    if (!dut.pll_locked)     rst_cycles = 0;
    else if (!dut.sys_rst_n) rst_cycles++;
  end

  // o domínio do sistema não pode sair do reset sem o PLL travado
  always @(posedge dut.sys_rst_n) begin
    if (!dut.pll_locked) begin
      errors++;
      $display("[FAIL] sys_rst_n liberado com PLL_LOCKED = 0 em %0t", $realtime);
    end
    checks++;
    if (rst_cycles < SYS_RST_CYCLES) begin
      errors++;
      $display("[FAIL] sys_rst_n liberado após %0d ciclos de sys_clk (mínimo %0d)",
               rst_cycles, SYS_RST_CYCLES);
    end
  end

  // ========================================================
  // Operação completa pelos 14 passos do modelo de programação
  // ========================================================
  task automatic run_case(int c, logic [1:0] div);
    logic [31:0] d;
    int n, polls, mism;
    logic [127:0] key, iv;
    logic [63:0]  ctr;
    string        tag;

    n   = int'(cfg_vec[6*c + 2]);
    key = cfg_vec[6*c + 3];
    iv  = cfg_vec[6*c + 4];
    ctr = cfg_vec[6*c + 5][63:0];
    tag = $sformatf("%s, PLL /%0d", case_name[c], 1 << div);

    // PLL desligado: o domínio do sistema volta ao reset
    spi_write(A_SYS_CONTROL, 32'h0);
    check($sformatf("%s: sys_rst_n em 0 com o PLL desligado", tag), {31'h0, dut.sys_rst_n}, 32'h0);

    // 1. MEM_SEL_AES = 0 (memória com a interface externa)
    spi_write(A_SYS_CONTROL, 32'h0);
    // 2. blocos de entrada pela interface MEMORY DATA (memória inteira)
    for (int a = 0; a < MEM_WORDS; a++)
      mem_write(a[9:0], mem_in[c*MEM_WORDS + a]);
    // 3 a 5. KEY, IV e COUNTER
    for (int w = 0; w < 4; w++) begin
      spi_write(A_KEY0 + w, key[127 - 32*w -: 32]);
      spi_write(A_IV0 + w,  iv[127 - 32*w -: 32]);
    end
    spi_write(A_COUNTER_HI, ctr[63:32]);
    spi_write(A_COUNTER_LO, ctr[31:0]);
    // 6. NUM_BLOCKS
    spi_write(A_NUM_BLOCKS, n);
    // 7. MODE e DECRYPT, sem START
    spi_write(A_AES_CONTROL, {27'h0, cfg_vec[6*c][2:0], cfg_vec[6*c + 1][0], 1'b0});
    // 8. PLL_DIV_SEL e PLL_ENABLE
    spi_write(A_SYS_CONTROL, {28'h0, div, 2'b10});
    // 9. SYSTEM_STATUS até PLL_LOCKED = 1
    polls = 0;
    do begin
      spi_read(A_SYS_STATUS, d);
      polls++;
    end while (d[0] !== 1'b1 && polls < 20);
    check($sformatf("%s: PLL_LOCKED", tag), d, 32'h1);
    // 10. memória para o AES
    spi_write(A_SYS_CONTROL, {28'h0, div, 2'b11});
    // 11. START
    spi_write(A_AES_CONTROL, {27'h0, cfg_vec[6*c][2:0], cfg_vec[6*c + 1][0], 1'b1});
    // 12. AES_STATUS até DONE = 1; ERROR deve ficar em 0
    polls = 0;
    do begin
      spi_read(A_AES_STATUS, d);
      polls++;
    end while (d[1] !== 1'b1 && polls < 200);
    check($sformatf("%s: AES_STATUS (DONE, BLOCKS_DONE)", tag), d, {20'h0, 9'(n), 3'b010});
    // 13. memória de volta para a interface externa
    spi_write(A_SYS_CONTROL, {28'h0, div, 2'b10});
    // 14. resultado pela interface MEMORY DATA
    mism = 0;
    for (int a = 0; a < MEM_WORDS; a++) begin
      mem_read(a[9:0], d);
      checks++;
      if (d !== mem_out[c*MEM_WORDS + a]) begin
        errors++;
        if (mism++ < 4)
          $display("[FAIL] %s: mem[%0d] = %08h, esperado %08h", tag, a, d, mem_out[c*MEM_WORDS + a]);
      end
    end
    $display("concluído: %s (%0d leituras de AES_STATUS)", tag, polls);
  endtask

  // configuração inválida programada via SPI
  task automatic run_invalid(string what, logic [2:0] mode, logic [31:0] num_blocks);
    logic [31:0] d;
    int polls;
    spi_write(A_NUM_BLOCKS, num_blocks);
    spi_write(A_SYS_CONTROL, 32'h0000_000B);  // /4, PLL ligado, memória com o AES
    spi_write(A_AES_CONTROL, {27'h0, mode, 1'b0, 1'b1});
    polls = 0;
    do begin
      spi_read(A_AES_STATUS, d);
      polls++;
    end while (d[1] !== 1'b1 && polls < 50);
    check($sformatf("%s: AES_STATUS (ERROR, DONE)", what), d, 32'h0000_0006);
  endtask

  initial begin
    $fsdbDumpfile("minisoc_top_tb.fsdb");
    $fsdbDumpvars(0, minisoc_top_tb);
  end

  initial begin
    logic [31:0] d;
    rst_n       = 1'b0;
    spi_sclk    = 1'b0;
    spi_cs_n    = 1'b1;
    spi_mosi    = 1'b0;
    mem_i_addr  = '0;
    mem_i_data  = '0;
    mem_i_wr_en = 1'b0;
    #20 rst_n = 1'b1;
    #20;

    // após o reset: PLL desligado, sys_clk parado, domínio do sistema em reset
    spi_read(A_SYS_STATUS, d);
    check("PLL_LOCKED após o reset", d, 32'h0);
    spi_read(A_AES_STATUS, d);
    check("AES_STATUS após o reset", d, 32'h0);
    check("sys_rst_n após o reset", {31'h0, dut.sys_rst_n}, 32'h0);

    // um caso de cada modo e sentido, nos quatro divisores
    run_case(1,  2'b00);   // ECB cifra 2 blocos, /1
    run_case(4,  2'b01);   // ECB decifra 2 blocos, /2
    run_case(7,  2'b10);   // CBC cifra 2 blocos, /4
    run_case(11, 2'b11);   // CBC decifra 256 blocos, /8
    run_case(14, 2'b00);   // CTR cifra 256 blocos (contador dá a volta), /1
    run_case(15, 2'b01);   // CTR decifra 1 bloco, /2

    run_invalid("NUM_BLOCKS = 0 via SPI", 3'b000, 32'd0);
    run_invalid("MODE = 111 via SPI",     3'b111, 32'd1);

    $display("==========================================================");
    if (errors == 0)
      $display("PASS: %0d verificações, 0 erros", checks);
    else
      $display("FAIL: %0d verificações, %0d erros", checks, errors);
    $display("==========================================================");
    $finish;
  end

endmodule
