# Relatório — Semana 08: Síntese inicial (baseline)

> Entrega: 11/12/2026.
> Referências: Block Guide do MiniSoC AES v1.0.0 (seção 4, clocks) e [relatório da semana 7](semana_07.md) (RTL v1.0).

## 1. O que foi feito

- SDC com os quatro clocks no pior caso, grupos assíncronos, atrasos de entrada e saída e reset assíncrono ([syn/constraints.sdc](../../syn/constraints.sdc)).
- `minisoc_pll_mock` e `minisoc_memory` tratados como caixas-pretas ([syn/blackbox/](../../syn/blackbox/)).
- Script de síntese no Design Compiler ([syn/synth.tcl](../../syn/synth.tcl)) para dois corners da SAED32 RVT:
  - **típico** (`saed32rvt_tt1p05v25c`, 1,05 V, 25 °C): é o baseline, com `make synth`;
  - **rápido** (`saed32rvt_ff1p16vn40c`, 1,16 V, -40 °C): comparação, com `make synth_ff`.
- Baseline de área, timing e potência nos dois corners, com a netlist e o SVF de cada um.

**Resultado:** a síntese termina sem erros e sem latches nos dois corners. O `clk` fecha a 2 GHz nos dois. O `sys_clk` não fecha a 2 GHz: o slack é de -0,70 ns no típico e de -0,23 ns no rápido. O caminho crítico é a rodada de decifra, e o plano de correção está na seção 5.

## 2. Configuração

### 2.1 Clocks (pior caso)

| Clock | Origem | Período | Frequência | Incerteza |
|---|---|---|---|---|
| `clk` | porta `clk` | 0,5 ns | 2 GHz | 0,05 ns |
| `sys_clk` | pino `u_pll/o_sys_clk` (PLL /1) | 0,5 ns | 2 GHz | 0,05 ns |
| `spi_sclk` | porta `spi_sclk` | 40 ns | 25 MHz | 0,20 ns |
| `mem_clk` | porta `mem_clk` | 5 ns | 200 MHz | 0,20 ns |

- Os quatro clocks estão em grupos assíncronos. Os cruzamentos entre eles foram verificados na análise de CDC da semana 7.
- O `sys_clk` usa o pior caso, o divisor /1. Se fechar nele, fecha também em /2, /4 e /8.
- Os atrasos de entrada e saída são 20% do período do clock da interface: 8 ns no SPI e 1 ns na memória.
- `rst_n` é falso caminho: a liberação do reset passa pelos sincronizadores de cada domínio.
- O clock da memória (saída do mux) não precisa de clocks gerados: a matriz é caixa-preta, então nenhum flip-flop sintetizado é clocado por ele.

### 2.2 Caixas-pretas

Cada caixa-preta é um módulo vazio, com o mesmo nome e as mesmas portas do original. O script lê esses módulos no lugar do RTL e aplica `set_dont_touch` em `u_mem` e `u_pll`. O `check_design` confirma as duas (`LINT-55`), e a área de caixa-preta é 0.

### 2.3 Fluxo

```
make synth      # corner típico (baseline): syn/reports, syn/netlist
make synth_ff   # corner rápido: syn/reports/ff, syn/netlist/ff
```

1. `analyze` e `elaborate` do `minisoc_top`, com as caixas-pretas no lugar da memória e do PLL.
2. `link`, `check_design` antes da compilação, leitura do SDC e `set_zero_interconnect_delay_mode true` (seção 2.4).
3. `compile_ultra -no_autoungroup`. O log confirma que foi ele que rodou, e não o `compile` de reserva.
4. Relatórios (tabela abaixo), `change_names` e escrita da netlist, do SDC e do SVF.

| Arquivo (`syn/reports/` e `syn/reports/ff/`) | Conteúdo |
|---|---|
| `qor.rpt` | Resumo de timing por clock, contagem de células e área |
| `timing_max.rpt` / `timing_min.rpt` | Piores caminhos de setup e de hold |
| `violators.rpt` | Todas as violações |
| `area.rpt` | Área por hierarquia |
| `power.rpt` | Potência por hierarquia |
| `latches.rpt` | Latches inferidos |
| `check_design*.rpt` | Checagens antes e depois da compilação |
| `synth_run.log` | Log completo |
| `default.svf` | Guidance para o Formality |

### 2.4 Atraso de fio (wire-load model)

A primeira rodada no corner rápido deu um caminho de **60 ns** no `sys_clk`, pior que no típico. O `report_delay_calculation` mostrou a causa: o atraso de fio é calculado como `r_wire × C`, com `r_wire` em kΩ (unidade da biblioteca) e `C` em fF. O resultado sai em ps, mas o DC o trata como ns (a unidade interna dele é ns/fF = MΩ). Assim, todo atraso de fio fica 1000 vezes maior. Exemplo: uma rede de fanout 12 com 6,0 kΩ e 6,46 fF deveria levar 39 ps e saiu com 38,9 ns.

No corner típico o erro é menor, mas também existe: a biblioteca usa `balanced_tree`, que divide o atraso pelo número de cargas, enquanto o rápido usa `worst_case_tree`. Nessa primeira rodada, cerca de 1,8 ns dos 2,82 ns do pior caminho do típico eram desse atraso fictício.

**Correção:** `set_zero_interconnect_delay_mode true` no script. O atraso RC do fio vai a zero, mas a capacitância dos pinos continua no cálculo do atraso das células. Antes do layout, essa é uma aproximação mais fiel do que um atraso de fio 1000 vezes maior. Os números deste relatório são todos dessa rodada corrigida. A estimativa real de fio fica para o P&R, com parasitas extraídos.

## 3. Baseline

### 3.1 Checagens

- **Erros:** nenhum, nos dois corners.
- **Latches:** nenhum (`latches.rpt`: "Latches inferidos: 0"), nos dois corners.
- **Avisos**, todos esperados:
  - 256 `UCN-1` e `LINT-29`: fios diretos do ShiftRows e do InvShiftRows, que são só permutação de bits.
  - `UID-401`: atributos da célula de drive nas portas.
  - `TIM-134`: rede `sys_clk` com fanout acima de 1000, porque ainda não há árvore de clock.
  - `VO-4` / `UCN-4`: `assign` na netlist e caractere de substituição do `change_names`.

### 3.2 Área

| Bloco | Típico (µm²) | % | Rápido (µm²) |
|---|---|---|---|
| **Total** | **106.968** | 100 | **108.914** |
| `u_aes` | 98.403 | 92,0 | 102.423 |
| ├ `u_dp` | 55.367 | 51,8 | 59.078 |
| │ ├ `u_sub_bytes` (16 S-boxes) | 22.127 | 20,7 | 23.203 |
| │ ├ `u_inv_sub_bytes` (16 S-boxes inversas) | 22.436 | 21,0 | 23.586 |
| │ ├ `u_inv_mix_columns` | 3.228 | 3,0 | 3.477 |
| │ └ `u_mix_columns` | 1.765 | 1,7 | 1.880 |
| ├ `u_key_exp` (11 round keys + 4 S-boxes) | 27.607 | 25,8 | 29.764 |
| └ controle, configuração e status | 15.429 | 14,4 | 13.581 |
| `u_spi` | 8.261 | 7,7 | 6.188 |
| `u_mem_mux` | 198 | 0,2 | 198 |

- No típico são 36.888 células, sendo 3.026 flip-flops. A memória e o PLL ficam fora da área, porque são caixas-pretas.
- As 36 S-boxes ocupam cerca de 50 mil µm², quase metade do total. As 11 round keys pré-calculadas (1.408 flip-flops) são a maior parte da área sequencial.
- No rápido a área sobe 1,8%: o `sys_clk` continua violando, e a ferramenta gasta área tentando fechar.

### 3.3 Timing (setup)

| Clock | Período | Típico: caminho / slack | Rápido: caminho / slack |
|---|---|---|---|
| `sys_clk` | 0,5 ns | 1,13 ns / **-0,70 ns** (2.019 caminhos violados) | 0,63 ns / **-0,23 ns** (1.537) |
| `clk` | 0,5 ns | 0,42 ns / **0,00 ns** (fecha) | 0,33 ns / **+0,11 ns** (fecha) |
| `mem_clk` | 5 ns | 0,12 ns / +2,14 ns | 0,07 ns / +2,22 ns |
| `spi_sclk` | 40 ns | 0,11 ns / +11,69 ns | 0,06 ns / +11,74 ns |

**Pior caminho do `sys_clk` (típico).** Há dois caminhos empatados:

| Origem → `state_q` | Típico | Rápido |
|---|---|---|
| Configuração (`mode_q`) | 1,13 ns | 0,65 ns |
| Contador de rodada (`round_q`) | 1,12 ns | 0,64 ns |
| Estado (`state_q`, rodada pura) | 1,12 ns | 0,66 ns |
| Round key (`rk_q`) | 0,77 ns | 0,43 ns |
| Expansão de chave (registrador → registrador) | 0,99 ns | 0,55 ns |

Caminho de estado a estado, no típico (`state_q[24]` → `state_q[4]`):

| Trecho | Chegada |
|---|---|
| `state_q` (clock → Q) | 0,10 ns |
| InvSubBytes (S-box inversa, cerca de 12 níveis) | 0,61 ns |
| AddRoundKey da decifra | 0,67 ns |
| InvMixColumns (XOR em árvore) | 1,06 ns |
| mux de entrada do `state_q` | 1,12 ns |

O caminho que sai do controle (`mode_q` → `decrypt` efetivo → índice da rodada → mux de 11 round keys → AddRoundKey → InvMixColumns → estado) chega praticamente junto, em 1,13 ns. Portanto, tirar o controle do caminho, sozinho, não melhora o resultado.

**O limite é a S-box:** só ela consome cerca de 0,5 ns no típico, mais que o orçamento de 0,42 ns de um ciclo de 2 GHz (0,5 ns menos incerteza e setup). No típico, 2 GHz não fecha nem com um registrador logo depois da S-box.

**Frequência por divisor** (estimada a partir do caminho de 1,13 ns no típico e de 0,66 ns no rápido):

| Divisor | `sys_clk` | Período | Típico | Rápido |
|---|---|---|---|---|
| /1 | 2 GHz | 0,5 ns | não (-0,70) | não (-0,23) |
| /2 | 1 GHz | 1,0 ns | não (~-0,21) | sim (~+0,28) |
| /4 | 500 MHz | 2,0 ns | sim (~+0,79) | sim |
| /8 | 250 MHz | 4,0 ns | sim | sim |

A frequência máxima estimada do `sys_clk` é de cerca de 825 MHz no típico e de 1,4 GHz no rápido.

**`clk`:** o pior caminho é a decodificação de escrita do banco de registradores do SPI (`frame_clk_q` → `iv_q`). Fecha com slack 0,00 ns no típico e +0,11 ns no rápido.

### 3.4 Timing (hold)

Há violações de hold de até 0,11 ns (típico) e 0,15 ns (rápido) em `spi_sclk` (84) e `mem_clk` (3). Elas vêm dos clocks ideais com incerteza de 0,20 ns, que também é aplicada ao hold. O DC não corrige hold por padrão, e essa correção é feita depois da árvore de clock (CTS), no P&R. No rápido, o `sys_clk` tem 2 violações de hold de cerca de 0,00 ns.

### 3.5 Potência (estimada)

| Componente | Típico | Rápido |
|---|---|---|
| Fuga | 10,3 mW | 205 mW |
| Interna | 38,5 mW | 44,1 mW |
| Chaveamento (sem a rede `sys_clk`) | ~5 mW | ~5 mW |
| **Total realista** | **~54 mW** | **~254 mW** |

- **Total bruto:** o relatório mostra 2,25 W (típico) e 2,94 W (rápido). Mais de 2,2 W disso vem da rede `sys_clk` no topo, que ainda não tem árvore de clock e para a qual o wire-load model extrapola a carga para cerca de 1 µF (fanout de 3.000 flip-flops). Esse valor é um artefato e some quando o clock é bufferizado no P&R.
- **Atividade:** os números dinâmicos usam a atividade padrão do DC, sem SAIF da simulação, e servem só como ordem de grandeza. A fuga, que não depende de atividade, é o número mais confiável.
- **Fuga no rápido:** é cerca de 20 vezes maior, por causa da tensão mais alta e dos transistores rápidos do corner ff.
- **Clock gating:** nenhum (0 de 3.026 registradores), de propósito: o baseline serve de comparação na semana 12.

## 4. Construções ineficientes identificadas

- **Rodada inteira em um ciclo:** InvSubBytes, AddRoundKey e InvMixColumns em série. Só a S-box já excede o período no típico.
- **Controle no caminho de dados:** o índice da rodada e o `decrypt` efetivo são combinacionais e selecionam a round key no mesmo ciclo em que ela é usada. Hoje esse caminho empata com o da rodada e passaria a ser o crítico se a rodada fosse encurtada.
- **Datapath duplo:** as S-boxes diretas e inversas existem em paralelo (44,6 mil µm²), mas só um sentido é usado por operação.

## 5. Plano de correção (`sys_clk`)

| Opção | O que muda | Efeito esperado | Custo |
|---|---|---|---|
| A. Tirar o controle do caminho | Registrar o `decrypt` efetivo e pré-selecionar a próxima round key um ciclo antes | Nenhum ganho sozinha, porque a rodada pura empata; é pré-requisito de B | Pequeno, sem mudar a latência |
| B. Dividir a rodada | 2 estágios (S-box \| AddRoundKey + MixColumns), mais A e a expansão de chave em 2 ciclos | Rápido: ~0,35 ns por estágio, fecha 2 GHz. Típico: o estágio da S-box (~0,5 ns) continua sem fechar | Latência de ~21 ciclos por bloco em vez de 11; FSM e testes mudam |
| C. Células mais rápidas (LVT) | Síntese com LVT ou multi-Vt | Ganho de ~20 a 30% | Mais fuga; não fecha 2 GHz no típico |
| D. Frequência-alvo menor | Adotar como alvo do `sys_clk` o divisor que fecha | Já fecha em /4 (500 MHz) no típico e em /2 (1 GHz) no rápido, sem mudar o RTL | Depende do instrutor |

**Recomendação:** D, com o alvo do `sys_clk` em /4 (500 MHz) no corner típico e o /1 documentado como fora de especificação para uma rodada por ciclo.

Para fechar 2 GHz no típico, seria preciso dividir a própria S-box em estágios (S-box em campo composto com registrador no meio). Isso dá de 3 a 4 ciclos por rodada.

Vazão comparada, contando só a cifra e sem os ciclos de memória:

| Arquitetura | Ciclos por bloco | Tempo por bloco | Vazão |
|---|---|---|---|
| 1 rodada por ciclo a 500 MHz | 11 × 2 ns | 22 ns | ~5,8 Gbit/s |
| 1 rodada por ciclo a 825 MHz (máximo no típico) | 11 × 1,21 ns | ~13 ns | ~9,6 Gbit/s |
| 4 ciclos por rodada a 2 GHz | 44 × 0,5 ns | 22 ns | ~5,8 Gbit/s |

Ou seja, dividir a rodada para chegar a 2 GHz não aumenta a vazão.

## 6. Decisões a revisar

- **Frequência-alvo do `sys_clk`:** opção D ou B (seção 5). A atividade da semana diz que as frequências-alvo são definidas pelo instrutor.
- **Corner de referência:** o baseline é o típico. No rápido o `sys_clk` fecha em /2, mas o rápido não garante funcionamento.
- **Atraso de fio zerado** (seção 2.4): a correção do erro de unidade precisa ser aceita pelo instrutor, ou trocada por outra biblioteca ou modelo de fio.
- **Atrasos de entrada e saída:** os 20% do período são suposição. O Block Guide não especifica o ambiente externo.

## 7. Problemas encontrados

- **Atraso de fio 1000 vezes maior** (seção 2.4): achado porque o corner rápido saiu mais lento que o típico. Corrigido com `set_zero_interconnect_delay_mode`. Os números da primeira rodada (slack de -2,40 ns no típico) foram descartados.
- **Potência bruta de 2,25 W:** um relatório de potência por rede apontou a rede `sys_clk` sem árvore de clock. Documentado como artefato.
- **Caminho pessoal nos relatórios:** o log e o SVF tinham o caminho da pasta de trabalho no servidor, que foi removido antes do commit.

## 8. Próximos passos (semana 9, entrega 18/12)

- Formality: RTL como referência, `syn/netlist/minisoc_top_syn.v` (típico) como implementação e `syn/reports/default.svf` como guidance.
- Mesmas caixas-pretas da síntese para a memória e o PLL.
- Se uma correção de RTL entrar antes, refazer a síntese e o baseline e só então rodar a equivalência.
