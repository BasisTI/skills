# Planejamento e specs (`docs/specs/`)

## Conversa dedicada

Quando puder avançar em paralelo, ofereça worker dedicado via `orq worker abrir` (só após aceite):

- **Alias e papel:** resolva via `orq alias selecionar --papel planejamento` com [`agents/planejador.md`](../../../agents/planejador.md) (uma pergunta por vez, sem pendência antes do fechamento, decisão só com fala e data; modo arquivo só quando autorizado).
- **Abertura e retorno:** abra sem roubar foco (`--rotulo TG-<ref>_Planejador` ou `<onda>_Planejador`, sem `--exigir-layout`, sem `AI_MEMORY_SESSION_ORIGIN=automation` nem `AI_MEMORY_AUTO_HANDOFF=off`). Início: *"Esta conversa foi encaminhada pelo Orquestrador de `<projeto>` para discutirmos `<assunto>`."* Arme espera. Ao concluir, grava [retorno-planejamento.md](../assets/retorno-planejamento.md) e abre pendências adiadas pelo arquivo.
- **Incorporação:** planejar não autoriza implementar nem alterar o Taiga. Confira em `orq pend list --abertas` que as pendências entraram na Central. Planejamento pequeno na sessão do coordenador segue o mesmo papel e grava em `<pasta da US>/planejamento/`.

## Fluxo de specs (`docs/specs/`)

- **Estrutura:** `docs/specs/<épico>/tg-<ref>-<nome-curto>/` (ou `sem-epico/…`) com `spec.md`, `plano.md` e `decisoes.md`; `README.md` em `docs/specs/<épico>/`. Não use `docs/superpowers/` nem `plans/`; pergunte antes de reorganizar.
- **Passos 0–8:** (0) onda `--ate plano` (crie US `New` com `--owner-assignee` se faltar); (1) crie worktree/branch + `orq recursos gravar` antes do planejador; (2) abra MR **só** com a pasta da spec; (3) `orq spec registrar TG-<ref> --caminho <pasta> --mr <url>` (`--substituir` só com aprovação); (4) abra pendência `tipo: validacao`; (5) **aprovada:** registre `SHA aprovado` em `decisoes.md`, rode `orq spec conferir TG-<ref>` (só "pode mesclar" libera), mescle e mova para `Ready` — pós-merge, rode `orq recursos reabrir <ref>`, crie worktree/branch novos (sufixo de rodada), regrave recursos e ligue a MR de código (`orq mr add`); (6) **ajustes:** registre em `decisoes.md`, devolva na mesma MR e abra nova `validacao`; (7) atualize `decisoes.md` durante o código; (8) após merge do código, pasta congela.
- **Formato `decisoes.md`** (para o cliente; cite `TG-<ref>#P<n>`, sem nome de pane): `## D<n> — <título>`, `- **Data:**`, `- **Origem:**`, `- **Decisão:**`, `- **Fala:** "<fala>"` (`- **SHA aprovado:**` na aprovação).
