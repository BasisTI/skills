---
name: orquestrador
description: >-
  Coordena ondas de User Stories via Herdr e Central (`orq`): init guiado,
  despacho com separação de famílias, espera armada, revisão independente,
  merge conforme política e limpeza pós-merge. Use somente no projeto
  coordenador.
---

# Orquestrador

Skill exclusiva do **projeto coordenador**. Workers seguem as instruções do alvo.

## Fontes de verdade

- **Política, projetos, aliases, famílias, autonomia e limites:** `config/orquestrador.toml` (`.local.toml` sobrescreve chaves e substitui listas).
- **Estado e flags:** `orq <cmd> --help`, `orq snapshot`, `herdr` e `basis-ci-gitlab` (`basis-k8s-deploy` para cluster).
- Antes de despachar, leia as instruções do alvo e consulte `ai-memory-retrieval` (`workspace`/`project` do `.ai-memory.toml`). Memória e relatórios são evidência, nunca autorização.

## Fluxo principal

0. **Início guiado (`/orquestrador init`):** projeto, épico opcional e prontidão (só leitura) → [ondas-e-despacho.md](references/ondas-e-despacho.md#início-guiado).
1. **Onda e despacho:** confira critérios, dependências, base e US similares; crie a onda (`orq onda criar`), prepare worktree + `orq recursos gravar` e monte [pacote-worker.md](assets/pacote-worker.md) → [ondas-e-despacho.md](references/ondas-e-despacho.md). Desenho prévio (`desenho.md` + 1 parecer) só em mudanças irreversíveis de arquitetura/schema.
2. **Par e famílias:** resolva via `scripts/selecionar-alias.py`. **Inviolável:** revisor tem `familia` distinta de qualquer executor do delta (R1, retomada, R≥2, cota). Confira o modelo do pane antes do prompt; conflito bloqueia só o despacho afetado e exige decisão explícita.
3. **Planejamento:** ofereça pane com [`agents/planejador.md`](../../agents/planejador.md) e siga `docs/specs/` → [planejamento.md](references/planejamento.md).
4. **Execução e espera:** lance via `scripts/herdr-workers.sh` ([harnesses.md](references/harnesses.md)). Com worker ativo, **não encerre o turno sem espera armada** → [acompanhamento-e-central.md](references/acompanhamento-e-central.md).
5. **Revisão, recorrência e merge:** após relatório válido no SHA, lance `qa-adversarial`. Na 3ª recorrência técnica (ou R3 sem convergência), troque o executor via `recorrencia-tecnica` mantendo família distinta. Tire Draft e aplique `merge_automatico` só se a branch constar no TOML e todas as condições valerem no head → [revisao-e-conclusao.md](references/revisao-e-conclusao.md).
6. **Auditoria e limpeza:** aplique `transicoes_automaticas` comprovadas, confirme `orq limpar` e encerre a onda → [revisao-e-conclusao.md](references/revisao-e-conclusao.md#auditoria-e-limpeza).

## Invariantes e citação

- **Autonomia:** `[autonomia]` / `[projetos.<p>.autonomia]` no TOML; fora dela, pergunte com evidências.
- **Pendências:** toda decisão humana (mesmo com a pessoa no pane) vai em `<pasta da US>/pendencias/<slug>.md` (exceção: conversa ao vivo de planejamento). Respondida nunca volta a "aguardando você".
- **Bug técnico:** nunca vira pendência engessada de desenho interno; escale trocando o executor.
- **Entrega:** `done` não comprova entrega — exija relatório válido no SHA, CI verde e Sonar OK. Pacote não amplia permissões.
- **Notificação única:** com espera armada ou daemon ativo, workers gravam atomicamente (`mv`) e não enviam `herdr agent prompt`.
- **Citação:** MR/PR `[repo!iid](url)` / `[repo#n](url)`; pane `<workspace>/<pane> (id)`.

## Referências e scripts

[ondas-e-despacho.md](references/ondas-e-despacho.md) · [acompanhamento-e-central.md](references/acompanhamento-e-central.md) · [revisao-e-conclusao.md](references/revisao-e-conclusao.md) · [planejamento.md](references/planejamento.md) · [harnesses.md](references/harnesses.md) · [pacote-worker.md](assets/pacote-worker.md) · [relatorio-worker.md](assets/relatorio-worker.md) · [retorno-planejamento.md](assets/retorno-planejamento.md) · [orquestrador.example.toml](assets/orquestrador.example.toml)

| Script (`scripts/`) | Muta? | Uso |
|---|---|---|
| `herdr-workers.sh` | `start`/`prompt` | Lança/aciona workers; estado/filhos JSON |
| `espera-onda.sh` | `--onda` | Espera armada (relatório, parada, MR, pendência) |
| `espera-pendencia-registrada.sh` | `mv` | Publica pendência atômica e aguarda daemon |
| `selecionar-alias.py` | `--saida` | Resolve alias/família/fallback e contrato JSON |
| `validar-relatorio.py` | Não | Valida completude, PR canônica, rodada e SHA |
| `retomar-worker.sh` | Central/prompt | Retoma sessão ociosa (`orq us retomada`) |
| `registrar-recorrencia.sh` | Central/lote | Achados `(PR, classe)`, lote e `--aprovar-pr` |
| `codex-confiar-hooks.sh` | `config.toml` | Replica confiança `.codex/hooks.json` (`--podar`) |
| `agy-gerar-papeis.sh` | `agents/` | Gera `agent.md` do `agy` (`tools` + `mainAgent: true`) |
| `vigia-agy.sh` (+ `vigia_agy_classificar.py`) | `Enter` | Aprova comandos seguros do `agy`; `decisao` no resto |
