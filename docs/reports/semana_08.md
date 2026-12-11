# Relatório — Semana 08: Síntese inicial (baseline)

> Entrega: 11/12/2026.
> Referências: Block Guide do MiniSoC AES v1.0.0 (seção 4, clocks) e [relatório da semana 7](semana_07.md) (RTL v1.0).

## 1. O que foi feito

- SDC com os quatro clocks no pior caso, grupos assíncronos, atrasos de entrada e saída e reset assíncrono ([syn/constraints.sdc](../../syn/constraints.sdc)).
- `minisoc_pll_mock` e `minisoc_memory` tratados como caixas-pretas ([syn/blackbox/](../../syn/blackbox/)).
- Script de síntese do Design Compiler ([syn/synth.tcl](../../syn/synth.tcl)), executado com `make synth`, que gera os relatórios, a netlist e o SVF para o Formality (semana 9).
- Baseline de área, timing e potência com a biblioteca SAED32 RVT no corner típico (`saed32rvt_tt1p05v25c`).

**Resultado:** a síntese termina sem erros e sem latches. O timing não fecha em 2 GHz: `sys_clk` tem slack de -2,40 ns e `clk` tem -0,14 ns. O plano de correção está na seção 5, e a escolha entre as opções fica com o instrutor (seção 6).

## 2. Configuração

### 2.1 Clocks (pior caso)

| Clock | Origem | Período | Frequência | Incerteza |
|---|---|---|---|---|
| `clk` | porta `clk` | 0,5 ns | 2 GHz | 0,05 ns |
| `sys_clk` | pino `u_pll/o_sys_clk` (PLL /1) | 0,5 ns | 2 GHz | 0,05 ns |
| `spi_sclk` | porta `spi_sclk` | 40 ns | 25 MHz | 0,20 ns |
| `mem_clk` | porta `mem_clk` | 5 ns | 200 MHz | 0,20 ns |

- Os quatro clocks estão em grupos assíncronos (`set_clock_groups -asynchronous`). Os cruzamentos entre eles já foram verificados na análise de CDC da semana 7.
- O `sys_clk` usa o pior caso, o divisor /1. Se fechar nele, fecha também em /2, /4 e /8.
- Os atrasos de entrada e saída são 20% do período do clock da interface: 8 ns no SPI e 1 ns na memória.
- `rst_n` é falso caminho: a liberação do reset passa pelos sincronizadores de cada domínio.

### 2.2 Caixas-pretas

Cada caixa-preta é um módulo vazio, com o mesmo nome e as mesmas portas do original. O script lê esses módulos no lugar do RTL e aplica `set_dont_touch` em `u_mem` e `u_pll`. O `check_design` confirma as duas (`LINT-55`), e a área de caixa-preta é 0.

### 2.3 Fluxo

```
make synth   # setarch ... dc_shell -f syn/synth.tcl
```

1. `analyze` e `elaborate` do `minisoc_top`, com as caixas-pretas no lugar da memória e do PLL.
2. `link`, `check_design` (relatório antes da compilação) e leitura do SDC.
3. `compile_ultra -no_autoungroup`. O log confirma que foi o `compile_ultra` que rodou, e não o `compile` de reserva.
4. Relatórios (tabela abaixo), `change_names` e escrita da netlist e do SDC. O SVF fica em `syn/reports/default.svf`.

| Arquivo | Conteúdo |
|---|---|
| `syn/reports/qor.rpt` | Resumo de timing por clock, contagem de células e área |
| `syn/reports/timing_max.rpt` / `timing_min.rpt` | 10 piores caminhos de setup e de hold |
| `syn/reports/violators.rpt` | Todas as violações |
| `syn/reports/area.rpt` | Área por hierarquia |
| `syn/reports/power.rpt` | Potência por hierarquia |
| `syn/reports/latches.rpt` | Latches inferidos |
| `syn/reports/check_design*.rpt` | Checagens antes e depois da compilação |
| `syn/reports/synth_run.log` | Log completo |
| `syn/netlist/minisoc_top_syn.v` / `.sdc` | Netlist e restrições para o Formality e o P&R |

## 3. Baseline

### 3.1 Checagens

- **Erros:** nenhum.
- **Latches:** nenhum (`latches.rpt`: "Latches inferidos: 0").
- **Avisos**, todos esperados:
  - `UCN-1` e `LINT-29` (256): fios ligando entrada e saída direto no `shift_rows` e no `inv_shift_rows`, que são só permutação de bits.
  - `UID-401`: atributos da célula de drive aplicados às portas de entrada.
  - `TIM-134`: rede `sys_clk` com fanout acima de 1000, porque ainda não existe árvore de clock.
  - `VO-4` / `UCN-4`: `assign` na netlist e caractere de substituição do `change_names`.

### 3.2 Área

Área de células: **106.269 µm²** (36.733 células, sendo 3.026 sequenciais). A área de fios estimada pelo wire-load model é de 27.701 µm². A memória e o PLL estão fora desse total, porque são caixas-pretas.

| Bloco | Área (µm²) | % |
|---|---|---|
| `u_aes` (total) | 97.626 | 91,9 |
| ├ `u_dp` (datapath) | 55.424 | 52,2 |
| │ ├ `u_sub_bytes` (16 S-boxes) | 22.228 | 20,9 |
| │ ├ `u_inv_sub_bytes` (16 S-boxes inversas) | 22.518 | 21,2 |
| │ ├ `u_inv_mix_columns` | 3.376 | 3,2 |
| │ └ `u_mix_columns` | 1.769 | 1,7 |
| ├ `u_key_exp` (11 round keys + 4 S-boxes) | 27.867 | 26,2 |
| └ controle, configuração e status | 14.335 | 13,5 |
| `u_spi` | 8.335 | 7,8 |
| `u_mem_mux` | 203 | 0,2 |

As 36 S-boxes (16 diretas, 16 inversas e 4 da expansão de chave) ocupam cerca de 50 mil µm², quase metade do total. As 11 round keys pré-calculadas (1.408 flip-flops) são a maior parte da área sequencial.

### 3.3 Timing (setup)

| Clock | Período | Caminho crítico | Slack | TNS | Caminhos violados |
|---|---|---|---|---|---|
| `sys_clk` | 0,50 ns | 2,82 ns (19 níveis) | **-2,40 ns** | -4.210,7 ns | 2.457 |
| `clk` | 0,50 ns | 0,57 ns (8 níveis) | **-0,14 ns** | -42,5 ns | 392 |
| `mem_clk` | 5,00 ns | 0,14 ns | +2,12 ns | 0 | 0 |
| `spi_sclk` | 40,00 ns | 0,13 ns | +11,67 ns | 0 | 0 |

**`sys_clk`: pior caminho** (`u_aes/mode_q_reg[2]` → `u_aes/u_dp/state_q_reg[52]`):

| Trecho | Chegada (ns) |
|---|---|
| `mode_q` → `decrypt` efetivo (`decrypt && mode != CTR`) | 0,46 |
| → índice da rodada no datapath (`o_round`) | 0,81 |
| → seleção da round key no `key_exp` (mux de 11 entradas) | 1,41 |
| → AddRoundKey de decifração | 1,73 |
| → InvMixColumns | 2,46 |
| → mux de entrada do registrador de estado | 2,82 |

Medições por trecho na netlist, todas terminando no registrador de estado:

| Origem | Chegada | Slack |
|---|---|---|
| Configuração e contador de rodada (`mode_q`, `round_q`) | 2,82 ns | -2,40 ns |
| Registrador de estado (rodada pura) | 2,82 ns | -2,40 ns |
| Registrador de round key | 1,73 ns | -1,31 ns |
| Expansão de chave (registrador → registrador) | 1,66 ns | -1,24 ns |

Mesmo sem o controle no caminho, o trecho mais curto (round key → AddRoundKey → InvMixColumns → estado) leva 1,73 ns, mais de três vezes o período. **Com uma rodada por ciclo, o AES não fecha a 2 GHz nesta biblioteca.** A frequência máxima estimada para o `sys_clk` é de cerca de 345 MHz (2,82 ns + setup + incerteza ≈ 2,9 ns). Pelos divisores do PLL:

| Divisor | `sys_clk` | Período | Fecha? |
|---|---|---|---|
| /1 | 2 GHz | 0,5 ns | Não (-2,4 ns) |
| /2 | 1 GHz | 1,0 ns | Não (~-1,9 ns) |
| /4 | 500 MHz | 2,0 ns | Não (~-0,9 ns) |
| /8 | 250 MHz | 4,0 ns | Sim (~+1,1 ns) |

Os números de /2 a /8 são estimativas, feitas a partir do caminho de 2,82 ns. A síntese foi feita só com o pior caso.

**`clk`: pior caminho** (`u_spi/frame_rdy_q_reg` → `u_spi/rdata_q_reg[29]`): é o mux de leitura do banco de registradores. Seis níveis de OR decodificam o endereço e depois o dado de leitura é escolhido, somando 0,57 ns. A violação é pequena (0,14 ns) e local ao SPI.

**Pessimismo do wire-load model:** o modo `enclosed` aplica o modelo de 140.000 µm² às redes que cruzam hierarquias no topo e no `u_aes`. Com isso, cada salto entre módulos ganha de 0,1 a 0,3 ns de fio (por exemplo, 0,24 ns na entrada do AddRoundKey). Depois do P&R os números tendem a melhorar, mas não o suficiente para o `sys_clk` fechar a 2 GHz.

### 3.4 Timing (hold)

Há violações de hold de até 0,10 ns em `spi_sclk` (84) e `mem_clk` (3). Elas vêm dos clocks ideais com incerteza de 0,20 ns, que também é aplicada ao hold. O DC não corrige hold por padrão, e essa correção é feita depois da árvore de clock (CTS), no P&R. `clk` e `sys_clk` não têm violações de hold.

### 3.5 Potência (estimada)

| Componente | Valor |
|---|---|
| Fuga | 10,1 mW |
| Interna | 38,7 mW |
| Chaveamento (sem a rede `sys_clk`) | ~5 mW |
| **Total realista** | **~50 mW** |

O relatório bruto mostra 2,25 W, mas 2,2 W disso vem da rede `sys_clk` no topo. Ela ainda não tem árvore de clock, e o wire-load model extrapola a carga dela para cerca de 1 µF (fanout de 3.000 flip-flops). Esse valor é um artefato e some quando o clock é bufferizado no P&R.

Os demais números usam a atividade padrão do DC, sem arquivo SAIF da simulação, e servem só como ordem de grandeza. A fuga, que não depende de atividade, é o número mais confiável: 91% dela fica no `u_aes`. Não há clock gating (0 de 3.026 registradores).

## 4. Construções ineficientes identificadas

- **Controle no caminho de dados:** o índice da rodada (`o_round`) e o `decrypt` efetivo são combinacionais a partir da configuração e do contador. Eles selecionam a round key no mesmo ciclo em que ela é usada, o que soma cerca de 1,1 ns ao caminho crítico.
- **Datapath duplo:** as S-boxes diretas e inversas existem em paralelo (44,7 mil µm²), mas só um sentido é usado por operação.
- **Mux de leitura do SPI:** a decodificação do endereço e a seleção do dado são feitas no mesmo ciclo do `frame_rdy_q`.

## 5. Plano de correção

### 5.1 `clk` (violação de -0,14 ns)

Registrar a decodificação de leitura em dois estágios: no ciclo do `frame_rdy_q`, um registrador guarda o endereço já decodificado (one-hot); no ciclo seguinte, o mux escolhe o dado. A resposta só é lida pelo mestre na transação SPI seguinte, centenas de ciclos de `clk` depois, então o ciclo extra não muda o comportamento visível. O ganho esperado é suficiente para fechar com folga.

### 5.2 `sys_clk` (violação de -2,40 ns)

| Opção | O que muda | Efeito esperado | Custo |
|---|---|---|---|
| A. Tirar o controle do caminho | Registrar o `decrypt` efetivo e a seleção da próxima round key um ciclo antes | ~2,8 → ~1,7 ns | Pequeno, sem mudar a latência |
| B. Dividir a rodada em estágios | Rodada em 3 ou 4 ciclos (SubBytes \| ShiftRows+MixColumns \| AddRoundKey), mais a expansão de chave em multiciclo | Necessário para chegar perto de 0,5 ns | Latência de ~33 a 44 ciclos por bloco em vez de 11; FSM e testes mudam |
| C. Células mais rápidas | Síntese com LVT ou multi-Vt | ~20 a 30% mais rápido | Mais fuga; não fecha a 2 GHz sozinho |
| D. Frequência-alvo menor | Definir como alvo do `sys_clk` o divisor que fecha | Com A, deve fechar em /4 (500 MHz); hoje só /8 (250 MHz) | Nenhum no RTL; depende do instrutor |

**Recomendação:** aplicar A em qualquer caso, porque é barata e remove o controle do caminho crítico. Depois disso, escolher entre B (manter 2 GHz, com mais latência e mais trabalho) e D (manter uma rodada por ciclo e aceitar 500 MHz no `sys_clk`). Contando só a cifra, sem os ciclos de leitura e escrita na memória: uma rodada por ciclo a 500 MHz dá 128 bits a cada 22 ns, cerca de 5,8 Gbit/s. B a 2 GHz com 4 ciclos por rodada dá a mesma vazão (44 ciclos de 0,5 ns), e com 3 ciclos por rodada chega a cerca de 7,8 Gbit/s. Ou seja, B traz pouco ou nenhum ganho em troca de mais área e complexidade.

## 6. Decisões a revisar

- **Frequência-alvo do `sys_clk`:** opção B ou D da seção 5.2. A atividade da semana diz que as frequências-alvo são definidas pelo instrutor.
- **Biblioteca e corner:** o baseline usa RVT no corner típico. O critério de aceite não define corner; um corner lento (ss) piora os números.
- **Atrasos de entrada e saída:** os 20% do período são suposição. O Block Guide não especifica o ambiente externo.

## 7. Próximos passos (semana 9, entrega 18/12)

- Formality: RTL como referência, `syn/netlist/minisoc_top_syn.v` como implementação e `syn/reports/default.svf` como guidance.
- Mesmas caixas-pretas da síntese para a memória e o PLL.
- Se a correção da seção 5 for aplicada antes, refazer a síntese e o baseline e só então rodar a equivalência.
