# Contrato de comportamento

Modelo reutilizável para `<pasta da US>/contrato-comportamento.md`. É um **registro humano complementar** na pasta da US: não substitui nem se confunde com o contrato JSON versionado de execução emitido por [`scripts/selecionar-alias.py`](../scripts/selecionar-alias.py) ([separação de famílias](../references/configuracao.md#separação-de-famílias-executor-e-revisor)).

A seleção da `complexidade` e do `fluxo` pertence ao coordenador:

- `simples` (`fluxo: direto`): fluxo leve; a matriz é dispensada na r1 e só é aberta se houver recorrência (`corrigir_classe_com_matriz`) ou regra crítica com múltiplos caminhos indicada pelo coordenador.
- `media` (`fluxo: roteiro`): a matriz liga cada regra aos caminhos relevantes, testes e evidências da entrega; reutilizada e ampliada nas correções.
- `alta` (`fluxo: antecipado`): a cobertura mínima (regras, caminhos, invariantes intactas e controles válidos/inválidos) é combinada **antes do código** e verificada pela [revisão independente](../references/revisao.md).

## Cabeçalho (convenção do piloto)

```yaml
onda: 451
US: orq/154
ciclo: 1
complexidade: simples | media | alta
fluxo: direto | roteiro | antecipado
inicio: 2026-12-17T13:00:00-03:00
fim: 2026-12-17T15:00:00-03:00
executor: <alias/modelo>
revisor: <alias/modelo>
pr: "[<repo>#<n>](<url>)"
```

- `onda` é o **id inteiro da onda na Central** (não o nome da onda).
- `US` segue `<projeto>/<numero>` (ex.: `orq/154`).
- `ciclo` é o **inteiro (`>= 1`) do ciclo da US na Central**.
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

A contagem de recorrências e a decisão de escalada pertencem exclusivamente à Central (`orq us achado` / [`scripts/registrar-recorrencia.sh`](../scripts/registrar-recorrencia.sh), US #145, #158, #181), por `(PR, classe)`, **sem segundo contador** neste arquivo:

- **1ª ocorrência (`corrigir_caso`)**: corrigir o caso e vincular regra, teste e evidência ao novo SHA.
- **2ª ocorrência (`corrigir_classe_com_matriz`)**: ampliar esta matriz para todos os caminhos relevantes do mecanismo, incluir controles válidos, inválidos e regressões anteriores e corrigir o mecanismo.
- **3ª ocorrência técnica (`redesenhar_tecnico`)**: interromper a repetição no mesmo desenho e conduzir redesenho técnico conjunto (`orq us classe-redesenho`), **sem abrir pendência humana** nem aceitar o defeito. Persistindo após redesenho: `escalar_tecnico` (`orq us classe-escalar` com análise independente ou troca autorizada preservando famílias) e, sem progresso ou alternativa, `bloquear_impedimento` (responsável, próxima ação e condição de reavaliação).
- **Decisão humana genuína (`interromper_e_decidir` + `--fechar-lote-decisao`)**: reservada a escolhas reais de escopo, risco a aceitar, regra de negócio ou autorização (`--natureza decisao_humana` + `--justificativa`), consolidada em uma única pendência por `(PR, ciclo, rodada)` com respostas por item.
- **PR aprovada com SHA inalterado (`--aprovar-pr` / `pr_ja_aprovada_mesmo_sha`)**: preservada intacta mesmo após troca de modelo; não reabrir revisão nem contagem sem novo SHA.

| PR | Classe (Central) | Decisão da Central | Regras/caminhos ampliados na matriz | Referência / Pendência |
|---|---|---|---|---|
| `[<repo>#<n>](<url>)` | `<slug-da-classe>` | `corrigir_caso` \| `corrigir_classe_com_matriz` \| `redesenhar_tecnico` \| `escalar_tecnico` \| `bloquear_impedimento` \| `interromper_e_decidir` | `R1.1, R1.2` | `escalada` / lote `P<n>` (quando decisão humana) |

---

## Exemplo ilustrativo — US #144 (mesma regra em `status` e `reserva renovar --status`)

> Exemplo ilustrativo do piloto alinhado à implementação real do consumidor (`orq/internal/central/despacho.go`, `orq/internal/central/reserva.go`, `orq/internal/central/despacho_r17_test.go` e `orq/internal/cli/r17_2e_test.go`). A tentativa é identificada por **`(reserva, geração)`** nos dois caminhos (`orq us status ... --reserva <id> --geracao <n>` e `orq reserva renovar <id> --geracao <n> --status <plan|exec|rev>`), usando a mesma resolução de identidade (`declarado -> decisão do mesmo produtor no ciclo/rodada -> conferência positiva com pane -> nulo`), sem depender de o identificador do pane mudar.

```yaml
onda: 440
US: orq/144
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
| `R144-01` | `orq us status` | US `orq/144` em `rev`, R1 `(reserva=1, geração=1, pane=w1:p31, modelo=gpt-6.3-astra-medium, esforco=medium)` conferida | `orq us status orq/144 exec --rodada 1 --sha <sha1> --causa-retorno ci --modelo gpt-6.3-astra-medium --esforco medium --reserva 1 --geracao 1` (mesmo produtor identificado) | Exit 0; status transitado para `exec` | Muda: status da US, evento `us.status` no diário e rodada de revisão fechada para `(1, 1)`. Intacto: autoria `(gpt-6.3-astra-medium, medium)`, executor anterior e demais US. | `TestCLIR17RenovarEsforcoEMesmoPane` (setup R1) / `contrato-comportamento.test.sh` (simulação) | `v2 (a1b2c3d): observado na fonte do consumidor; simulado em fixture JSON` | `sucesso` |
| `R144-02` | `orq reserva renovar --status` | R2 `(reserva=2, geração=2, pane=w1:p32)` com contrato `c2` sem esforço e decisão direta da mesma tentativa gravada com `--esforco high` | `orq reserva renovar 2 --geracao 2 --pane w1:p32 --contrato c2.json --harness codex --modelo gpt-6.3-astra-high --status rev --papel revisao --rodada 2` (mesmo produtor) | Exit 0; reserva renovada e status `rev` aplicado preservando `high` | Muda: `renovada_em`/`vence_em`/`ultimo_inicio_em` na reserva e eventos obrigatórios `us.status` + `reserva.renovar` no diário. Intacto: `esforco_revisor=high`, `esforco=high`, `revisao_rodada` e métricas `PorModelo`. | `TestCLIR17RenovarEsforcoEMesmoPane/S1` / `TestAchadosR17RenovarPreservaEsforcoDaDecisao` | `v2 (a1b2c3d): observado na fonte do consumidor; simulado em fixture JSON` | `sucesso` |
| `R144-03` | `orq us status` | R1 `(reserva=1, geração=1, pane=w1:p31, gpt-6.3-astra-medium, medium)` devolvida e liberada; executor `gemini/medium`; R2 `(reserva=2, geração=2)` conferida em `w1:p31` com contrato `c2` (`gpt-6.3-astra-high`, sem esforço) | `orq us status orq/144 rev --rodada 2 --pane w1:p31 --papel revisao --reserva 2 --geracao 2` (troca de produtor no mesmo pane `w1:p31`) | Exit 0; identidade efetiva atualizada para `(2, 2)` (`gpt-6.3-astra-high`, esforço nulo) | Muda: `modelo_revisor`/`modelo=gpt-6.3-astra-high`, `esforco_revisor`/`esforco=nil`, evento `us.status` no diário. Intacto: executor `gemini/medium`, histórico de R1 `(1, 1)` e `reserva.vence_em`. | `TestAchadosR17TrocaDeProdutorMesmoPane` / `contrato-comportamento.test.sh` (simulação) | `v2 (a1b2c3d): observado na fonte do consumidor; simulado em fixture JSON` | `sucesso` |
| `R144-04` | `orq reserva renovar --status` | Mesmo estado inicial de `R144-03`, nova reserva `(2, 2)` reutilizando o mesmo pane `w1:p31` | `orq reserva renovar 2 --geracao 2 --pane w1:p31 --contrato c2.json --harness codex --modelo gpt-6.3-astra-high --status rev --papel revisao --rodada 2` (troca de produtor no mesmo pane) | Exit 0; mesma resolução de identidade de `R144-03` aplicada na renovação | Muda: `modelo_revisor`/`modelo=gpt-6.3-astra-high`, `esforco_revisor`/`esforco=nil`, tempos da reserva e eventos `us.status` + `reserva.renovar`. Intacto: executor `gemini/medium`, histórico de R1 `(1, 1)` e demais reservas. | `TestCLIR17RenovarEsforcoEMesmoPane/S2` / `TestAchadosR17TrocaDeProdutorMesmoPane` | `v2 (a1b2c3d): observado na fonte do consumidor; simulado em fixture JSON` | `sucesso` |
| `R144-05` | `orq us status` e `orq reserva renovar --status` | (a) Caso independente com contrato `c2` **sem esforço** para `(2, 2)` com ou sem decisão `high` do mesmo produtor; (b) Reserva `(2, 2)` com contrato `c2_medium` (**esforço `medium`**) | (a) Omitir `--esforco` nos dois caminhos com `c2`; (b) Omitir `--esforco` na renovação com `c2_medium` | (a) Exit 0: herda `high` só da decisão do mesmo produtor `(2, 2)` e fica `nil` na troca, sem herdar `medium` de `(1, 1)`; (b) Exit != 0 (`divergencia_modelo`) | Em (a) — Intacto: esforço da decisão de `(2, 2)` ou `nil` sem vazamento de `(1, 1)`. Em (b) — Muda: persiste `despacho_controle` com `esperado_esforco="medium"`, `divergencia=TRUE`, `resolvido_em=NULL` e grava `us.despacho_divergencia`; Intacto: `us` e `revisao_rodada`. | `TestAchadosR17RenovarPreservaEsforcoDaDecisao` / `despacho.go:459-469,750-810` | `v3 (a1b2c3d): observado na fonte do consumidor; simulado em fixture JSON` | `sucesso` |
| `R144-06` | `orq us status` e `orq reserva renovar --status` | (a) Escopo/contrato divergente; (b) Divergência `divergencia_modelo` aberta na reserva `(2, 2)` (`orq/144`, `revisao`, contrato `c2_medium`), coexistindo com reserva `10` divergente no mesmo escopo (`orq/144`, `revisao`), reserva `11` divergente em outro papel da mesma US (`orq/144`, `implementacao`) e reserva `12` divergente em outra US (`orq/999`, `revisao`) | (a) Recusa de escopo seguida de ação válida; (b) Tentar trocar para contrato sem esforço na mesma reserva `(2, 2)`; (c) Tentar reconferir `(2, 2)` **com `--status rev`** enquanto reserva `11` (`implementacao` na mesma US) segue divergente; (d) Reconferir `(2, 2)` no contrato original **sem `--status`**; (e) Tentar avançar `--status rev` ainda com `11` divergente, e depois após resolver `11` (mantendo `12` de outra US divergente) | (a) 1ª: exit != 0, 2ª: exit 0; (b) exit != 0 (`contrato_divergente`); (c) exit != 0 (`divergencia_modelo`, rollback atômico); (d) exit 0 (reconferência isolada); (e) 1ª: exit != 0 (bloqueio por US), 2ª: exit 0 (outra US não bloqueia) | Em (a)/(b) — Intacto: todos os registros preservados (`despacho.go:693-722`, `despacho_test.go:292-301`). Em (c) — bloqueio é por **US inteira** (`despacho.go:937-955`, `reserva.go:1235-1256`) e falha reverte a transação inteira (`store.go:188-217`), sem gravação parcial. Em (d) (`despacho.go:759-770,783-792`): resolução é por **`(projeto, ref, onda_id, ciclo, papel)`** — própria reserva `(2, 2)` limpa `divergencia=FALSE` e **mantém `resolvido_em=NULL`**; reserva `10` (mesmo escopo) recebe `resolvido_em=<instante>`; reservas `11` (outro papel) e `12` (outra US) ficam intactas (`divergencia=TRUE`, `resolvido_em=NULL`); diário grava `us.despacho_conferido` + `reserva.renovar` (sem `us.status`). Em (e): avanço de status permanece bloqueado enquanto `11` estiver aberta na mesma US e passa após resolver `11`, mesmo com `12` aberta em outra US. Troca sem esforço corre em caso independente. | `despacho.go:693-722,759-792,937-955` / `reserva.go:1225-1256` / `store.go:188-217` / `despacho_test.go:292-301` | `v5 (a1b2c3d): observado na fonte do consumidor; simulado em fixture JSON` | `sucesso` |
| `R144-07` | `orq us status` e `orq reserva renovar --status` | Tentativa `(2, 2)` já aplicada com `gpt-6.3-astra-high` e esforço `high` | Repetir a mesma chamada válida em `orq us status --reserva 2 --geracao 2` e em `orq reserva renovar 2 --geracao 2 --status rev` | Exit 0 nos dois caminhos (em `us status`: `alterada=false`) | Em `orq us status` idêntico (`us.go:511-539`, `despacho_r17_test.go:213-218`): **totalmente inerte** — Intacto: `us`, `reserva`, `despacho_controle`, `revisao_rodada`, **diário (nenhum evento novo)** e métricas. Em `orq reserva renovar --status` (`reserva.go:1355-1404`): Muda (eventos obrigatórios): `renovada_em`/`vence_em`/`ultimo_inicio_em` crescem monotonicamente e grava `us.status` + `reserva.renovar`; Intacto: autoria, esforço `high`, `revisao_rodada` e métricas `PorModelo`. | `despacho_r17_test.go:140-149,213-218` / `us.go:511-539` / `reserva.go:1355-1404` | `v3 (a1b2c3d): observado na fonte do consumidor; simulado em fixture JSON` | `sucesso` |
| `R144-08` | `orq us status` e `orq reserva renovar --status` | Estado gravado antes de reiniciar/recarregar o armazenamento | Recarregar o armazenamento e repetir os controles nos dois caminhos (`orq us status` idêntico e `orq reserva renovar --status`) | Exit 0 nos dois caminhos; identidade por `(reserva, geração)` e histórico preservados | Após releitura: `orq us status` idêntico segue inerte (diário intacto); `orq reserva renovar --status` emite `us.status` + `reserva.renovar` com `vence_em` estritamente crescente (relógio retomado do estado persistido, sem encurtar validade). Armazenamento: **PostgreSQL** no consumidor `orq`; **JSON** na fixture isolada da skill. | `contrato-comportamento.test.sh` (releitura JSON simulada) | `v3 (a1b2c3d): simulado em fixture JSON (consumidor real usa PostgreSQL)` | `sucesso` |
| `R144-09` | `orq reserva renovar --status` | Armazenamento de teste não inicializado (setup ausente) | Executar `orq reserva renovar 2 --geracao 2 --status rev` esperando validar regra de esforço | Exit != 0 por armazenamento ausente antes da validação da regra | Não alcançou a etapa de validação da regra; resultado não comprova sucesso nem falha do mecanismo. | `contrato-comportamento.test.sh` (`nao_alcancou_etapa_alvo`) | `v1 (dead001): erro de fixture antes da regra (corrigido em v2)` | `nao_alcancou_etapa_alvo` |

## Exemplos de evidência suficiente e insuficiente

### Evidência suficiente

- Vinculada explicitamente à versão e ao SHA do head revisado (ex.: `v2 (a1b2c3d)`), produzida no relatório válido segundo [`scripts/validar-relatorio.py`](../scripts/validar-relatorio.py).
- Comprova que o teste alcançou a etapa alvo e verifica **resultado + efeitos esperados + o que permaneceu intacto** (estado persistido, diário e métricas quando aplicável).
- Cobre todos os caminhos da mesma regra (`orq us status` e `orq reserva renovar --status`), controles válidos, controles inválidos (recusa seguida de ação válida) e regressões anteriores.

### Evidência insuficiente

- **Não alcançou a etapa alvo:** teste passou ou falhou em erro de setup/flag/autenticação antes de exercitar a regra e foi marcado como `sucesso` (ex.: `R144-09`).
- **Cobertura parcial de caminhos:** comprovou a correção em `orq us status`, mas não exercitou `orq reserva renovar --status` nem verificou se o diário e as métricas permaneceram intactos após recusa.
- **Versão/SHA reciclado ou ambíguo:** cita saída de `v1` para justificar entrega de `v2`, mistura SHAs ou traz marcadores de incompleto (`aguardando testes`, `pendente`) rejeitados por `validar-relatorio.py`.
- **Recorrência tratada como caso isolado:** na 2ª ocorrência da mesma `(PR, classe)` (`corrigir_classe_com_matriz`), devolveu apenas um teste pontual sem ampliar a matriz com variantes e regressões.

### Exemplo de recorrência intercalada (decisão da Central)

Na mesma PR `[orq#77](https://github.com/BasisTI/orq/pull/77)`, com classes `esforco_omitido` (`A`) e `diario_duplicado` (`B`) intercaladas e troca de modelo entre rodadas:

1. **r1 (`A`, modelo `gemini-4-neon-medium`)** → Central retorna `corrigir_caso` (1ª de `A`).
2. **r2 (`B`, modelo `gpt-6.3-astra`)** → Central retorna `corrigir_caso` (1ª de `B`).
3. **r3 (`A`, modelo `claude-opus-5-5`, troca de modelo)** → Central conta 2ª de `A` e retorna `corrigir_classe_com_matriz` → executor amplia `contrato-comportamento.md` com todos os caminhos de `A` (`orq us status` e `orq reserva renovar --status`, controles válidos/inválidos e regressões) e corrige o mecanismo.
4. **r4 (`B`, modelo `gemini-4-neon-medium`)** → Central conta 2ª de `B` e retorna `corrigir_classe_com_matriz`.
5. **r5 (`A`, modelo `gpt-6.3-astra`, natureza `tecnica`)** → Central conta 3ª de `A` e retorna `redesenhar_tecnico` → ciclo no mesmo desenho é interrompido para redesenho técnico conjunto (`orq us classe-redesenho`), **sem abrir pergunta humana** (decisões humanas genuínas da rodada seguem separadas em lote consolidado via `--fechar-lote-decisao`).
6. **Aprovação (`--aprovar-pr` no SHA `a1b2c3d`)** → tentativa posterior de registrar achado em `a1b2c3d` (inclusive após troca de modelo) é recusada com `pr_ja_aprovada_mesmo_sha` (saída 3), preservando a PR aprovada intacta.
