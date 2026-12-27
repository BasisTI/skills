# Ondas e despacho

## Início guiado

`/orquestrador init` é **somente leitura** até a pessoa autorizar a onda:

1. **Projeto:** liste `[projetos.*]` (`chave`, `taiga_slug`, `branch_base`); aceite número ou substring. Consulte Taiga só do escolhido.
2. **Épico (opcional):** `taiga epic list --project <slug> --closed=false --output json` com `<prontas>/<total>` (`New`/`Ready` exatos, fora de onda aberta em `orq snapshot`). Ofereça *planejar algo novo* ([planejamento.md](planejamento.md)) ou *seguir sem épico*. Não ligue Epics sem permissão.
3. **Prontidão:** confira `taiga story get` e pendências no `orq snapshot` (resultado, critérios, dependências, sem decisão aberta). Se faltar clareza, abra o planejador; senão, siga para criar a onda. Reporte falhas sem contornar auth.

## Contrato da onda e US similares

- **US similares (obrigatório em boards Taiga):** antes de `orq onda criar`, liste `taiga story list --project <slug> --closed=false --output json` em `New`/`Ready` fora de onda aberta, da lista dada e do épico. Mostre até ~10 candidatas (número, título, resumo, motivo) ou `"nenhuma US parecida entre as N olhadas"`. Inclusão depende da pessoa; vincule ao épico com `taiga epic link <epic> <story> --project <slug>` (sem `--replace`) e releia (`taiga epic get`).
- **Criar/adicionar:** `orq onda criar "<título>" --nome <onda> --us <refs> --ate mr-pronta|plano|merge --ordem estrita|livre [--depende a:b]`; acrescente com `orq onda adicionar <id> <ref>… [--apos <ref>]` e confira (`orq onda ver <id>`).
- **Epics:** cheque `is_epics_activated` (`taiga api GET projects/<id>`); peça permissão antes de `PATCH` (sem `--auto-version`) e releia.
- **Grafo e limites:** empilhar no mesmo código exige autorização; dependência de conteúdo aguarda aprovação; Flyway sequencial reserva ordem de merge. Respeite `max_executores`, `max_revisores`, `max_builds_pesados` e `min_memoria_disponivel_gib` do TOML; **sem `flock` por padrão** (só se a story medir tempo de build).

## Despacho, worktree e recursos

- **Dono:** crie US com `--owner-assignee <taiga_responsavel_padrao>`; preencha `assigned_to` vazio via `taiga story update` sem sobrescrever dono existente.
- **Par e worktree:** resolva via `scripts/selecionar-alias.py` (`"par-padrao"` dispensa pergunta). Crie worktree via `wt` (cwd explícito); para Codex, rode `scripts/codex-confiar-hooks.sh <worktree>`. Grave `orq recursos gravar <ref> --repo <checkout> (--worktree <wt> --branch <br> | --worktree-revisao <wt> [--branch <br>]) --pane <agente>…` (sem `..`/symlinks).
- **`TMPDIR` e Docker:** `--env TMPDIR=/tmp/orq/<projeto>/TG-<ref>`. Docker leva `orq.us=<projeto>/<ref>` e `orq.onda=<id>` (`docker compose -p orq-<projeto>-<ref>`). Nunca desligue Ryuk.

## Layout Herdr e nomes

Workers nascem em `$HERDR_WORKSPACE_ID` na tab `<onda>-workers` (`--no-focus`, `--env GLAB_CONFIG_DIR=<dir>`, `--env TMPDIR=<dir>`, `--env AI_MEMORY_SESSION_ORIGIN=automation`, `--env AI_MEMORY_AUTO_HANDOFF=off` — omita os 2 últimos no planejador). Valide `glab api user | jq -r .username`. `orq` renomeia o coordenador; workers usam rótulo `TG-<ref>_<Papel>` e agente `tg-<ref>_<papel>`. Lance via `scripts/herdr-workers.sh start|prompt` (uma vez; timeout + `working` = entregue). Nunca instrua "deixe em Draft" para MR pronta.

## Shell dos workers e fatos de ambiente

Bash dos workers é **zsh**: chame `git`, `glab`, `gh`, `herdr`, `orq`, `taiga` e scripts literalmente — sem variável na frente, `$(…)`, crases ou heredoc grande (`Write` + `glab api … -F body=@<arquivo>`). Aspas em `*`, `[`, `?`; evite `status=`; `rm` literal; sem `sleep` em primeiro plano, `pkill` ou `pgrep -f`. Só afirme destino de escrita após conferir no overlay/manifest/values; não confirmado = trate como produção.
