# Configuração local do coordenador

## Instalação e precedência

Instale `orquestrador` no escopo de projeto, nunca com `--global`. No coordenador, use a raiz local de skills suportada pelo harness (por exemplo `.agents/skills/` ou `.claude/skills/`). A descoberta deve ser confirmada em cada harness.

Copie o exemplo de `assets/` para `config/orquestrador.toml`. Ajuste caminhos, identidades e modelos antes do primeiro uso. Ignore `config/orquestrador.local.toml` no Git; credenciais ficam fora de ambos e entram por referência.

Precedência: escolha explícita atual do usuário → preferência persistente autorizada → arquivo local → arquivo compartilhado, **sempre dentro do contrato de [separação de famílias](#separação-de-famílias-executor-e-revisor)** (uma escolha avulsa não quebra a barreira de família sem decisão explícita de exceção). Mescle tabelas por nome e campos por chave; listas do arquivo local substituem a lista anterior. Registre a resolução. Esta convenção é desta skill, não um recurso do parser TOML.

## Duas tabelas

**Aliases**: cada nome resolve `harness`, `modelo`, `familia` (explícita e obrigatória), `esforco`, `ambiente` e, opcionalmente, `cota_grupo` (quando dois aliases compartilham a mesma cota). O perfil contém capacidades e permissões verificadas, sem prometer que o sandbox as concederá.

**Seleção**: regras associam papel, complexidade e risco a um alias. Use o primeiro seletor compatível, na ordem do arquivo; `*` aceita qualquer valor. Papéis iniciais: planejamento, implementação e revisão. Avalie complexidade por ambiguidade, extensão e dependências; risco por impacto e reversibilidade. Documente a classificação.

Fallback só usa aliases listados, disponíveis e compatíveis com a [separação de famílias](#separação-de-famílias-executor-e-revisor). Se nenhum puder cumprir o contrato, deixe a revisão pendente (liberando capacidade e avançando US independentes) ou reporte bloqueio e peça a escolha que falta. A troca por limite de uso está em [troca por limite](#troca-por-limite). Escalada por ambiguidade ou falhas recorrentes usa a política configurada; não autoriza gasto ou modelo fora das escolhas do usuário.

## Separação de famílias (executor e revisor)

Esta é a regra canônica de seleção por família (orq #139); as demais referências apontam para ela.

- **Família explícita em todo alias.** Todo alias declara `familia` explicitamente no TOML; nunca infira família apenas do cliente (`harness`) ou do esforço (`esforco`). Mapeamento canônico:
  - `Neon` → `gemini`
  - `Sol` e `Astra` → `gpt`
  - `Fable`, `Sonnet` e `Opus` → `claude`
  - `DeepSeek` → `deepseek` (família própria, mesmo sob o mesmo cliente)
  - `GLM` → `glm` (família própria, mesmo sob o mesmo cliente)
  - **Modelo desconhecido ou família ausente/inconsistente não é aceito automaticamente:** o candidato é descartado (e um executor desconhecido bloqueia a validação do par).
- **Ordem padrão de revisão e planejamento.**
  - **Revisão:** padrão **GPT-6.3 Astra Medium** (`revisao-padrao`) e depois **Sol Medium** (`revisao-sol`), seguidos por `revisao-agy` (Neon High, `gemini`), `revisao-fallback` (Opus, `claude`) e `revisao-reserva` (Fable, `claude`, somente se tiver cota independente disponível), sempre filtrando pela família de quem implementou o delta. **Sol e Astra são ambos `gpt` e não formam par.**
  - **Planejamento complexo (`complexidade = "alta"`):** pode usar Fable (`planejamento-complexo`) **temporariamente, sem expiração presumida por data**; o fallback permanente (`planejamento-astra` com Astra High e `planejamento-agy` com Neon XHigh) funciona independentemente da disponibilidade de Fable.
- **Filtragem obrigatória em todos os momentos (todos os executores do delta).** Na **seleção inicial**, na **retomada**, na **correção** (reavaliar também se o executor mudar na r≥2) e na **troca por cota**, a família de **qualquer executor que tocou o delta** fica inelegível para revisar o mesmo delta (`--executor-alias`/`--executor-modelo`/`--executor-familia` repetíveis). Preserve a ordem restante, a disponibilidade e a autorização da onda. **Rejeite par inválido mesmo quando os clientes (`harness`) diferirem** (por exemplo, Claude via `claude-code` e Claude via outro cliente, ou Sol no `codex` e Astra em outro cliente).
- **Conferência do pane antes do envio (escolhido vs observado).** Antes de enviar qualquer prompt ao revisor (r1, r≥2, retomada ou troca), confira o **modelo efetivo do pane**. O contrato diferencia explicitamente `escolhido` e `observado`. Se o pane estiver em modelo desconhecido, degradado ou da mesma família de qualquer executor do delta, registre a divergência e **bloqueie apenas o despacho afetado** (`status: "pane_divergente"`, `bloqueia_apenas_despacho_afetado: true`, sem travar outras US).
- **Rastreabilidade de descartes e escopo da substituição.** Guarde o **motivo de cada descarte** (`mesma_familia_executor`, `cota_esgotada`, `cota_compartilhada_esgotada`, `nao_autorizado_onda`, `modelo_desconhecido`, etc.) e o **próximo instante conhecido para reavaliar a cota** (`reavaliar_em`). **Não transporte uma substituição indefinidamente para outras US:** cada US nova reavalia a cadeia desde o início, pulando candidatos só enquanto a janela de cota esgotada estiver ativa. **Não reinicie o revisor ativo apenas porque a cota do padrão voltou.**
- **Sem família distinta disponível.** Se nenhum candidato de família distinta estiver disponível, **deixe a revisão pendente**, **libere capacidade** (não segure slot ocioso) e **avance US independentes** na onda. Uma exceção de mesma família exige **decisão explícita** da pessoa (pendência pelo arquivo), vale só para aquela US e não se propaga.
- **Conflito entre escolha avulsa e contrato aprovado.** Escolha explícita/avulsa tem precedência sobre o alias padrão **somente dentro do contrato de separação de famílias**. Se a pessoa escolhe apenas um papel (ex.: executor Neon), o outro papel filtra aquela família automaticamente. Se uma escolha avulsa formar par da mesma família com quem implementou o delta (ou pedir modelo desconhecido), **o contrato aprovado prevalece**: recuse o par inválido e abra pendência/peça decisão explícita de exceção, mostrando a família em conflito e as alternativas válidas.
- **Contrato JSON versionado (ponto único de resolução, orq #141).** Use [`scripts/selecionar-alias.py`](../scripts/selecionar-alias.py) como único ponto de resolução de configuração (evitando duplicar a lógica de seleção em Go). Ele emite (e grava atomicamente via `--saida <arquivo>`) um artefato JSON versionado (`versao_contrato`, `politica`, `hash_politica` SHA-256 apenas da política não sensível, `escopo_autorizacao`, `onda`, `projeto`, `us`, `papel`, `rodada`, `base`, `sha`, `executor_familias`, `escolhido`, `observado`, `descartes`, `proximo_reavaliar_em`) e valida contratos existentes com `--validar-contrato <arquivo>` (detectando campo ausente, política desconhecida/alterada, divergência de pane e alteração de SHA). **Nunca transporte prompts, credenciais, caminhos pessoais ou conteúdo de arquivos de permissão no contrato.**

## Alias agy

Alias com `harness = "agy"` ([perfil](harnesses/agy.md)) leva o **id completo** do modelo em `modelo`, como `agy models` o lista (ex. `gemini-4-neon-high`), `familia = "gemini"` e `esforco` **vazio**: o esforço já faz parte do id, e o lançamento passa só `--model <id>`, sem `--effort`. Esforço preenchido num alias `agy` é erro de configuração. Origem: planejamento do épico orq #105, 2026-11-21. Nas cadeias de `[[selecao]]`, o `agy` entra na implementação (`implementacao-padrao` → `implementacao-agy`), na revisão após os candidatos `gpt` (`revisao-padrao` Astra Medium → `revisao-sol` Sol Medium → `revisao-agy` Neon High → `revisao-fallback` Opus → `revisao-reserva` Fable, sempre respeitando [separação de famílias](#separação-de-famílias-executor-e-revisor)) e no planejamento como fallback permanente depois de `planejamento-astra` (`planejamento-complexo` [Fable, temporário] / `planejamento-padrao` → `planejamento-astra` → `planejamento-agy`). Segue valendo como alias avulso dentro do contrato de famílias. Cada troca para o `agy` leva o [modo e as aprovações do perfil](harnesses/agy.md#lançamento), que o coordenador dá no pane.

## Troca por limite

Vale para o worker atual de qualquer papel que tenha `fallback` no seletor (o `fallback` pode listar qualquer alias, inclusive `agy`) e para qualquer harness, **sempre aplicando a [separação de famílias](#separação-de-famílias-executor-e-revisor)** na revisão. Origem: decisões do Cedric em 2026-11-12 (orq #53), depois que, em 2026-10-18, o coordenador esperou a cota renovar com o revisor Codex parado, e orq #139 (eliminação de candidatos da família do executor também no fallback).

- **Sinal.** O worker parou (sem relatório, `idle`/`done` ou parado no meio) e o pane mostra a mensagem de limite do harness; as conhecidas estão em [Codex](harnesses/codex.md#limite-de-uso), [Claude Code](harnesses/claude-code.md#limite-de-uso) e [agy](harnesses/agy.md#limite-de-uso) (o texto da mensagem do `agy` segue desconhecido: nenhum limite apareceu no ensaio da orq #108). O menu "Approaching rate limits / Switch to gpt-6-luna?" **não** é sinal: o alerta já aparece com metade da cota, e o coordenador o fecha com Esc (nunca Enter) e segue no modelo padrão. A porcentagem de cota no rodapé nunca entra na decisão.
- **Troca imediata, sem perguntar (respeitando família e cota).** O coordenador não agenda espera pela renovação. Percorre o `fallback` do seletor daquele papel eliminando candidatos da mesma família de quem implementou o delta e candidatos sem cota independente disponível, guarda o motivo de cada descarte e o próximo instante conhecido para reavaliar a cota (`reavaliar_em`), e avisa o usuário (alias, modelo, família, motivo e rodada). Se o alternativo também parar por limite, vai para o próximo elegível; sem família distinta disponível, deixa a revisão pendente, libera capacidade e avança US independentes (exceção exige decisão explícita).
- **Até o fim da story, sem propagar para outras US.** O alternativo fica com a story, rodadas seguintes inclusas, no mesmo pane, **enquanto continuar elegível**: não reinicie o revisor ativo apenas porque a cota do padrão voltou, mas reavalie a família se o executor mudar na correção (r≥2). Em novas US, reavalie a cadeia desde o início respeitando `reavaliar_em` — não transporte a substituição indefinidamente para outras US.
- **Como trocar.** O `harness` da configuração não é o `--kind` do Herdr: converta (`claude-code` → `claude`, `codex` → `codex`, `agy` → `agy`; os demais valores aceitos estão em `herdr agent start --help`). Encerre o harness atual (`/quit` no Codex), espere o prompt do shell do pane e confira que o `GLAB_CONFIG_DIR` do papel segue ali (`glab api user | jq -r .username` responde o usuário do papel; o pane o recebeu por `--env` no [despacho](despacho.md#inicialização) e o mantém). Então rode, por exemplo na troca Codex → Claude Code, com o nome do agente e o pane que já existem:

  ```bash
  herdr agent start tg-53_revisor --kind claude --pane wA:p3N -- --model claude-fable-5-2 --effort medium
  ```

  Modelo e esforço vêm do alias de fallback. O prompt avisa a troca de harness, diz que o trabalho parcial do anterior é pista e não evidência, e manda reconferir as discussões que ele já tenha resolvido na MR.
- **Registro.** O relatório do worker e o aviso ao usuário trazem alias, modelo, motivo e rodada. Na Central, a troca para o alternativo grava o modelo novo: `orq us status <ref> <plan|exec|rev> --pane <p> --papel <papel> --rodada <n> --modelo <id> [--esforco <nível>]` (exige o `orq` com a orq #81). Detalhe em [central](central.md).

## Autonomia e transições automáticas

A autorização permanente vive em `[autonomia]`, não na memória de um harness: o Codex coordenador não lê a memória do Claude.

- `modo_autonomo = true`: o coordenador conduz executor → revisão → correções e volta ao usuário só em bloqueio ou término.
- `transicoes_automaticas`: transições derivadas de evento comprovado, que o coordenador executa sem perguntar ([valores](#transicoes_automaticas)).
- `merge_automatico`: branches de destino em que o coordenador mescla a MR sem perguntar ([condições](#merge_automatico)).
- `acoes_automaticas`: ações repetidas que o coordenador faz sem perguntar ([valores](#acoes_automaticas)).

Esta seção é o único lugar da regra; as outras páginas apontam para ela. `[projetos.<chave>.autonomia]` sobrescreve a global por chave; lista do projeto substitui a global. Chave ausente vale como lista vazia: o que não está listado segue como pergunta concreta. Aceite funcional, hotspot do Sonar, tag, publicação, deploy e qualquer escrita ou leitura automática de produção não entram aqui.

Origem: decisão do Cedric em 2026-10-17 (orq #14). Numa pesquisa no ai-memory da Vault, de 2026-09-30 a 2026-10-17, ele autorizou as mesmas ações sessão após sessão: `Ready for test` depois do merge (6 ou mais vezes), fechar panes e worktree (8 ou mais), `Done` depois do teste (12 ou mais), tirar o Draft (5 ou mais), resolver conflito (2) e despachar com o par padrão (várias).

### Fluxo de status por tipo de projeto

O tipo vem de `branch_base` no [cadastro do projeto](#cadastro-de-projetos-e-ambiente).

| | Projeto com `develop` | Projeto com `branch_base = main` |
|---|---|---|
| Merge da MR | automático na `develop`, se `merge_automatico` a lista ([condições](#merge_automatico)) | humano |
| Depois do merge | `Ready for test`, quando a cadeia de entrega mostra o ambiente de teste rodando a versão | o mesmo |
| A pessoa diz que testou | `Waiting for deployment` | `Done` |
| Commit da US chega à `main` | `Done` (a release `develop` → `main`, que continua humana) | não se aplica |

Hoje têm `branch_base = main` `argocd-apps`, `infraestrutura`, `taiga-cli`, `pulumi-proxmox-vms`, `orq` e `skills`; a fonte é o cadastro, não esta lista. `Done:config` segue como estava. Critérios de cada status, registro de teste e cadeia de entrega são os da `basis-ci-gitlab`; a configuração só diz quais transições o coordenador faz sem perguntar. Projeto com `develop` e board sem o status opcional `Waiting for deployment`: o "testei" não move a story, mas o registro de teste é gravado do mesmo jeito, para o `Done` que vem com o commit na `main`. Projeto `branch_base = main`: o "testei" leva a `Done`, com ou sem o status opcional. A única exceção a "critérios da `basis-ci-gitlab`" é o `Done:main` ([abaixo](#transicoes_automaticas)).

### `transicoes_automaticas`

| Valor | Evento comprovado | Transição |
|---|---|---|
| `"Ready for test"` | MR mesclada e o ambiente de teste (staging, ou o declarado pelo projeto) roda a versão do merge, pela cadeia de entrega | `Ready for test` |
| `"Waiting for deployment:testado"` | projeto com `develop`; a pessoa diz que testou a US, que está em `Ready for test` | `Waiting for deployment` |
| `"Done:main"` | projeto com `develop`; o commit do merge da US é ancestral da `main` (`git merge-base --is-ancestor <sha do merge> origin/main`) | `Done` |
| `"Done:testado-main"` | projeto com `branch_base = main`; a pessoa diz que testou a US, que está em `Ready for test` | `Done` |
| `"Done:config"` | story com a tag `config`, MR mesclada e a primeira pipeline da branch base verde | `Done` |

"Testei a US 14" é o evento. Confira que a US existe, está em `Ready for test` e é do projeto certo; grave o registro de teste como a `basis-ci-gitlab` manda, com a frase e a data como evidência, e então mova, sem perguntar. Frase ambígua ("acho que está bom", "testei parte") não é evento: pergunte. Em `Done:main` o evento é o commit na `main`, não o deploy. Quando `Done:main` está em `transicoes_automaticas`, ele **substitui** o critério de produção do `Done` (a cadeia até os pods, que a `basis-ci-gitlab` pede), por decisão de 2026-10-17. O registro de teste continua exigido: no fluxo develop ele foi gravado na passagem para `Waiting for deployment`, e se faltar, o `Done` não sai. Com `Done:main`, o `Done` não comprova produção rodando a versão, e a auditoria não reabre a story por isso (promote em andamento incluso). Sem o valor na lista, vale o `Done` comum, com a cadeia completa. Esta é a regra canônica; as outras páginas só remetem a ela. Valor fora da lista é pergunta concreta ("posso mover a TG-xx para X?").

### `merge_automatico`

Lista de branches de destino; hoje só `["develop"]`. O coordenador mescla a MR cujo destino está na lista, sem perguntar, quando **todas** as condições valem **no head atual**, lidas na hora e não herdadas de leitura anterior:

1. revisão independente aprovada nesse SHA ([revisão](revisao.md)), gravado em `--aprovado`. Story `config` não tem revisão e, por isso, o merge dela segue humano;
2. pipeline verde nesse SHA: `head_pipeline.sha` igual ao `sha` da MR e `check-quality` terminado ([ciclo da MR](../../basis-ci-gitlab/references/ciclo-da-mr.md#2-vincular-a-pipeline-ao-sha-revisado));
3. quality gate do Sonar OK nesse SHA, quando o projeto usa Sonar. Gate reprovado, ausente, em andamento ou não conferido é recusa: pipeline verde sem análise não prova o gate ([Sonar](../../basis-ci-gitlab/references/sonar-analise-e-quality-gate.md));
4. sem Draft;
5. sem discussão bloqueante: `blocking_discussions_resolved` verdadeiro e nenhuma discussão resolvível aberta, a de evidência do executor inclusa ([revisão](revisao.md));
6. sem conflito e não atrás da base: `has_conflicts` falso, `detailed_merge_status` que permita mesclar e `diverged_commits_count` zero (`glab mr view <mr> --output json`). Estar mesclável não basta: MR atrás da base não tem CI na base nova.

O `publish-develop` de um merge anterior ainda rodando não é condição: com o ci-templates em `v1.23.0` ou mais recente na `develop` (e sem `DAGGER_MODULE` próprio anterior ao orchestrator `3.23.0`), o bump é reaplicado sobre o head remoto e o merge não espera por ele. Com `ref` anterior, espere o commit de bump antes de mesclar ([basis-ci-gitlab](../../basis-ci-gitlab/SKILL.md#merge-durante-o-publish-develop)).

<a id="atras-da-base"></a>**Atrás da base, o merge espera a vez.** MR atrás da base (`diverged_commits_count` maior que zero), com ou sem conflito, não é mesclada automaticamente: a base entra antes, o head muda e as condições 1 a 3 voltam a valer no head novo, com os mesmos qualificadores acima (projeto sem Sonar, story `config`). Esta é a regra canônica; as outras páginas só remetem a ela.

- **Só a próxima da fila traz a base.** A fila é, por branch de destino, a ordem da onda ou do despacho; a próxima é a **primeira MR, nessa ordem, que cumpre todas as demais condições** (de 1 a 5; a 6 fica de fora, porque é a que a base resolve, e o Draft de MR de série empilhada não conta, porque sai depois da base). MR que não cumpre (pipeline vermelha, achado aberto, pendência, story `config`) não segura as que cumprem e fica para quando cumprir; MR que depende de outra na onda espera por ela. As outras esperam a vez, sem rebase antecipado. Em conflito, trata-se o conflito quando chegar a vez. A MR que trouxe a base **mantém a vez** enquanto aguarda as condições 1 a 3 no head novo, e só a libera ao ser mesclada ou ao falhar de verdade (pipeline vermelha, achado no delta, gate reprovado): há uma MR por vez.
- **Quem traz:** com `"rebase-conflito"` em `acoes_automaticas`, o executor ([ação](#acoes_automaticas)); sem a ação, a pergunta é concreta, e, autorizada a base, o merge automático segue valendo no head novo.
- **Antes da r1** (exceção às condições acima, que ainda não valem): se a MR já está atrás ao lançar o revisor ([revisão](revisao.md)), a base entra antes dele, para não pagar a r1 e depois um delta.
- **Parada:** depois de **3 voltas** sem mesclar porque a base andou de novo, vira pergunta concreta à pessoa.
- **Fora:** MR de release (`develop` → `main`) e merge fora da lista, que seguem humanos.

Faltou uma, não mescle e diga qual. Gate reprovado volta ao executor como correção, pelo ciclo normal de revisão; gate não conferido, leia-o você, no SHA do head, e só peça a pessoa se não houver acesso ao Sonar. Mescle atando ao SHA conferido, para o GitLab recusar se houve push entre a leitura e o merge:

```bash
glab mr merge <mr> --sha <sha conferido> --squash --remove-source-branch --yes
```

Confira `state: merged` depois e siga o pós-merge ([auditoria](conclusao-e-limpeza.md#auditoria-proativa)). Merge em `main`, `staging` ou qualquer branch fora da lista continua humano, inclusive o da release `develop` → `main` e inclusive numa onda autorizada a ir "até o merge" ([ondas](ondas.md#o-contrato)). Projeto `branch_base = main` não tem MR para a `develop`: o merge segue humano.

### `acoes_automaticas`

| Valor | O coordenador faz, sem perguntar |
|---|---|
| `"limpeza"` | Fechar panes do executor e do revisor e remover worktree, branches e pastas em `~/tmp` e `/tmp` da US depois do merge; reabrir pane e worktree para corrigir depois do teste ([limpeza](conclusao-e-limpeza.md#limpeza-depois-do-merge)). |
| `"tirar-draft"` | Tirar o Draft da MR (`glab mr update <mr> --ready`) com a revisão aprovada no head e o CI verde nesse head, e só se não houver pré-condição pendente (`Mesclar depois de …` na descrição) ([revisão](revisao.md)). |
| `"rebase-conflito"` | MR atrás da base, com ou sem conflito: o executor traz a base pelo caminho da `basis-ci-gitlab` (servidor, merge ou rebase) e o revisor confirma o delta ([revisão](revisao.md#conflito)). Quando e em que ordem: [atrás da base](#atras-da-base). Story `config` não tem revisão. |
| `"par-padrao"` | "Despacha" sem executor e revisor indicados usa `implementacao-padrao` e `revisao-padrao` ([despacho](despacho.md#par-padrão)). |

Cada ação cobre só o que a linha diz. `limpeza` não apaga o que o `orq limpar` recusa; `tirar-draft` não substitui a aprovação nem vale para MR com pré-condição pendente; `rebase-conflito` não vale para a MR de release.

## Status na sidebar do Herdr

Passo de instalação, feito pelo usuário no `config.toml` do Herdr (`herdr --default-config` mostra o padrão). O coordenador não altera essa configuração. Com a [Central](central.md), `orq plugin configurar` acrescenta as linhas `$orq` e `$orq_mrs`, que o daemon publica, e o resto desta seção não se aplica; as linhas manuais que já existirem ficam, vazias depois da [migração](central.md#com-ou-sem-central), e removê-las é opcional. Sem ela, acrescente uma linha com os tokens manuais às linhas existentes:

```toml
[ui.sidebar.agents]
rows = [["state_icon", "machine", "workspace", "tab"], ["agent"], ["$story", "$fase"]]

[ui.sidebar.spaces]
rows = [["state_icon", "workspace"], ["branch", "git_status"], ["$mrs_prontas"]]
```

Se houver `[ui.sidebar.agents.rows_by_agent]`, a linha entra também em cada agente listado, porque essas linhas substituem `rows`. Com a linha a mais, o limite padrão de 36 colunas corta o texto: suba `sidebar_max_width` (e, se quiser, `sidebar_width`) em `[ui]`; a borda da sidebar se arrasta com o mouse até esse limite. Depois, `herdr server reload-config`. A renderização dos tokens próprios ainda não foi testada ao vivo. O que o coordenador publica está em [acompanhamento](acompanhamento.md#status-na-sidebar).

## Identidade no GitLab

Cada papel pode ter um usuário próprio no GitLab, para que MR, comentários de evidência, achados e respostas mostrem quem é executor e quem é revisor. `[identidades.<papel>]` aponta `glab_config_dir` para um diretório com o `config.yml` do `glab` daquele usuário; o pane do worker recebe `GLAB_CONFIG_DIR` com esse caminho absoluto ([despacho](despacho.md#inicialização)). O token vive só nesse `config.yml` (`600`), e o orquestrador passa o caminho, nunca o valor — `GITLAB_TOKEN` no `--env` deixaria o segredo no comando, no transcript e no estado do Herdr.

A identidade cobre o `glab`. Commit e push continuam com o `git` do usuário: autor e evento de push são dele. Papel sem entrada, como planejamento, usa o `glab` do usuário.

## Cadastro de projetos e ambiente

Cada projeto registra caminho, board Taiga, branch base, instruções de entrega e referência da identidade ai-memory. O board tem `taiga_project_id` e `taiga_slug`: a CLI `taiga` recebe o slug (`--project <slug>`), e o slug é o projeto das US na [Central](central.md), que o daemon repassa à `taiga`. Sem `taiga_slug`, leia-o do Taiga pelo id e peça ao usuário para gravá-lo na configuração; não o deduza da chave do projeto, que pode diferir. Leia `workspace`/`project` da configuração real; o cadastro não substitui a resolução de `repo-root`. Repositórios GitHub/main não herdam automaticamente comandos GitLab/develop: explicite adaptações autorizadas do projeto.

**Responsável padrão das US.** `taiga_responsavel_padrao` (username do Taiga) em `[coordenador]` é o dono das US que o coordenador cria; `[projetos.<chave>].taiga_responsavel_padrao` o sobrescreve naquele board. Precedência: pedido explícito da pessoa → chave do projeto → chave de `[coordenador]`. Sem nenhuma das duas, pergunte uma vez e peça para gravá-la; não crie a US sem dono nem use o usuário da integração. Uso: [despacho](despacho.md#criar-a-us-com-dono).

Antes do despacho confira CLI, autenticação, papel de revisão, diretórios graváveis, permissões de limpeza e recursos. Use limites globais de executores/revisores e de builds pesados; teste memória/disco disponíveis. Os números do exemplo são conservadores e precisam ser ajustados ao ambiente.

Diretório de artefatos: `<raiz>/<chave-projeto>/TG-<ref>/<papel>/r<rodada>/`. A chave deve ser única no cadastro, inclusive entre boards e workspaces. Pane recebe rótulo, nome de agente ([nomes dos panes](despacho.md#nomes-dos-panes)) e ID retornado pelo Herdr; ref isolada não identifica uma missão.
