# Contrato de comportamento

Modelo reutilizável para `<pasta da US>/contrato-comportamento.md`. É um **registro humano complementar** na pasta da US: não substitui nem se confunde com o contrato JSON versionado de execução emitido por [`scripts/selecionar-alias.py`](../scripts/selecionar-alias.py) ([separação de famílias](../references/configuracao.md#separação-de-famílias-executor-e-revisor)).

A seleção da `complexidade` e do `fluxo` pertence ao coordenador:

- `simples` (`fluxo: direto`): fluxo leve; a matriz é dispensada na r1 e só é aberta se houver recorrência (`corrigir_classe_com_matriz`) ou regra crítica com múltiplos caminhos.
- `media` (`fluxo: roteiro`): a matriz liga cada regra aos caminhos relevantes, testes e evidências da entrega; reutilizada e ampliada nas correções.
- `alta` (`fluxo: antecipado`): a cobertura mínima (regras, caminhos, invariantes intactas e controles válidos/inválidos) é combinada **antes do código** e verificada pela [revisão independente](../references/revisao.md).

## Cabeçalho (convenção do piloto)

```yaml
onda: <id ou nome da onda>
US: <projeto>#<numero>
ciclo: <inteiro >= 1>
complexidade: simples | media | alta
fluxo: direto | roteiro | antecipado
inicio: 2026-12-17T13:00:00-03:00
fim: 2026-12-17T15:00:00-03:00
executor: <alias/modelo>
revisor: <alias/modelo>
pr: "[<repo>#<n>](<url>)"
```

- `inicio` e `fim` usam RFC3339 com fuso horário (`fim` permanece vazio enquanto o ciclo estiver aberto).
- `pr` segue [como citar uma MR ou PR](../SKILL.md#como-citar-uma-mr-ou-pr).

## Classificação dos resultados

Cada execução registrada na matriz recebe exatamente uma classificação:

- `sucesso`: alcançou a etapa alvo, produziu o resultado esperado e preservou intacto tudo o que não devia mudar.
- `falha`: alcançou a etapa alvo, mas o resultado ou algum efeito esperado (inclusive o que devia permanecer intacto) divergiu.
- `nao_alcancou_etapa_alvo`: parou antes da etapa alvo (erro de setup, flag inválida anterior, pré-condição ausente, stub incompleto ou branch não exercitada). **Nunca** conta como `sucesso` nem comprova cobertura da regra.

## Matriz de regras e evidências

Reutilize a mesma tabela nas rodadas de correção (`r≥2`), acrescentando novas versões/SHAs sem apagar regressões anteriores. Inclua controles válidos, controles inválidos e regressões já corrigidas.

| ID | Caminho | Estado inicial | Ação | Resultado esperado | Efeitos esperados e o que permanece intacto | Teste | Evidência por versão | Classificação |
|---|---|---|---|---|---|---|---|---|
| `R1.1` | `<comando / endpoint / fluxo>` | `<pré-condição concreta>` | `<entrada ou comando executado>` | `<retorno / saída / exit code>` | `Muda: <efeito>. Intacto: <estado, diário, métricas, outras PRs>.` | `<arquivo::caso ou comando>` | `v1 (<sha>): <resumo objetivo e caminho do log>` | `sucesso` \| `falha` \| `nao_alcancou_etapa_alvo` |

## Recorrências por PR e classe (decisão da Central)

A contagem de recorrências e a decisão de escalada pertencem exclusivamente à Central (`orq us achado` / [`scripts/registrar-recorrencia.sh`](../scripts/registrar-recorrencia.sh), US #145), por `(PR, classe)`, **sem segundo contador** neste arquivo:

- **1ª ocorrência (`corrigir_caso`)**: corrigir o caso e vincular regra, teste e evidência ao novo SHA.
- **2ª ocorrência (`corrigir_classe_com_matriz`)**: ampliar esta matriz para todos os caminhos relevantes do mecanismo, incluir controles válidos, inválidos e regressões anteriores e corrigir o mecanismo.
- **3ª ocorrência (`interromper_e_decidir`)**: interromper novas rodadas no mesmo desenho e abrir a única decisão humana pela Central.
- **PR aprovada com SHA inalterado (`--aprovar-pr` / `pr_ja_aprovada_mesmo_sha`)**: preservada intacta mesmo após troca de modelo; não reabrir revisão nem contagem sem novo SHA.

| PR | Classe (Central) | Decisão da Central | Regras/caminhos ampliados na matriz | Referência / Pendência |
|---|---|---|---|---|
| `[<repo>#<n>](<url>)` | `<slug-da-classe>` | `corrigir_caso` \| `corrigir_classe_com_matriz` \| `interromper_e_decidir` | `R1.1, R1.2` | `escalada` / `P<n>` (quando 3ª) |

---

## Exemplo ilustrativo — US #144 (mesma regra em `status` e `renovacao`)

> Exemplo ilustrativo do piloto demonstrando como a mesma regra de atualização de agente, modelo e esforço no pane é acompanhada nos dois caminhos (`status` e `renovacao`), verificando estado persistido, diário e métricas.

```yaml
onda: 440
US: orq#144
ciclo: 1
complexidade: alta
fluxo: antecipado
inicio: 2026-12-10T09:00:00-03:00
fim: 2026-12-10T12:30:00-03:00
executor: implementacao-padrao/gemini-4-neon-medium
revisor: revisao-padrao/gpt-6.3-astra-medium
pr: "[orq#77](https://github.com/BasisTI/orq/pull/77)"
```

| ID | Caminho | Estado inicial | Ação | Resultado esperado | Efeitos esperados e o que permanece intacto | Teste | Evidência por versão | Classificação |
|---|---|---|---|---|---|---|---|---|
| `R144-01` | `orq us status` | US `orq#144` em `exec`, pane `w1:p2`, agente `exec-a`, modelo `m1`, esforço `medium` | Repetir `status` com mesmo agente `exec-a`, modelo `m1`, esforço `high` | Exit 0; status `exec` atualizado | Muda: esforço gravado para `high`; diário registra atualização; métricas refletem `m1`. Intacto: agente `exec-a`, pane `w1:p2`, ciclo e demais US. | `TestStatusMesmoAgente` | `v2 (a1b2c3d): pass; estado=high, diario +1, metricas sem duplicar` | `sucesso` |
| `R144-02` | `orq us renovar` | Mesmo estado inicial de `R144-01` | Renovar despacho no mesmo pane com mesmo agente `exec-a`, modelo `m1`, esforço `high` | Exit 0; despacho renovado | Muda: validade/esforço atualizados no estado persistido e no diário. Intacto: agente `exec-a`, histórico anterior e métricas de rodadas já fechadas. | `TestRenovacaoMesmoAgente` | `v2 (a1b2c3d): pass; estado=high, diario +1, metricas coerentes` | `sucesso` |
| `R144-03` | `orq us status` | Pane `w1:p2` com agente `exec-a` (`m1`, `medium`) | Trocar agente no mesmo pane para `exec-b` (`m2`, `low`) via `status` | Exit 0; titular trocado para `exec-b` | Muda: estado persistido atualiza agente/modelo/esforço; diário grava `modelo_antes=m1`; métricas atribuem trecho novo a `m2`. Intacto: histórico de `m1` e demais panes. | `TestStatusTrocaAgenteMesmoPane` | `v2 (a1b2c3d): pass; modelo_antes=m1 no diario, metricas separadas` | `sucesso` |
| `R144-04` | `orq us renovar` | Pane `w1:p2` com agente `exec-a` (`m1`, `medium`) | Trocar agente no mesmo pane para `exec-b` (`m2`, `low`) via `renovacao` | Exit 0; mesma regra de `R144-03` aplicada na renovação | Muda: estado persistido, `modelo_antes=m1` no diário e métricas de `m2`. Intacto: histórico de `m1` e reservas de outras US. | `TestRenovacaoTrocaAgenteMesmoPane` | `v2 (a1b2c3d): pass; comportamento paritário com status` | `sucesso` |
| `R144-05` | `orq us status` e `orq us renovar` | Pane `w1:p2` com `exec-a` (`m1`, `medium`) | Omitir `--esforco` com mesmo agente (`m1`) e omitir `--esforco` na troca de agente (`m2`) | Exit 0 nos dois caminhos; mesmo agente preserva `medium`; troca de agente não herda esforço incompatível de `m1` | Muda: apenas campos informados (ou esforço limpo/padrão do novo modelo na troca). Intacto: estado consistente, diário fiel e métricas sem valor espúrio. | `TestEsforcoOmitidoStatusERenovacao` | `v2 (a1b2c3d): pass; ambos caminhos preservam ou limpam conforme regra` | `sucesso` |
| `R144-06` | `orq us status` e `orq us renovar` | Pane `w1:p2` com `exec-a` (`m1`, `medium`), diário com `N` entradas | Controle inválido (ex.: modelo/esforço recusado) seguido de ação válida no mesmo pane | 1ª chamada: exit != 0 (recusa); 2ª chamada: exit 0 | Na recusa — Intacto: estado persistido (`m1`/`medium`), diário (continua `N` entradas) e métricas sem alteração. Na ação válida — Muda: aplica normalmente sem resíduo da recusa. | `TestRecusaSeguidaDeAcaoValida` | `v2 (a1b2c3d): pass; recusa zero efeitos, acao valida aplicada` | `sucesso` |
| `R144-07` | `orq us status` e `orq us renovar` | Estado após `R144-03`/`R144-04` | Repetir a mesma chamada válida (idempotência) | Exit 0 sem erro | Intacto: estado persistido, contagem de entradas relevantes no diário e métricas não duplicam. | `TestRepeticaoIdempotente` | `v2 (a1b2c3d): pass; sem duplicacao em estado, diario ou metricas` | `sucesso` |
| `R144-08` | `orq us status` e `orq us renovar` | Estado gravado em banco antes de reiniciar processo/daemon | Reiniciar processo/daemon, consultar estado e executar nova `status` e `renovacao` | Exit 0; regra e histórico preservados após reinício | Muda: apenas a nova operação pós-reinício. Intacto: estado persistido anterior, diário histórico e métricas acumuladas. | `TestReinicioPreservaEstadoDiarioMetricas` | `v2 (a1b2c3d): pass; reabertura do SQLite preserva invariantes` | `sucesso` |
| `R144-09` | `orq us renovar` | Banco de teste não inicializado (setup ausente) | Executar `orq us renovar` esperando validar regra de esforço | Exit != 0 por banco ausente antes da validação da regra | Não alcançou a etapa de validação da regra; resultado não comprova sucesso nem falha do mecanismo. | `TestRenovacaoSetupIncompleto` | `v1 (dead001): erro de fixture antes da regra (corrigido em v2)` | `nao_alcancou_etapa_alvo` |

## Exemplos de evidência suficiente e insuficiente

### Evidência suficiente

- Vinculada explicitamente à versão e ao SHA do head revisado (ex.: `v2 (a1b2c3d)`), produzida no relatório válido segundo [`scripts/validar-relatorio.py`](../scripts/validar-relatorio.py).
- Comprova que o teste alcançou a etapa alvo e verifica **resultado + efeitos esperados + o que permaneceu intacto** (estado persistido, diário e métricas quando aplicável).
- Cobre todos os caminhos da mesma regra (`status` e `renovacao`), controles válidos, controles inválidos (recusa seguida de ação válida) e regressões anteriores.

### Evidência insuficiente

- **Não alcançou a etapa alvo:** teste passou ou falhou em erro de setup/flag/autenticação antes de exercitar a regra e foi marcado como `sucesso` (ex.: `R144-09`).
- **Cobertura parcial de caminhos:** comprovou a correção em `orq us status`, mas não exercitou `orq us renovar` nem verificou se o diário e as métricas permaneceram intactos após recusa.
- **Versão/SHA reciclado ou ambíguo:** cita saída de `v1` para justificar entrega de `v2`, mistura SHAs ou traz marcadores de incompleto (`aguardando testes`, `pendente`) rejeitados por `validar-relatorio.py`.
- **Recorrência tratada como caso isolado:** na 2ª ocorrência da mesma `(PR, classe)` (`corrigir_classe_com_matriz`), devolveu apenas um teste pontual sem ampliar a matriz com variantes e regressões.

### Exemplo de recorrência intercalada (decisão da Central)

Na mesma PR `[orq#77](https://github.com/BasisTI/orq/pull/77)`, com classes `esforco_omitido` (`A`) e `diario_duplicado` (`B`) intercaladas e troca de modelo entre rodadas:

1. **r1 (`A`, modelo `gemini-4-neon-medium`)** → Central retorna `corrigir_caso` (1ª de `A`).
2. **r2 (`B`, modelo `gpt-6.3-astra`)** → Central retorna `corrigir_caso` (1ª de `B`).
3. **r3 (`A`, modelo `claude-opus-5-5`, troca de modelo)** → Central conta 2ª de `A` e retorna `corrigir_classe_com_matriz` → executor amplia `contrato-comportamento.md` com todos os caminhos de `A` (`status` e `renovacao`, controles válidos/inválidos e regressões) e corrige o mecanismo.
4. **r4 (`B`, modelo `gemini-4-neon-medium`)** → Central conta 2ª de `B` e retorna `corrigir_classe_com_matriz`.
5. **r5 (`A`, modelo `gpt-6.3-astra`)** → Central conta 3ª de `A` e retorna `interromper_e_decidir` → ciclo interrompido e pendência única aberta por `registrar-recorrencia.sh` (sem afetar outras PRs).
6. **Aprovação (`--aprovar-pr` no SHA `a1b2c3d`)** → tentativa posterior de registrar achado em `a1b2c3d` (inclusive após troca de modelo) é recusada com `pr_ja_aprovada_mesmo_sha` (saída 3), preservando a PR aprovada intacta.
