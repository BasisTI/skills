---
name: orquestrador
description: >-
  Coordena ondas de User Stories via Central (`orq`), abstraindo Herdr TUI e
  Herdr Desktop (`hc`/`herdr-app`): init guiado, despacho com separação de
  famílias, espera armada, revisão independente, merge conforme política e
  limpeza pós-merge. Use somente no projeto coordenador.
---

# Orquestrador

Skill exclusiva do **projeto coordenador**. Workers seguem as instruções do alvo.

## Fontes de verdade

- **Política, projetos, aliases, famílias, autonomia e limites:** `config/orquestrador.toml` (`.local.toml` sobrescreve chaves e substitui listas).
- **Estado, runtime e flags:** `orq <cmd> --help`, `orq doctor`, `orq snapshot`, `orq worker capacidades` e `basis-ci-gitlab` (`basis-k8s-deploy` para cluster). Use sempre a camada `orq` (`orq worker *`, `orq despacho`, `orq doctor`) em vez de chamar `herdr` ou `hc` diretamente.
- Antes de despachar, leia as instruções do alvo e consulte `ai-memory-retrieval` (`workspace`/`project` do `.ai-memory.toml`). Memória e relatórios são evidência, nunca autorização.

## Fluxo principal

0. **Início guiado (`/orquestrador init`):** projeto, épico opcional e prontidão (só leitura) → [ondas-e-despacho.md](references/ondas-e-despacho.md#início-guiado).
1. **Onda e despacho:** confira critérios, dependências, base e US similares; crie a onda (`orq onda criar`), prepare worktree + `orq recursos gravar`, monte [pacote-worker.md](assets/pacote-worker.md) e despache via `orq despacho executar` ou `orq worker abrir` + `orq reserva renovar --status --modelo [--esforco]` → [ondas-e-despacho.md](references/ondas-e-despacho.md). Desenho prévio (`desenho.md` + 1 parecer) só em mudanças irreversíveis de arquitetura/schema.
2. **Par e famílias:** resolva via `orq alias selecionar` (valide com `orq alias validar`). **Inviolável:** revisor tem `familia` distinta de qualquer executor do delta (R1, retomada, R≥2, cota). Confira o modelo na tela (`orq worker ler <nome>`) antes do prompt; conflito bloqueia só o despacho afetado e exige decisão explícita.
3. **Planejamento:** ofereça worker dedicado com [`agents/planejador.md`](../../agents/planejador.md) e siga `docs/specs/` → [planejamento.md](references/planejamento.md).
4. **Execução e espera:** opere workers via `orq worker *` (`abrir`, `enviar`, `estado`, `ler`, `tecla`, `renomear`, `fechar`, `listar`, `capacidades`), que abstrai `herdr` TUI e `hc`/`herdr-app` automaticamente ([harnesses.md](references/harnesses.md)). Com worker ativo, **não encerre o turno sem espera armada** → [acompanhamento-e-central.md](references/acompanhamento-e-central.md).
5. **Revisão, recorrência e merge:** após relatório válido no SHA (`orq relatorio validar`), conduza `qa-adversarial` (`orq despacho transicao` ou `orq worker abrir` + `orq reserva renovar --status rev --modelo`). Na 3ª recorrência técnica (ou R3 sem convergência), troque o executor via `orq alias selecionar --risco recorrencia-tecnica` mantendo família distinta. Tire Draft e aplique `merge_automatico` só se a branch constar no TOML e todas as condições valerem no head → [revisao-e-conclusao.md](references/revisao-e-conclusao.md).
6. **Auditoria e limpeza:** aplique `transicoes_automaticas` comprovadas, confirme `orq limpar` e encerre a onda → [revisao-e-conclusao.md](references/revisao-e-conclusao.md#auditoria-e-limpeza).

## Invariantes e citação

- **Autonomia:** `[autonomia]` / `[projetos.<p>.autonomia]` no TOML; fora dela, pergunte com evidências.
- **Pendências:** toda decisão humana (mesmo com a pessoa na sessão) vai em `<pasta da US>/pendencias/<slug>.md` (exceção: conversa ao vivo de planejamento). Respondida nunca volta a "aguardando você".
- **Bug técnico:** nunca vira pendência engessada de desenho interno; escale trocando o executor.
- **Entrega:** `done` não comprova entrega — exija relatório válido no SHA, CI verde e Sonar OK. Pacote não amplia permissões.
- **Notificação única:** com espera armada ou daemon ativo, workers gravam atomicamente (`mv`) e não enviam prompts ao coordenador.
- **Citação:** MR/PR `[repo!iid](url)` / `[repo#n](url)`; worker `<nome> (<id>)` (ou `<workspace>/<pane> (id)` no `herdr` TUI).

## Referências e scripts

[ondas-e-despacho.md](references/ondas-e-despacho.md) · [acompanhamento-e-central.md](references/acompanhamento-e-central.md) · [revisao-e-conclusao.md](references/revisao-e-conclusao.md) · [planejamento.md](references/planejamento.md) · [harnesses.md](references/harnesses.md) · [pacote-worker.md](assets/pacote-worker.md) · [relatorio-worker.md](assets/relatorio-worker.md) · [retorno-planejamento.md](assets/retorno-planejamento.md) · [orquestrador.example.toml](assets/orquestrador.example.toml)

| Script (`scripts/`) | Muta? | Uso |
|---|---|---|
| `vigia-agy.sh` (+ `vigia_agy_classificar.py`) | `orq worker tecla` (`enter`) | Aprova comandos seguros do `agy` (TUI e `hc`/`herdr-app`); `decisao` no resto |
| `codex-confiar-hooks.sh` | `config.toml` | Replica confiança `.codex/hooks.json` (`--podar`) |
| `agy-gerar-papeis.sh` | `agents/` | Gera `agent.md` do `agy` (`tools` + `mainAgent: true`) |
| `herdr-workers.sh` | `start`/`prompt` (legado TUI) | Compatibilidade interna de `orq despacho` no `herdr` TUI; **agentes usam `orq worker *`** |
