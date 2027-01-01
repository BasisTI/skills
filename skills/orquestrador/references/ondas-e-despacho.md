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
- **Par e worktree:** resolva via `orq alias selecionar` (`"par-padrao"` dispensa pergunta). Crie worktree via `wt` (cwd explícito); para Codex, rode `scripts/codex-confiar-hooks.sh <worktree>`. Grave `orq recursos gravar <ref> --repo <checkout> (--worktree <wt> --branch <br> | --worktree-revisao <wt> [--branch <br>]) --pane <agente>…` (sem `..`/symlinks).
- **Despacho determinístico:** prefira `orq despacho plano <ref>` (leitura) + `orq despacho executar <ref>` (worktree, recursos, spawn no `herdr` TUI ou headless no `herdr-core`/`hc`, conferência de modelo e envio único). No fluxo por passos com reserva, vincule e transite atomicamente com `orq reserva renovar <id> --geracao <n> --pane <worker_id> --status plan|exec|rev --papel <p> --rodada <n> --modelo <id> [--esforco <e>]`, persistindo modelo e esforço direto na US.
- **`TMPDIR` e Docker:** `--env TMPDIR=/tmp/orq/<projeto>/TG-<ref>`. Docker leva `orq.us=<projeto>/<ref>` e `orq.onda=<id>` (`docker compose -p orq-<projeto>-<ref>`). Nunca desligue Ryuk.

## Runtime e ciclo de workers (`orq worker`)

Opere workers sempre via `orq worker *` (JSON em 1 linha em `stdout`, códigos `0..6`; rode `orq worker <subcmd> --help` para todas as flags). O `orq` abstrai `herdr` TUI e `hc`/`herdr-app` resolvendo o backend pela precedência: `--backend <herdr|hc>` > `ORQ_BACKEND` > `HC_TERMINAL_ID` (`hc`) / `HERDR_ENV=1` (`herdr`) > registro ativo na Central (com fallback em `sumiu`, `backend_origem: "central:fallback"`) > `[ambientes.<nome>].runtime` no TOML; sem resolução, falha fechada (`backend_indefinido`, saída `2`).

- **Abrir:** `orq worker abrir tg-<ref>_<papel> --harness <claude|codex|agy> --modelo <id> [--esforco <e>] --papel <p> --us TG-<ref> --rodada <n> --alias <a> --onda <id> --cwd <worktree> --rotulo TG-<ref>_<Papel> --tab <onda>-workers --env GLAB_CONFIG_DIR=<dir> --env TMPDIR=<dir> --env AI_MEMORY_SESSION_ORIGIN=automation --env AI_MEMORY_AUTO_HANDOFF=off -- <args...>` (omita os 2 últimos `--env` no planejador). Guardas embutidas: `agy` rejeita `--settings`/`--dangerously-skip-permissions`; `codex` exige `--no-daemon`.
- **Layout visual:** no `herdr` TUI cria pane `--no-focus`; no `hc`/`herdr-core` lança terminal headless com labels `orq.*` e aplica layout no `herdr-app` em *best-effort* (degrada graciosamente com `dados.layout_aplicado: false` se a GUI estiver ausente; só falha com `--exigir-layout`).
- **Enviar:** `orq worker enviar <nome> --arquivo <pacote> [--timeout <dur>]` (ou `<texto>`). Recusa `blocked` (saída `4`); nunca reenvie em timeout (`entregue_timeout` com `working` = entregue; `nao_confirmado`, saída `5`, exige `orq worker ler` antes de decidir).
- **Operações diárias:** `orq worker estado <nome> [--filhos]` (saída `0` vivo, `3` sumiu), `orq worker ler <nome> [--fonte visivel|recente]`, `orq worker tecla <nome> <tecla...>`, `orq worker renomear <nome> --rotulo <txt>`, `orq worker fechar <nome> [--forcar]`, `orq worker listar [--onda <id>]`, `orq worker capacidades`.
- Valide `glab api user | jq -r .username`. `orq` renomeia o coordenador; workers usam rótulo `TG-<ref>_<Papel>` e nome `tg-<ref>_<papel>`. Nunca instrua "deixe em Draft" para MR pronta.

## Shell dos workers e fatos de ambiente

Bash dos workers é **zsh**: chame `git`, `glab`, `gh`, `orq`, `taiga` e scripts literalmente — sem variável na frente, `$(…)`, crases ou heredoc grande (`Write` + `glab api … -F body=@<arquivo>`). Aspas em `*`, `[`, `?`; evite `status=`; `rm` literal; sem `sleep` em primeiro plano, `pkill` ou `pgrep -f`. Só afirme destino de escrita após conferir no overlay/manifest/values; não confirmado = trate como produção.
