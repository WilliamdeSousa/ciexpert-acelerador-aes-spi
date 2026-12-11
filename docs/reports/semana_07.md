# Relatório — Semana 07: Integração do top-level e RTL v1.0

> Entrega: 04/12/2026.
> Referências: Block Guide do MiniSoC AES v1.0.0 (seções 3, 4.2, 7, 9 e 10) e [documento de microarquitetura](../architecture/microarquitetura.md) (seções 6, 7 e 8).

## 1. O que foi feito

- `minisoc_top`: conexão de `minisoc_spi`, `minisoc_pll_mock`, `minisoc_aes_top` e da memória, com as interfaces CLK, RESET, SPI e MEMORY DATA do Block Guide.
- Sequência de reset por domínio, com o domínio do sistema em reset até o lock do PLL e mais 16 ciclos de `sys_clk`.
- Divisão da memória em `minisoc_memory` (só a matriz, caixa-preta na síntese) e `minisoc_mem_mux` (Mem Mux, sintetizado).
- Teste de ponta a ponta `minisoc_top_tb` com os 14 passos do modelo de programação.
- Análise de CDC com o VC SpyGlass CDC (`make cdc`), com correções no RTL e waivers justificados.
- RTL v1.0 para o verificador parceiro.

## 2. Implementação

### 2.1 `minisoc_top`

Interfaces exatamente como na seção 3 do Block Guide:

| Grupo | Sinal | Dir. | Largura |
|---|---|---|---|
| CLK | `clk` | I | 1 |
| RESET | `rst_n` | I | 1 |
| SPI | `spi_sclk`, `spi_cs_n`, `spi_mosi` | I | 1 |
| SPI | `spi_miso` | O | 1 |
| MEMORY DATA | `mem_clk`, `mem_i_wr_en` | I | 1 |
| MEMORY DATA | `mem_i_data` | I | 32 |
| MEMORY DATA | `mem_i_addr` | I | 10 |
| MEMORY DATA | `mem_o_data` | O | 32 |

```mermaid
flowchart LR
    SPI["minisoc_spi<br/>(clk, spi_sclk)"] -- "config, START (toggle)" --> AES["minisoc_aes_top<br/>(sys_clk)"]
    AES -- "status (Gray)" --> SPI
    SPI -- "PLL_ENABLE, PLL_DIV_SEL" --> PLL["minisoc_pll_mock<br/>(clk)"]
    PLL -- "locked" --> SPI
    PLL -- "sys_clk" --> AES
    PLL -- "locked" --> RST["reset do sys_clk<br/>(2 FF + 16 ciclos)"]
    RST -- "sys_rst_n" --> AES
    SPI -- "MEM_SEL_AES" --> MUX["minisoc_mem_mux"]
    AES -- "addr, data, wr_en" --> MUX
    EXT(["MEMORY DATA"]) --> MUX
    MUX -- "clock e porto" --> MEM[("minisoc_memory<br/>1024 x 32")]
    MEM -- "rdata" --> AES
    MEM -- "mem_o_data" --> EXT
```

O arquivo `minisoc_top.sv` também contém os sincronizadores de reset. Assim, cada bloco recebe um reset já tratado para o seu domínio.

### 2.2 Sequência de reset

| Domínio | Reset | Liberação |
|---|---|---|
| `clk` | `rst_n` | síncrona ao `clk` (2 FF) |
| `mem_clk` (lado externo do Mem Mux) | `rst_n` | síncrona ao `mem_clk` (2 FF) |
| `sys_clk` | `rst_n` ou PLL sem lock | 2 FF no `sys_clk` e mais 16 ciclos (`SYS_RST_CYCLES`) |
| `spi_sclk` | reset do `clk` e `spi_cs_n` alto | sem sincronizador, porque o `spi_sclk` só existe durante uma transação |

- O reset do domínio do sistema entra assim que o lock cai e só sai depois do lock, de 2 ciclos de sincronização e de 16 ciclos de `sys_clk`. Isso atende à seção 4.2 do Block Guide.
- Se o PLL for desabilitado, o domínio do sistema volta ao reset, e o AES perde o estado e o status (DONE, ERROR e BLOCKS_DONE vão a 0).

### 2.3 Memória: `minisoc_memory` e `minisoc_mem_mux`

- **`minisoc_memory`:** só a matriz 1024 × 32, single-port síncrona e sem reset. Na síntese ela vira caixa-preta; sintetizada como flip-flops, seriam 32 768 flip-flops dominando a área.
- **`minisoc_mem_mux`:** o Mem Mux da Figura 1 do Block Guide. Contém o mux de clock sem glitch e o mux do porto, que precisam ser sintetizados e analisados para CDC.

## 3. Verificação

### 3.1 Teste de ponta a ponta

`tb/minisoc_top_tb.sv` usa só as interfaces de topo: um mestre SPI Mode 0 a 25 MHz e a interface MEMORY DATA a 200 MHz. O `clk` é de 2 GHz. Cada operação segue os 14 passos do modelo de programação (Block Guide, seção 9):

1. MEM_SEL_AES = 0;
2. escrita das 1024 palavras pela MEMORY DATA;
3. a 7. KEY, IV, COUNTER, NUM_BLOCKS, MODE e DECRYPT via SPI;
8. PLL_DIV_SEL e PLL_ENABLE;
9. leitura de SYSTEM_STATUS até PLL_LOCKED = 1;
10. MEM_SEL_AES = 1;
11. START;
12. leitura de AES_STATUS até DONE = 1, conferindo ERROR = 0 e BLOCKS_DONE;
13. MEM_SEL_AES = 0;
14. leitura das 1024 palavras e comparação com o modelo de referência.

| Caso | Divisor do PLL |
|---|---|
| ECB cifra, 2 blocos | /1 (2 GHz) |
| ECB decifra, 2 blocos | /2 |
| CBC cifra, 2 blocos | /4 |
| CBC decifra, 256 blocos | /8 (250 MHz) |
| CTR cifra, 256 blocos (contador dá a volta) | /1 |
| CTR decifra, 1 bloco | /2 |

Os vetores são os mesmos da semana 6 (`tb/vectors`, gerados por `scripts/gen_aes_top_vectors.py`). Antes de cada caso o PLL é desabilitado, o que exercita a volta do domínio do sistema ao reset. Também são conferidos:

- após o reset, PLL_LOCKED = 0, AES_STATUS = 0 e o domínio do sistema em reset;
- um monitor em toda a simulação: o reset do domínio do sistema nunca é liberado sem lock nem antes de 16 ciclos de `sys_clk`;
- configurações inválidas programadas via SPI (NUM_BLOCKS = 0 e MODE = 111), com AES_STATUS = ERROR e DONE.

### 3.2 Como executar

No servidor `microeletronica3`:

```bash
source /Tools/synopsys-scripts/snps.sh
make run                          # teste de ponta a ponta (padrão)
make run TOP=minisoc_aes_top_tb   # semana 6
make run TOP=minisoc_spi_pll_tb   # semana 5
make lint
make cdc
```

### 3.3 Resultados

| Comando | Resultado |
|---|---|
| `make run` | **PASS: 6173 verificações, 0 erros** |
| `make run TOP=minisoc_aes_top_tb` | **PASS: 19669 verificações, 0 erros** |
| `make run TOP=minisoc_spi_pll_tb` | **PASS: 116 verificações, 0 erros** |
| `make run TOP=minisoc_aes_dp_tb` | **PASS: 150 verificações, 0 erros** |
| `make run TOP=minisoc_aes_round_tb` | **PASS: 592 verificações, 0 erros** |
| `make run TOP=minisoc_aes_sub_shift_tb` | **PASS: 276 verificações, 0 erros** |
| `make lint` | **0 erros e 0 avisos** ([log](lint/semana_07_lint.log)) |
| `make cdc` | **0 erros e 0 avisos não justificados** ([relatório](../../cdc/reports/cdc_violations.rpt), [com waivers](../../cdc/reports/cdc_violations_waived.rpt)) |

## 4. Análise de CDC

### 4.1 Configuração

`cdc/cdc.tcl` define os quatro clocks do Block Guide (`clk` e `sys_clk` a 2 GHz, `spi_sclk` a 25 MHz e `mem_clk` a 200 MHz) como assíncronos entre si. O `sys_clk` é declarado na saída do PLL mock. O script associa cada porta de topo ao clock da sua interface e declara o `rst_n` como reset. Os waivers ficam em `cdc/cdc_waivers.tcl`, cada um com o comentário que o justifica.

### 4.2 Evolução

| Rodada | Erros | Avisos | O que mudou |
|---|---|---|---|
| 1 | 61 | 4 | RTL da semana 6, sem restrições de porta |
| 2 | 33 | 4 | três correções no RTL (seção 4.3) e restrições das portas |
| 3 | 0 | 0 | 37 violações restantes justificadas por waivers (seção 4.4) |

Na rodada final, a ferramenta reconhece como sincronizados 10 cruzamentos de controle, 8 de dados e 2 de reset.

### 4.3 Correções no RTL

| Violação | Causa | Correção |
|---|---|---|
| `CDC_UNSYNC_DATA` (22), frame SPI | O banco de registradores decodificava o endereço e o dado direto do `frame_q` (domínio `spi_sclk`), combinados com o pulso sincronizado. Funcionava porque o frame está parado, mas a ferramenta não reconhece o esquema. | O pulso sincronizado copia o frame para `frame_clk_q`, no domínio `clk`, e a decodificação usa só a cópia, um ciclo depois. É o esquema clássico de dado qualificado por um controle sincronizado. |
| `CDC_UNSYNC_CTRL` e `CDC_GLITCH_CTRL` (6), mux de clock da memória | A seleção (`clk`) e o enable do outro lado (outro clock) passavam por um AND **antes** do sincronizador: dois sinais assíncronos combinados podem gerar glitch na entrada do flip-flop. | Cada lado sincroniza a seleção e o enable do outro lado em sincronizadores separados e só combina os sinais depois. |
| `CDC_UNSYNC_ASYNCRESET` (4), reset do `sys_clk` | O contador de 16 ciclos e o `sys_rst_n` eram liberados direto pelo reset assíncrono `rst_n & PLL_LOCKED`, sem sincronização. | O contador passa a ser zerado pela saída do sincronizador de 2 FF, então a liberação fica síncrona ao `sys_clk`. |

Todos os testbenches foram executados de novo depois das correções, com os mesmos resultados.

### 4.4 Waivers

| Waiver | Violações | Justificativa |
|---|---|---|
| W1: porto da memória | 16 `CDC_UNSYNC_NOSCHEME` | A matriz é acessada só pelo dono do porto, com o clock do dono vindo do mux sem glitch. A posse é exclusiva (REQ-MEM-03) e só troca com os dois lados ociosos (Block Guide, seção 7.2). A ferramenta vê flip-flops com dois clocks possíveis e trata como cruzamento. |
| W2: dado de leitura do SPI | 1 `CDC_UNSYNC_NOSCHEME` | `rdata_q` (domínio `clk`) só muda no fim do READ request e fica parado durante toda a transação de retorno, quando é lido no domínio `spi_sclk`. |
| W3: reset do `spi_sclk` | 3 `CDC_UNSYNC_ASYNCRESET` | O `spi_sclk` só existe durante uma transação (CPOL = 0, parado com CS alto), então não há como sincronizar a liberação. Um sincronizador nesse domínio atrasaria o primeiro frame. O contador e o MISO também são zerados pelo CS alto. |
| W4: reconvergência | 9 `CDC_COHERENCY_*` | O status é lido como uma amostra: BUSY, DONE e ERROR são independentes e BLOCKS_DONE está em Gray. Os toggles de frame e de START são eventos independentes. No mux de clock, a exclusão depende da ordem dos enables, e não de coerência no mesmo ciclo. |
| W5: estrutura de clock | 5 `SETUP_*` | O clock gating do PLL mock e o mux de clock da memória são sem glitch por construção (enables na borda de descida). O `rst_n` vai ao sincronizador de cada domínio e não tem clock associado. |
| W6: resets compostos | 2 `INTEGRITY_ASYNCRESET_COMBO_MUX` e 1 `SETUP_ASYNC_CLOCK_OVERWRITE` | `rst & PLL_LOCKED` e `rst & ~spi_cs_n` são intencionais, e as entradas de cada AND não mudam juntas em sentidos opostos. O `sys_clk`, declarado na saída do PLL, sobrescreve o `clk` propagado pelo /1. |

## 5. Problemas encontrados

- **Esquemas de CDC não reconhecidos pela ferramenta:** os três casos da seção 4.3. Eram funcionalmente corretos em simulação, mas frágeis (glitch no mux de clock, liberação de reset fora de sincronia) ou dependiam de uma suposição que a ferramenta não consegue provar (frame parado). Foram corrigidos no RTL em vez de justificados.
- **Memória como caixa-preta:** com o mux de clock dentro do `minisoc_memory`, ele sairia da síntese e da verificação formal junto com a matriz. Por isso a memória foi dividida em dois módulos.
- **Relatório de CDC sem arquivo de saída:** o `report_violations` não cria a pasta de destino. O alvo `make cdc` cria `cdc/reports` antes de rodar.

## 6. Decisões a revisar

- **Lock perdido:** o domínio do sistema volta ao reset e o AES perde o status. O Block Guide não diz o que acontece se o PLL for desabilitado no meio de uma operação.
- **Arquivo novo:** `rtl/minisoc_mem/minisoc_mem_mux.sv` não está na árvore da seção 10 do Block Guide. Ele corresponde ao Mem Mux da Figura 1.
- **Waivers:** as justificativas da seção 4.4 precisam da aprovação do instrutor (critério de aceite: nenhuma violação de CDC sem justificativa).

## 7. Próximos passos (semana 8, entrega 11/12)

- SDC: `clk` e `sys_clk` a 2 GHz (pior caso, divisor /1), `spi_sclk` a 25 MHz e `mem_clk` a 200 MHz, com grupos assíncronos e os caminhos de sincronização.
- `minisoc_pll_mock` e `minisoc_memory` como caixas-pretas.
- Síntese com a biblioteca SAED32 (`saed32rvt`), baseline de área, timing e potência.
- Expectativa: o caminho de uma rodada do AES (S-box, MixColumns e InvMixColumns) dificilmente fecha em 0,5 ns. O relatório de timing vai dar o tamanho da violação para decidir com o instrutor entre aceitar um divisor menor e dividir a rodada em mais ciclos.
