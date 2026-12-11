# Microarquitetura do MiniSoC AES — v1.0

> Referências: Block Guide do MiniSoC AES v1.0.0 (interfaces, registradores e protocolo) e [FIPS PUB 197](<../spec/FIPS 197, Advanced Encryption Standard (AES) - nist.fips.197.pdf>).

O Block Guide fixa as interfaces de topo, os módulos, o mapa de registradores e o protocolo SPI. Este documento define **como** esses blocos são implementados: a organização interna, a microarquitetura do AES, a FSM do `minisoc_aes_top`, a estratégia de CDC e a sequência de reset.

## 1. Resumo das decisões

| # | Tema | Decisão |
|---|---|---|
| D1 | Arquitetura do AES | Iterativa: uma rodada por ciclo, com o estado num registrador interno de 128 bits. A memória só é acessada no início (leitura) e no fim (escrita) de cada bloco. |
| D2 | Expansão de chave | As 11 round keys são calculadas uma vez por operação, logo após o START, e guardadas em 11 registradores de 128 bits. |
| D3 | Modos de operação | O `minisoc_aes_dp` processa um único bloco. O encadeamento dos modos (XOR com IV, realimentação, contador do CTR) fica no `minisoc_aes_top`. |
| D4 | Cifra e decifra | Dois caminhos de rodada no `dp`, um direto e um inverso, selecionados por um mux controlado por `decrypt`. |
| D5 | CDC | Toggle para pulsos, configuração capturada no START, BLOCKS_DONE em código Gray, mux de clock sem glitch na memória e sincronizadores de 2 flip-flops para bits de status. |

## 2. Diagrama de blocos interno

```mermaid
flowchart LR
    subgraph SCLK["domínio spi_sclk"]
        RX["shift reg RX<br/>40 bits"]
        TX["seleção do bit MISO<br/>(contador de bits)"]
    end

    subgraph CLK["domínio clk (2 GHz, always-on)"]
        DEC["decodificador de frame"]
        REGS["banco de registradores<br/>KEY, IV, COUNTER, NUM_BLOCKS,<br/>AES_CONTROL, AES_STATUS,<br/>SYSTEM_CONTROL, SYSTEM_STATUS"]
        PLL["minisoc_pll_mock"]
    end

    subgraph SYS["domínio sys_clk"]
        TOP["minisoc_aes_top<br/>FSM + lógica dos modos"]
        KEXP["minisoc_aes_key_exp<br/>11 round keys"]
        DP["minisoc_aes_dp<br/>1 bloco, 1 rodada/ciclo"]
    end

    subgraph MEMD["domínio mem_clk / sys_clk"]
        MUX["Mem Mux<br/>+ clock mux sem glitch"]
        MEM[("minisoc_memory<br/>1024 x 32")]
    end

    MOSI(["spi_mosi / spi_cs_n"]) --> RX
    TX --> MISO(["spi_miso"])
    RX -- "frame (toggle)" --> DEC
    DEC --> REGS
    REGS -- "dado de leitura" --> TX
    REGS -- "PLL_ENABLE, PLL_DIV_SEL" --> PLL
    PLL -- "locked (2FF)" --> REGS
    PLL -- "sys_clk" --> SYS
    REGS -- "START (toggle)<br/>config (capturada no START)" --> TOP
    TOP -- "BUSY, DONE, ERROR (2FF)<br/>BLOCKS_DONE (Gray)" --> REGS
    TOP <--> KEXP
    TOP <--> DP
    KEXP -- "round key" --> DP
    TOP -- "addr, wdata, we" --> MUX
    EXT(["mem_clk, mem_i_addr,<br/>mem_i_data, mem_i_wr_en"]) --> MUX
    REGS -- "MEM_SEL_AES" --> MUX
    MUX --> MEM
    MEM -- "rdata" --> TOP
    MEM -- "rdata" --> MEMO(["mem_o_data"])
```

O dado lido da memória (`rdata`) vai ao mesmo tempo para a interface externa e para o AES. Só as entradas da memória (endereço, dado de escrita, write-enable e clock) passam pelo Mem Mux.

## 3. Domínios de clock

| Domínio | Clock | Blocos |
|---|---|---|
| SPI | `spi_sclk` (até 25 MHz) | registradores de deslocamento RX e TX |
| Controle | `clk` (2 GHz, always-on) | decodificador de frame, banco de registradores, PLL mock |
| Sistema | `sys_clk` (PLL, 250 MHz a 2 GHz) | `minisoc_aes_top`, `minisoc_aes_key_exp`, `minisoc_aes_dp` |
| Memória | `mem_clk` ou `sys_clk`, conforme `MEM_SEL_AES` | `minisoc_memory` |

## 4. SPI front-end (`minisoc_spi`)

- **Recepção (domínio `spi_sclk`):** um registrador de deslocamento de 40 bits amostra `spi_mosi` na borda de subida (Mode 0, MSB-first). Um contador de bits é zerado com `spi_cs_n = 1`. Ao 40º bit, o frame é copiado para um registrador de retenção e um bit de toggle é invertido.
- **Decodificação (domínio `clk`):** o toggle passa por um sincronizador de 2 flip-flops. Uma mudança no bit sincronizado gera um pulso de 1 ciclo, que copia o registrador de retenção para um registrador do domínio `clk`. O registrador de retenção está estável, porque só muda depois de mais 40 bordas de `spi_sclk`. A decodificação usa só a cópia, um ciclo depois: o campo `RWb` decide entre escrita no registrador `ADDR` e pedido de leitura.
- **Leitura:** o pedido de leitura (1ª transação) guarda o dado do registrador `ADDR` num registrador de saída (`rdata_q`, domínio `clk`). Na 2ª transação, endereçada ao NOP, a resposta ocupa a posição do campo DATA: os bits 39 a 32 saem em 0 e os bits 31 a 0 trazem `rdata_q`. Cada bit é escolhido pelo contador de bits e atualizado em `spi_miso` na borda de descida de `spi_sclk`. Como o primeiro bit é 0, ele já é válido na descida de `spi_cs_n`, sem precisar de uma borda de clock. `rdata_q` só muda ao fim de um pedido de leitura, então fica estável durante a 2ª transação.
- **START:** a escrita de `START = 1` em AES_CONTROL inverte um bit de toggle, que cruza para o `sys_clk` (seção 7).

## 5. Engine AES

### 5.1 `minisoc_aes_dp`: datapath de um bloco

```mermaid
flowchart LR
    IN(["i_block"]) --> ARK0["AddRoundKey<br/>(rodada 0)"]
    ARK0 -- "load" --> STATE[["state_q<br/>128 bits"]]

    STATE --> SB["SubBytes"] --> SR["ShiftRows"] --> MC["MixColumns*"] --> ARK1["AddRoundKey"]
    STATE --> ISR["InvShiftRows"] --> ISB["InvSubBytes"] --> ARK2["AddRoundKey"] --> IMC["InvMixColumns*"]

    ARK1 -- "cifra" --> MUX{"MUX<br/>decrypt"}
    IMC -- "decifra" --> MUX
    MUX -- "rodadas 1 a 10" --> STATE
    STATE --> OUT(["o_block"])

    RK(["i_round_key"]) -.-> ARK0
    RK -.-> ARK1
    RK -.-> ARK2
```

\* MixColumns e InvMixColumns são pulados na última rodada (rodada 10).

| Sinal | Dir. | Largura | Descrição |
|---|---|---|---|
| `i_clk`, `i_rst_n` | I | 1 | clock e reset do domínio do sistema |
| `i_start` | I | 1 | inicia o processamento de `i_block` |
| `i_decrypt` | I | 1 | 0 = cifra, 1 = cifra inversa |
| `i_block` | I | 128 | bloco de entrada |
| `o_round` | O | 4 | rodada atual, usada para selecionar a round key |
| `i_round_key` | I | 128 | round key da rodada atual, vinda do `key_exp` |
| `o_block` | O | 128 | bloco de saída |
| `o_done` | O | 1 | pulso: `o_block` válido |

- No `i_start`, `state_q <= i_block ^ rk` (rodada 0), com `rk = rk[0]` na cifra ou `rk[10]` na decifra.
- Nas rodadas 1 a 10, `state_q` recebe a saída do mux, uma rodada por ciclo.
- A round key usada na rodada `r` é `rk[r]` na cifra e `rk[10 - r]` na decifra.
- **Latência:** 11 ciclos por bloco (rodada 0 mais 10 rodadas).
- Os blocos combinacionais são os módulos já implementados e verificados (semana 3): `minisoc_aes_sub_bytes`, `shift_rows`, `mix_columns`, `add_round_key` e as inversas.

### 5.2 `minisoc_aes_key_exp`: expansão de chave

- Logo após o START, a chave capturada é copiada para `rk[0]`. A cada ciclo, `rk[i]` é calculada a partir de `rk[i-1]` (RotWord, SubWord com 4 S-boxes, XOR com `Rcon[i]`), até `rk[10]`.
- **Latência:** 10 ciclos, uma vez por operação, e não por bloco.
- As 11 chaves ficam em 11 registradores de 128 bits (1408 flip-flops), selecionados por `o_round` do `dp`. A decifra lê as chaves de 10 para 0 sem custo extra.
- Alternativa avaliada para a síntese (semana 8): expansão on-the-fly, com só 128 bits de registro. Ela economiza área, mas exige derivar as chaves em ordem inversa na decifra.

### 5.3 `minisoc_aes_top`: modos de operação

O `top` mantém um registrador de encadeamento de 128 bits, `chain_q`, iniciado com o IV no START, e o contador de blocos de 64 bits, iniciado com COUNTER no START. Para cada bloco lido da memória (`in`), ele calcula a entrada do `dp` e o resultado gravado (`out`):

| Modo | Primitivo | Entrada do `dp` | `out` | Próximo `chain_q` |
|---|---|---|---|---|
| ECB | cifra/decifra | `in` | `dp` | — |
| CBC (cifra) | cifra | `in ^ chain` | `dp` | `out` |
| CBC (decifra) | decifra | `in` | `dp ^ chain` | `in` |
| PCBC (cifra) | cifra | `in ^ chain` | `dp` | `in ^ out` |
| PCBC (decifra) | decifra | `in` | `dp ^ chain` | `in ^ out` |
| CFB-128 (cifra) | **cifra** | `chain` | `in ^ dp` | `out` |
| CFB-128 (decifra) | **cifra** | `chain` | `in ^ dp` | `in` |
| OFB | **cifra** | `chain` | `in ^ dp` | `dp` |
| CTR | **cifra** | `IV ^ {64'b0, ctr}` | `in ^ dp` | — (`ctr <= ctr + 1`) |

O sentido do primitivo (`i_decrypt` do `dp`) vale `DECRYPT && (MODE ∈ {ECB, CBC, PCBC})`. Em CFB, OFB e CTR o `dp` sempre cifra.

### 5.4 FSM do `minisoc_aes_top`

```mermaid
stateDiagram-v2
    [*] --> IDLE
    IDLE --> CHECK: START sincronizado
    CHECK --> IDLE: config inválida (ERROR, DONE)
    CHECK --> KEY: ok
    KEY --> READ: chave pronta
    READ --> CIPHER: 4 palavras lidas
    CIPHER --> WAIT: dp iniciado
    WAIT --> WRITE: dp done
    WRITE --> READ: há mais blocos
    WRITE --> IDLE: último bloco (DONE)
```

| Estado | Ação | Saída |
|---|---|---|
| IDLE | espera o START sincronizado; ao aceitar, captura KEY, IV, COUNTER, MODE, DECRYPT e NUM_BLOCKS e limpa DONE, ERROR e BLOCKS_DONE | → CHECK |
| CHECK | valida `1 ≤ NUM_BLOCKS ≤ 256` e MODE; dispara o `key_exp` e carrega `chain_q` com o IV | inválido → IDLE com ERROR e DONE |
| KEY | espera os 10 ciclos da expansão de chave | → READ |
| READ | lê as 4 palavras do bloco `i` (endereços `4i` a `4i+3`) e monta `in` (5 ciclos: o dado sai 1 ciclo depois do endereço) | → CIPHER |
| CIPHER | aplica a entrada do modo e dá `start` no `dp` (1 ciclo) | → WAIT |
| WAIT | espera `o_done` do `dp`; calcula `out`, atualiza `chain_q` e o contador | → WRITE |
| WRITE | escreve as 4 palavras no mesmo endereço e incrementa BLOCKS_DONE | mais blocos → READ; senão → IDLE com DONE |

- DONE e ERROR são registradores próprios, e não estados: ficam em 1 em IDLE até um novo START aceito. Um START durante uma operação é ignorado.
- **BUSY** fica em 1 de CHECK até o fim do último WRITE.
- **BLOCKS_DONE** é mantido também num registrador em Gray, atualizado na mesma borda que o contador binário e que o DONE.
- **Latência por bloco:** 21 ciclos de `sys_clk` (5 de leitura, 1 de início, 11 do `dp` e 4 de escrita), mais 10 ciclos de expansão de chave e 2 de CHECK por operação.
- **v1.0:** PCBC, CFB e OFB ainda não estão implementados e são rejeitados com ERROR (semana 10).

## 6. Memória e arbitragem

A memória é dividida em dois módulos:

- `minisoc_memory`: só a matriz 1024 × 32, single-port síncrona e sem reset. Na síntese e na verificação formal, é tratada como caixa-preta.
- `minisoc_mem_mux`: o Mem Mux da Figura 1 do Block Guide, sintetizado. Seleciona por `MEM_SEL_AES` o endereço, o dado de escrita, o write-enable e o clock: da interface externa (`0`) ou do AES (`1`).

**Mux de clock sem glitch:**

- Cada lado sincroniza, em 2 flip-flops no próprio clock, a seleção e o enable do outro lado. Cada sinal tem o seu sincronizador, e eles só são combinados depois de sincronizados.
- O enable de cada lado só é liberado na borda de descida, com o clock em 0, e só depois de o outro lado ter desligado o dele.
- O clock da memória é `(sys_clk & aes_en) | (mem_clk & ext_en)`. Os dois enables nunca ficam em 1 juntos.
- Endereço, dado e write-enable seguem `aes_en`, e não o `MEM_SEL_AES` diretamente, para trocarem junto com o clock.
- `MEM_SEL_AES` só deve mudar com o AES ocioso e sem acesso externo em andamento, como manda o Block Guide.

## 7. Estratégia de CDC

| Cruzamento | Sinal | Técnica |
|---|---|---|
| `spi_sclk` → `clk` | frame completo (pulso) | toggle e sincronizador de 2 FF |
| `spi_sclk` → `clk` | conteúdo do frame (40 bits) | registrador de retenção estável, capturado pelo pulso sincronizado |
| `clk` → `spi_sclk` | dado de leitura (32 bits) | estável entre as duas transações de leitura; carregado na descida de `spi_cs_n` |
| `clk` → `sys_clk` | START (pulso) | toggle e sincronizador de 2 FF |
| `clk` → `sys_clk` | KEY, IV, COUNTER, MODE, DECRYPT, NUM_BLOCKS | estáveis por regra de programação (escritos antes do START); capturados na saída de IDLE |
| `sys_clk` → `clk` | BUSY, DONE, ERROR (níveis) | sincronizador de 2 FF |
| `sys_clk` → `clk` | BLOCKS_DONE (9 bits) | contador em código Gray, 2 FF por bit e conversão para binário |
| PLL → `clk` | `locked` | sincronizador de 2 FF |
| `mem_clk` ↔ `sys_clk` | clock da memória | mux de clock sem glitch |

## 8. Sequência de reset

| Domínio | Reset | Liberação |
|---|---|---|
| `clk` | `rst_n` | síncrona ao `clk`, por um sincronizador de 2 FF |
| `mem_clk` (lado externo do Mem Mux) | `rst_n` | síncrona ao `mem_clk`, por um sincronizador de 2 FF |
| `sys_clk` | `rst_n` **ou** PLL sem lock | sincronizador de 2 FF no `sys_clk` e mais 16 ciclos de `sys_clk` contados no próprio domínio |
| `spi_sclk` | reset do `clk` e `spi_cs_n` alto | sem sincronizador: o `spi_sclk` só existe durante uma transação |

- **Ativação assíncrona, liberação síncrona:** todos os resets entram em vigor imediatamente, mesmo sem clock, e só são liberados em sincronia com o clock do domínio.
- **Domínio `sys_clk`:** o reset de entrada é `rst_n & PLL_LOCKED`. Enquanto o PLL não trava, o `sys_clk` está parado e o domínio fica em reset. Depois do lock, a liberação passa por 2 FF e por um contador de 16 ciclos (parâmetro `SYS_RST_CYCLES`), que também é zerado pela saída sincronizada. Se o lock cair, por exemplo ao desabilitar o PLL, o domínio volta ao reset na hora.
- **Domínio `clk`:** sai do reset logo após `rst_n` subir. O SPI e o PLL ficam disponíveis mesmo sem `sys_clk` (regra de bootstrap).
- **Domínio `spi_sclk`:** o contador de bits e o MISO também são zerados por `spi_cs_n = 1`. Como o `spi_sclk` fica parado com o barramento ocioso, a liberação do reset não precisa de sincronizador.
- A memória não tem reset (seção 3 do Block Guide).
