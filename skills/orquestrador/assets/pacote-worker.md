# Pacote do worker — <projeto> TG-<ref> (<papel> r<n>)

## Comum

- **Identidade:** coordenador (`<workspace>/<pane> (id)`, onda `<id>`), worker (`<workspace>/<pane> (id)`, `<agente>`), alias/harness/modelo/família.
- **Alvo:** projeto `<chave>`, repo `<caminho>`, story (link + critérios), instruções do alvo, dependências e decisões.
- **Worktree e entrega:** worktree absoluto, branch, base, MR/PR (`[<repo>!<iid>](url)` / `[<repo>#<n>](url)`, [citação](../SKILL.md#invariantes-e-citação)), pasta da rodada e caminho do relatório.
- **Autorizações e ambiente:** ações autorizadas/proibidas (pacote nunca amplia permissões); `TMPDIR=/tmp/orq/<projeto>/TG-<ref>`; Docker `orq.us`/`orq.onda`; servidor temporário só em `127.0.0.1` encerrado antes do relatório; fatos de ambiente conferidos na fonte ([ondas-e-despacho.md](../references/ondas-e-despacho.md#shell-dos-workers-e-fatos-de-ambiente)).
- **Shell (zsh):** comandos literais sem variável na frente, `$(…)`, crases ou heredoc grande (`Write` para arquivos longos); sem `sleep` em primeiro plano, `pkill` ou `pgrep -f`.
- **Pendências:** decisão humana em `<pasta da US>/pendencias/.<slug>.md.tmp` + `orq pend abrir <pasta da US>/pendencias <slug>` (proibido `orq pend responder`/`resolver`).
- **Entrega atômica:** grave `.<arquivo>.tmp` e `mv` ([relatorio-worker.md](relatorio-worker.md)). **Com espera armada ou daemon ativo, não envie `herdr agent prompt`.**

## Por papel

- **Implementação:** plano, Flyway com ref, `desenho.md` (só mudança irreversível), testes/evidências, recorrências (2ª ocorrência cobre a classe) e Draft (`draft=false` antes de anunciar pronta).
- **Revisão (`qa-adversarial`):** modo (`nativo`/`arquivo`), SHA exato, relatório do executor, CI, consumidores reais e escopo (`r1` completa / `r≥2` delta, `basis-ci-gitlab/references/revisao-da-mr.md`). Sem edição/push/merge; notas longas via `Write` + `glab api … -F body=@<arquivo>`.
- **Planejamento (`planejador`):** apresentação inicial, questões abertas, conversa ao vivo sem pendência antes do fechamento; specs em `docs/specs/<épico>/tg-<ref>-<nome-curto>/` e [retorno-planejamento.md](retorno-planejamento.md).
