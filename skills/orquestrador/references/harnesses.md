# Harnesses

Consulte `<harness> --help` para flags da versão instalada. Aliases, famílias e fallbacks vivem apenas em `config/orquestrador.toml`.

## Mecânica de espera por capacidade do runtime

Escolha a espera pela capacidade do runtime do coordenador (sem restringir nem preferir harness/modelo):

- **Background reativo com notificação:** execute `scripts/espera-onda.sh` (ou `scripts/vigia-agy.sh` para `agy`) em background antes de encerrar o turno.
- **Sem wakeup de background:** delegue ao daemon `orq` (sinaliza via `herdr agent prompt` quando pronto) ou rode `espera-onda.sh` com `--limite-s` curto no turno. Nunca improvise panes auxiliares nem laços manuais.

## Claude Code

- `espera-onda.sh` em `run_in_background` (`--limite-s 6600`; se morta, confira estado/relatório e rearme). Com worker ativo, **não use `AskUserQuestion`** — abra pendência pelo arquivo e repita em texto.
- Limite de 5 h sem relatório aciona fallback imediato. Configure `--add-dir`/regras no escopo do projeto (sem `Bash(rm *)` nem bypass).

## Codex

- Passe sempre `--no-daemon` (`herdr-workers.sh start --kind codex … -- --no-daemon …`; `codex --no-daemon resume <id>`).
- Worktree novo: rode `scripts/codex-confiar-hooks.sh <worktree>` antes de lançar (`--podar` limpa órfãos); saída 3 → "Continue without trusting".
- Menu *"Approaching rate limits / Switch to gpt-6-luna?"* **não** é limite — feche com `Esc` (nunca `Enter`). Confira modelo no pane (`herdr agent read <nome> --source visible`) antes de cada prompt; se mudou silenciosamente, relance com o alias resolvido.
- `qa-adversarial` em modo arquivo só quando autorizado. Sem `danger-full-access` nem `--ask-for-approval never`.

## agy (antigravity-cli)

- Lançamento: `scripts/herdr-workers.sh start --kind agy <nome>=<pane> -- --model <id> --mode auto --add-dir <worktree> --add-dir <artefatos> [--agent <papel>]`. Id completo de `agy models` em `--model` (`esforco = ""`); `--mode auto` é padrão (`--mode accept-edits` reserva).
- Usa **permissões globais de `~/.gemini/antigravity-cli/settings.json`**, **omitindo `--settings`** e **proibindo `--dangerously-skip-permissions`**. A política comum não altera responsabilidades nem concede autorização de merge ou deploy. Nunca copie `settings.json`.
- Use `scripts/vigia-agy.sh` (`--raiz`, `--escrita <pasta da rodada>`, `--identidade`, `--build-slot` e `--mr-iid` **só no revisor**). `blocked` é diálogo esperado; manualmente, nunca persista em `settings.json` e registre em `aprovacoes-<papel>.log`. Planejador esperando resposta fica `done` (ajuste `--parado-s`). Retome com `--conversation=<id>`.
- Papéis nativos: `scripts/agy-gerar-papeis.sh` gera `~/.gemini/config/agents/<papel>/agent.md` com `tools` e `mainAgent: true`. Reexecute após `git pull` e confira `agy agents` antes de `--agent <papel>`.
