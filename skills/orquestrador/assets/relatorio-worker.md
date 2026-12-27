# Relatório da rodada

- **Identidade:** projeto, story, papel, rodada e pane (`<workspace>/<pane> (id)`).
- **Execução:** alias, harness, modelo, família, esforço e adaptações autorizadas.
- **Resultado:** entregue/aprovada/devolvida/bloqueada/falhou; na revisão, informe `bloqueante=B, serio=S, menor=M` (`0/0/0` se limpa) e, se devolvida, a causa (`codigo|ci|rebase|evidencia_insuficiente|escopo|spec|outro`).
- **Entrega:** URL da MR/PR (`[<repo>!<iid>](url)` / `[<repo>#<n>](url)`), SHA do head, pipeline e links.
- **Evidências:** testes executados, verificações no SHA atual e caminhos persistentes.
- **Decisões/achados:** origem/autorização; achados por severidade, classe de causa e discussão.
- **Pendências:** `TG-<ref>#P<n>` (ou `"pendência não registrada: <arquivo>"`), tipo, resumo e estado.
- **Recursos e próximo passo:** processos encerrados/pendentes, worktree e próximo passo concreto.
