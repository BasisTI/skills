# Harnesses

Consulte `<harness> --help` e `orq worker abrir --help` para flags da versão instalada. Aliases, famílias e fallbacks vivem apenas em `config/orquestrador.toml`.

## Mecânica de espera por capacidade do runtime

Escolha a espera pela capacidade do runtime do coordenador (sem restringir nem preferir harness/modelo):

- **Background reativo com notificação:** execute `orq onda acompanhar` (`hc`/eventos), `orq onda esperar` (`herdr` TUI) ou `scripts/vigia-agy.sh` (para `agy`, ambos os backends) em background antes de encerrar o turno.
- **Sem wakeup de background:** delegue ao daemon `orq` (sinaliza via `herdr` no TUI ou via `orq runtime receptor` no `herdr-core`/`hc`) ou rode a espera com `--limite-s` curto no turno. Nunca improvise panes auxiliares nem laços manuais.

## Claude Code

- Rode a espera em `run_in_background` (`--limite-s 6600`; se morta, confira `orq worker estado`/relatório e rearme). Com worker ativo, **não use `AskUserQuestion`** — abra pendência pelo arquivo e repita em texto.
- Limite de 5 h sem relatório aciona fallback imediato. Configure `--add-dir`/regras no escopo do projeto (sem `Bash(rm *)` nem bypass).

## Codex

- Passe sempre `--no-daemon` (`orq worker abrir <nome> --harness codex … -- --no-daemon …`; `orq worker abrir` bloqueia Codex sem `--no-daemon`; retomada: `codex --no-daemon resume <id>`).
- Worktree novo: rode `scripts/codex-confiar-hooks.sh <worktree>` antes de lançar (`--podar` limpa órfãos); saída 3 → "Continue without trusting".
- Menu *"Approaching rate limits / Switch to gpt-6-luna?"* **não** é limite — feche com `orq worker tecla <nome> esc` (nunca `enter`). Confira modelo na tela (`orq worker ler <nome> --fonte visivel`) antes de cada prompt; se mudou silenciosamente, relance com o alias resolvido.
- `qa-adversarial` em modo arquivo só quando autorizado. Sem `danger-full-access` nem `--ask-for-approval never`.

## agy (antigravity-cli)

- Lançamento: `orq worker abrir <nome> --harness agy --modelo <id> --esforco "" … -- --model <id> --mode auto --add-dir <worktree> --add-dir <artefatos> [--agent <papel>]`. Id completo de `agy models` em `--model` (`esforco = ""`); `--mode auto` é padrão (`--mode accept-edits` reserva).
- Usa **permissões globais de `~/.gemini/antigravity-cli/settings.json`** — `orq worker abrir` rejeita `--settings` e `--dangerously-skip-permissions`. A política comum não altera responsabilidades nem concede autorização de merge ou deploy. Nunca copie `settings.json`.
- Para conferência automática de modelo em `orq despacho executar|transicao`, gere o catálogo opt-in `{ agy --version; agy models; } > agy-catalogo.txt` e informe `--catalogo-agy-arquivo` e `--versao-agy`.
- Use `scripts/vigia-agy.sh` (`--raiz`, `--escrita <pasta da rodada>`, `--identidade`, `--build-slot`, `--mr-iid` **só no revisor**, e opcionalmente `--backend`/`--onda`; opera via `orq worker *` em TUI e `hc`/`herdr-app`). `blocked` é diálogo esperado; manualmente, nunca persista em `settings.json` e registre em `aprovacoes-<papel>.log`. Planejador esperando resposta fica `done` (ajuste `--ocioso-s`). Retome com `--conversation=<id>`.
- Papéis nativos: `scripts/agy-gerar-papeis.sh` gera `~/.gemini/config/agents/<papel>/agent.md` com `tools` e `mainAgent: true`. Reexecute após `git pull` e confira `agy agents` antes de `--agent <papel>`.
