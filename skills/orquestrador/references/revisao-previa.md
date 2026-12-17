# Revisão técnica prévia

Reserva a análise técnica antecipada para as US em que uma decisão tardia de desenho gera retrabalho. Esta referência define a classificação no pré-voo, o roteamento por complexidade, os limites da etapa e os modelos de [proposta de desenho](../assets/proposta-desenho.md) e [parecer de desenho](../assets/parecer-desenho.md). A matriz detalhada de verificação e a medição do piloto são entregas separadas do épico.

## Classificação no pré-voo

No pré-voo ([despacho](despacho.md#elegibilidade)), antes de despachar a implementação R1, o coordenador registra três campos sobre a US:

- **complexidade:** `simples` | `media` | `alta`
- **justificativa:** risco concreto de retrabalho por decisão tardia de desenho (ou por que esse risco não existe)
- **fluxo:** `direto` | `roteiro` | `antecipado`

| Complexidade | Fluxo | Quando aplicar | O que acontece antes da implementação R1 |
|---|---|---|---|
| `simples` | `direto` | Mudança pontual, escopo local e sem ambiguidade de contrato, estado ou integração. | Mantém o fluxo atual: despacha implementação R1 diretamente, sem proposta nem parecer. |
| `media` | `roteiro` | Alteração com regras de borda ou múltiplos arquivos no mesmo repositório, mas sem disputa de concorrência, identidade, recuperação, migração ou integração crítica. | Executor entrega [proposta de desenho](../assets/proposta-desenho.md); coordenador consolida `contrato-comportamento.md` na pasta da US (`revisor: n/a`) e libera R1. Se a proposta expuser risco de alta complexidade, o coordenador pode escalar para `antecipado` antes de codificar. |
| `alta` | `antecipado` | Decisão tardia de desenho tende a gerar retrabalho de várias rodadas (concorrência, identidade, recuperação, migração ou integração entre repositórios). | Executor entrega [proposta de desenho](../assets/proposta-desenho.md) → revisor independente (família distinta) entrega [parecer de desenho](../assets/parecer-desenho.md) → coordenador consolida `contrato-comportamento.md` na pasta da US. |

### Sinais de alta complexidade

Exemplifique a justificativa ancorada no risco real da US:

- **Concorrência:** múltiplos workers ou coordenadores disputando estado, locks, retomada concorrente, idempotência ou corridas entre escrita e leitura de artefatos.
- **Identidade:** separação de famílias e modelos, credenciais e identidades de forja (`GLAB_CONFIG_DIR`, `gh`), autoria de notas/revisões ou validação de modelo efetivo no pane.
- **Recuperação:** retomada após queda, timeout ou processo em segundo plano, invalidação de relatório antigo ou de outro SHA, reabertura de worktree e limpeza segura de recursos.
- **Migração:** evolução de schema, formato de arquivo, configuração ou contrato com convivência entre versões e compatibilidade retroativa.
- **Integração entre repositórios:** contratos compartilhados entre `BasisTI/skills`, `BasisTI/orq` (Central), overlays/IaC e repositórios de aplicação, em que descompasso de CLI, payload ou ordem de merge quebra o fluxo ponta a ponta.

### Exemplos ilustrativos do piloto (alta complexidade)

Os exemplos abaixo são ilustrativos para calibrar o piloto:

- **US #143 (alta):** **identidade** e **integração entre repositórios** — separação de famílias, fallback de modelos, contrato JSON de execução e conferência de modelo efetivo entre skill e harnesses.
- **US #144 (alta):** **migração** e **integração entre repositórios** — evolução de formato/contrato e convivência segura entre componentes coordenados.
- **US #145 (alta):** **concorrência**, **recuperação** e **integração entre repositórios** — retomada idempotente exclusiva via Central, classificação de estados de worker, validação de relatório por SHA/rodada, contagem de recorrências por classe e preservação de aprovação por SHA.

## Execução com recursos já disponíveis

A análise prévia reaproveita integralmente a infraestrutura existente, **sem adulterar R1, reservas ou o contrato JSON de execução**:

- **Par, separação de famílias e contrato JSON:** resolva o par executor/revisor uma vez por [`scripts/selecionar-alias.py`](../scripts/selecionar-alias.py), mantendo a barreira de [separação de famílias](configuracao.md#separação-de-famílias-executor-e-revisor), `fallback`, conferência de modelo efetivo no pane e autorizações da sessão/projeto. Não altere o schema nem os campos do contrato JSON de execução.
- **Panes, worktree e reservas:** reutilize o worktree já preparado para a US, os mesmos panes (`TG-<ref>_Executor` e, quando `antecipado`, `TG-<ref>_Revisor`), o mesmo `TMPDIR` e o mesmo registro `orq recursos gravar`. Não crie papel paralelo nem reabra reserva por causa da etapa prévia.
- **Espera e retomada:** acompanhe a gravação de `proposta-desenho.md` e `parecer-desenho.md` com [`scripts/espera-onda.sh`](../scripts/espera-onda.sh) (passando `<agente>=<caminho do artefato prévio>`) e reaproveite [`scripts/retomar-worker.sh`](../scripts/retomar-worker.sh) em caso de ociosidade sem entrega ([acompanhamento](acompanhamento.md#worker-ativo-implica-espera-armada)).
- **Isolamento de diretórios e contadores:** grave os artefatos da etapa em `<pasta da US>/revisao-previa/` (`proposta-desenho.md` e `parecer-desenho.md`, sempre via `.<arquivo>.tmp` e `mv`) e o consolidado em `<pasta da US>/contrato-comportamento.md`. Não grave nada em `implementacao/r1/` nem `revisao/r1/`, não abra MR/PR de código nesta etapa e não chame `orq us revisao`, `orq us achado` ou `orq us pr-aprovar` durante a análise prévia.
- **Separação da contagem de revisões e da aprovação por SHA:** a etapa prévia não consome R1, não entra na contagem de revisões de código e não registra nem antecipa aprovação por SHA. Quando a etapa termina, a implementação começa normalmente em R1 e a revisão de código começa normalmente em R1 sobre o SHA do PR/MR.

## Fluxo da etapa, limite de ciclos e impasses

1. **Proposta do executor (`roteiro` e `antecipado`):** somente leitura sobre o código. O executor preenche [proposta-desenho.md](../assets/proposta-desenho.md) identificando caminhos, regras, limites e estratégia de testes, grava em `<pasta da US>/revisao-previa/proposta-desenho.md` e avisa o coordenador somente se estiver `idle` ou `done` ([despacho](despacho.md#aviso-ao-coordenador)).
2. **Parecer do revisor (`antecipado`):** somente leitura, com papel `qa-adversarial` e família distinta da do executor. O revisor preenche [parecer-desenho.md](../assets/parecer-desenho.md) procurando premissas frágeis, caminhos omitidos, lacunas de teste e divergências, grava em `<pasta da US>/revisao-previa/parecer-desenho.md` e avisa o coordenador somente se estiver `idle` ou `done`.
3. **Consolidação do coordenador:** o coordenador consolida o resultado em `contrato-comportamento.md` na pasta da US (`<pasta da US>/contrato-comportamento.md`).

### Limite de 1 análise e 1 consolidação

- Cada ciclo da etapa prévia é limitado a **uma análise** (1 proposta + 1 parecer no fluxo `antecipado`, ou 1 proposta no fluxo `roteiro`) e **uma consolidação**.
- Não abra rodadas sucessivas de réplica/tréplica entre executor e revisor no desenho.
- Se restar **divergência que exija decisão** (escolha de comportamento, escopo, compatibilidade ou risco aceito não coberto pelos critérios/ADRs), o coordenador **não inicia a implementação afetada**: registra o ponto em `contrato-comportamento.md` como bloqueado por decisão e abre pendência pelo arquivo em `<pasta da US>/pendencias/<slug>.md` ([acompanhamento](acompanhamento.md#abrir-a-pendência-pelo-arquivo)) com contexto, opções, impacto, recomendação e o que fica bloqueado. Trabalho independente não afetado pode prosseguir.

## Convenção do piloto em `contrato-comportamento.md`

O coordenador grava `contrato-comportamento.md` na pasta da US (`<pasta da US>/contrato-comportamento.md`) como **registro humano complementar** — sem substituir nem se confundir com o contrato JSON de execução gerado por `scripts/selecionar-alias.py`.

Para o piloto, o cabeçalho de `contrato-comportamento.md` registra de forma explícita:

- `onda`: identificador da onda (ex.: `451`)
- `US`: referência da story (ex.: `orq #153`)
- `ciclo`: número do ciclo da etapa prévia (ex.: `1`)
- `complexidade`: `simples` | `media` | `alta`
- `fluxo`: `direto` | `roteiro` | `antecipado`
- `inicio`: data/hora de início da etapa com fuso em RFC3339 (ex.: `2026-12-17T13:05:00-03:00`)
- `fim`: data/hora de fim da consolidação com fuso em RFC3339 (ex.: `2026-12-17T13:28:00-03:00`)
- `executor`: responsável pela proposta/implementação (alias, modelo e família)
- `revisor`: responsável pelo parecer (alias, modelo e família; ou `n/a` quando não houver parecer independente)

Além dos metadados do piloto, o arquivo consolida: justificativa da classificação, comportamento e invariantes acordados, caminhos/limites, estratégia de testes e eventuais pendências humanas (`TG-<ref>#P<n>`). Ao despachar a R1, o pacote de implementação e o de revisão citam `contrato-comportamento.md` pelo nome do artefato e caminho na pasta da US, sem alterar os modelos existentes de pacote.

## Preservação da revisão de código (R1 e seguintes)

A revisão técnica prévia reduz retrabalho de desenho, mas **não substitui nem atenua a revisão de código** ([revisão](revisao.md)):

- A **revisão R1 continua completa**, avaliando o diff, testes, consumidores e ambiente real no SHA entregue.
- As **rodadas seguintes (R≥2)** continuam verificando as correções no novo SHA e atacando o delta.
- O **revisor mantém autonomia integral** para apontar defeitos reais de implementação ou regressões, mesmo que o código siga uma premissa da proposta prévia que se mostrou incorreta na prática.

## Casos reproduzíveis

Os quatro cenários abaixo são reproduzíveis localmente e verificados pelo roteiro automatizado em [`scripts/tests/revisao-previa.test.sh`](../scripts/tests/revisao-previa.test.sh) (execução isolada em `TMPDIR`, sem tocar na Central, no Taiga ou na forja). Os nomes de US e timestamps nos cenários são ilustrativos.

### Caso 1 — `simples` (`direto`)

- **Cenário:** correção de texto/link em um único arquivo de documentação, sem alteração de estado, concorrência, identidade ou contrato.
- **Pré-voo:** `complexidade: simples`, `fluxo: direto`, justificativa objetiva ("ajuste textual isolado sem decisão de desenho com risco de retrabalho").
- **Efeito esperado:** não cria `revisao-previa/proposta-desenho.md` nem `parecer-desenho.md`; despacha direto para `implementacao/r1/`; R1 completa preservada.

### Caso 2 — `media` (`roteiro`)

- **Cenário:** nova validação de borda em um único script local, com impacto conhecido em testes mas sem disputa de concorrência, migração ou integração entre repositórios.
- **Pré-voo:** `complexidade: media`, `fluxo: roteiro`.
- **Efeito esperado:** executor entrega `revisao-previa/proposta-desenho.md` (caminhos, regras, limites, testes); coordenador consolida `contrato-comportamento.md` na pasta da US com `ciclo: 1`, `complexidade: media`, `fluxo: roteiro`, `inicio`/`fim` em RFC3339, `executor` preenchido e `revisor: n/a`; sem parecer independente; R1 de implementação e R1 de revisão começam intactas.

### Caso 3 — `alta` (`antecipado`, convergente)

- **Cenário:** mudança com concorrência, recuperação e integração entre repositórios (no perfil ilustrativo da US #145) ou identidade e contrato de execução (no perfil da US #143).
- **Pré-voo:** `complexidade: alta`, `fluxo: antecipado`.
- **Efeito esperado:** par resolvido por `scripts/selecionar-alias.py` com famílias distintas (sem alterar o contrato JSON); executor entrega `revisao-previa/proposta-desenho.md`; revisor entrega `revisao-previa/parecer-desenho.md` apontando uma premissa frágil e um caminho omitido com `ajustes_na_consolidacao`; coordenador consolida em 1 ciclo em `contrato-comportamento.md` com `inicio`/`fim` em RFC3339, `executor` e `revisor`; R1 começa do zero, sem contar o parecer como revisão de código nem registrar aprovação por SHA.

### Caso 4 — `alta` (`antecipado`, impasse para decisão humana)

- **Cenário:** mudança de migração de formato (no perfil ilustrativo da US #144) em que executor propõe quebrar compatibilidade de um campo legado e o revisor aponta risco real para consumidores antigos sem regra definida na story.
- **Pré-voo:** `complexidade: alta`, `fluxo: antecipado`.
- **Efeito esperado:** parecer sai com veredito `impasse_para_decisao`; respeitando o limite de 1 análise e 1 consolidação, o coordenador **não** abre ciclo 2 de parecer e **não** inicia `implementacao/r1/` para a parte afetada; grava `contrato-comportamento.md` registrando o bloqueio e abre pendência em `<pasta da US>/pendencias/<slug>.md` com opções, impactos e recomendação para decisão da pessoa.
