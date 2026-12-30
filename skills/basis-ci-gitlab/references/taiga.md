# O Taiga pela CLI `taiga`

O acesso aos boards do Taiga é feito pela CLI `taiga` (skill `taiga-cli`). O uso principal no
fluxo é **ler a user story antes de nomear a branch e escrever o commit**.

Comandos essenciais (detalhes e recuperação de escrita incerta em `taiga-cli`):

| Para | Comando |
|---|---|
| Descobrir projeto / status do board | `taiga project get --project <slug>` / `taiga api GET projects` |
| Ler a story que vai virar branch | `taiga story get <ref> --project <slug>` |
| Listar stories abertas | `taiga story list --project <slug> --closed=false` |
| Criar ou atualizar story | `taiga story create` / `taiga story update <ref> ...` |
| Comentar na story | `taiga story comment <ref> --body "..."` |
| Preparar board (status e campos) | `taiga project plan|apply` ou `scripts/configurar-taiga-projeto.sh` |
| Conferir sessão/autenticação | `taiga auth status --diagnose` |

Se a CLI falhar por autenticação, pare e peça à pessoa rodar `taiga auth refresh` ou
`taiga auth login`. Nunca invente id de story nem de projeto.

## Estados da User Story

### Nomes vêm do board

Cada projeto define seus status (`us_statuses` do projeto). Use exatamente o `name` e o `id`
que estão no board — o Ponto (id 35), por exemplo, grafa `In progress` e `Ready for test`.

### Onde ficam os registros

Dois momentos da story deixam rastro verificável em **campos customizados da User Story**:

| Campo customizado | Tipo | Quem grava |
|---|---|---|
| `Início da implementação` | data | executor, ao começar |
| `Executor` | texto (agente + modelo, ou pessoa) | executor, ao começar |
| `Worktree` | texto (branch e caminho) | executor, ao começar |
| `Testado em staging` | sim/não | quem testou (ou quem orquestra, a pedido explícito) |
| `Testado por` | texto | quem testou |
| `Data do teste` | data | quem testou |

Bloqueio usa `is_blocked` + `blocked_note` na própria story. O registro de início acrescenta o
executor em `assigned_users` (mantendo o dono atual — use `--add-assignee`, sem sobrescrever
`assigned_to`).

A mudança de status acompanha o registro, mas **o status não substitui o registro**. Quando uma
story é reaberta depois de uma entrega, quem reabre volta `Testado em staging` para "não".

### Gravar e ler campos customizados / bloqueio

Use os subcomandos nativos da CLI `taiga`: `taiga story field` para campos customizados e
`taiga story update` (`--add-assignee`, `--block`, `--unblock`) para responsáveis e bloqueio.
Reserve `taiga api` como fallback quando precisar operar direto no endpoint REST (nesse caso,
leia o `version` antes de gravar e envie o dicionário inteiro em `custom-attributes-values`).

- **Confira relendo depois** (`taiga story get <ref>`).
- **Projeto sem os campos definidos:** reporte e pergunte antes de criar com
  `scripts/configurar-taiga-projeto.sh <project_id>` (exige `admin_project_values`; rode sem
  `--apply` primeiro para mostrar o plano).

### Critérios de transição (quando mover)

| Para | Quando |
|---|---|
| `New` | Ideia registrada; especificação ainda aberta |
| `Ready` | Especificação fechada com critérios de aceite |
| `In progress` | Registro de início feito. Permanece aqui durante execução, revisão e correção ([`ciclo-da-mr.md`](ciclo-da-mr.md), [`revisao-da-mr.md`](revisao-da-mr.md)) até staging rodar a versão |
| `Ready for test` | Staging roda a versão (`publish-develop` + ArgoCD + pods — [`cadeia-de-entrega.md`](cadeia-de-entrega.md)) |
| `Waiting for deployment` *(opcional)* | Staging roda a versão **e** registro de teste presente; produção ainda não roda a versão |
| `Done` | Registro de teste presente **e** produção roda a versão (exceção: `Done:main` em `[autonomia]` do coordenador troca produção pelo commit na `main`, mantendo registro de teste) |

"A versão" é sempre a da MR `TG-xx` mais recente.

**Projeto sem staging:** o `AGENTS.md` declara `Staging: não há` (ou qual ambiente faz papel de
staging). Sem staging, `Ready for test` usa o critério de produção e `Done` exige o registro de
teste. Se a linha `Staging` faltar no `AGENTS.md`, pergunte.

**Sem `Waiting for deployment`:** o fluxo cai nos status existentes (`In progress` → `Ready for test` → `Done`).

**`Done`, fechado e arquivado são distintos:** `Done` pode ter `is_closed: true` por configuração
do board; arquivar a story é sempre sob pedido explícito.

### Mudança de configuração (tag `config`)

Mudança **sem efeito no comportamento da aplicação** (versão de template CI/orchestrator,
`ci/pipeline.toml`, skills, `AGENTS.md`, documentação, `.worktreeinclude`). Código da
aplicação (inclusive `@Configuration`), valores em `application*.yml` empacotados ou
dependências no `pom.xml` **não** são `config`.

| Etapa | Com a tag `config` |
|---|---|
| Worktree, branch `TG-xx`, MR com squash para `develop`, registro de início, ciclo da MR | Igual |
| Revisão `qa-adversarial`, `Ready for test`, `Waiting for deployment`, registro de teste | Não se aplicam |
| `Done` | MR mergeada **e** primeira pipeline de `develop` com o merge verde |

### Revisão global (tag `review`)

Revisão `qa-adversarial` sobre código **já mergeado** (sem branch de escrita nem MR). O revisor
usa worktree detached no SHA revisado (`git worktree add --detach ../<repo>.TG-xx <sha>`) e
publica o relatório num comentário da story (`taiga story comment <ref> --body ...`).

| Status | Critério |
|---|---|
| `Ready` | Escopo da revisão definido na descrição |
| `In progress` | Registro de início |
| `Ready for test` | Relatório publicado na story; aguarda triagem humana |
| `Done` | Triagem concluída com destino registrado para cada achado (story criada, agrupado ou descartado com motivo) |

### Regras de auditoria (conferir status)

- **Precedência:** avalie do mais avançado ao menos (`Done` → `Waiting for deployment` →
  `Ready for test` → `In progress` → `Ready` → `New`).
- Stories com tag `config` ou `review` seguem suas tabelas acima; stories arquivadas ficam fora
  da auditoria de transição.
- `Ready` exige ausência de registro de início e de MR `TG-xx`. Registro de início sem commits
  já é `In progress`. Worktree sozinho não conta como início.
- Sem MR `TG-xx` própria, busque MRs que citem `TG-xx` ou `#xx` (`glab mr list --search ...`) e
  reporte "entregue por TG-yy, a confirmar".
- **Auditoria reporta, não move sozinha:** informe status atual, esperado e evidências.

### Atualizar o status

```sh
taiga story update <ref> --project <slug> --status "Ready for test" --dry-run
taiga story update <ref> --project <slug> --status "Ready for test"
taiga story get <ref> --project <slug>
```

Confirme transições no board compartilhado com quem pediu, exceto quando pré-autorizadas por
pacote/configuração do orquestrador (`In progress` ao iniciar, bloqueio/desbloqueio, `Ready for
test` com staging rodando a versão, `Done` de story `config` com pipeline verde, e transições
declaradas em `[autonomia]` do `config/orquestrador.toml`).

## Resolver o id/slug do projeto

Resolva pela CLI/API e registre na tabela de identidade do `AGENTS.md` — nomes de repositório e
slugs do Taiga divergem com frequência (`triagem.ai` → `triagemai`, `contavinculada` →
`conta-vinculada`, `ponto` → `sistema-de-ponto`, `kaizenstat` → `kaizenstats`, `infra` → `infra-2025`).

## O uso no fluxo

```
1. taiga story get <ref>             → título, descrição, critérios, is_blocked
2. worktree + branch TG-<ref>        → worktree.md
3. a story pode começar?             → abaixo; se não, bloqueio e para; bloqueada, desbloqueio
4. registro de início                → campos customizados + assigned_users + In progress
5. commits "<Verbo> ... - TG-<ref>"
6. MR e ciclo até a devolução        → ciclo-da-mr.md
7. revisão por outro agente          → revisao-da-mr.md
```

### A story pode começar?

Confirme duas condições antes do registro de início:

- **Especificação fechada:** critérios de aceite presentes na descrição.
- **Dependências já na `develop`:** confira em `origin/develop` o código que a story consome.
  Se existir apenas na branch/MR aberta de outra story, bloqueie a story com a causa (sem
  registro de início) e reporte interrompida. Empilhar branch exige decisão de quem pediu.

### Retomar story bloqueada

Quem retoma confere na fonte se a causa do `blocked_note` se resolveu. Se resolveu, desbloqueie
(`is_blocked: false`, `blocked_note: ""`), releia a story, atualize a branch a partir de
`origin/develop` e siga sem duplicar registro de início. Se não resolveu, mantenha bloqueada.

## Escrita em board compartilhado

Antes de criar ou alterar stories sem pré-autorização do orquestrador, confirme projeto e
ausência de duplicata. Exclusão definitiva de story/task/epic nunca é feita pelo agente — use
fechamento/arquivamento reversível quando solicitado.
