# Revisão, recorrência e conclusão

## Revisão independente e desenho prévio

Siga `basis-ci-gitlab/references/revisao-da-mr.md` (`qa-adversarial`, severidades reais, `r1` completa / `r≥2` delta, discussões e exceções `config`/`review`).

- **Desenho prévio (opcional):** só para mudanças irreversíveis de arquitetura/schema — 1 nota concisa (`<pasta da US>/desenho.md`) + 1 parecer antes da R1. Demais US vão direto à R1.
- **Família e tela:** selecione via `orq alias selecionar` com **família distinta** de todos os executores do delta. Confira modelo efetivo (`orq worker ler <nome> --fonte visivel` + `--modelo-efetivo-pane`) antes de cada prompt ([harnesses.md](harnesses.md#codex)).
- **Pré-revisão e registro:** MR alinhada à base, sem discussão resolvível do executor. Conduza a transição com `orq despacho transicao` ou `orq reserva renovar --status rev --papel revisao --rodada <n> --modelo <id> [--esforco <e>]`, registrando cada rodada em `orq us revisao` (`--achados 0` se limpa; `--causa-retorno` se devolvida). Ao aprovar: `orq recursos gravar <ref> --aprovado <url>=<sha>` e `orq us pr-aprovar`. Reutilize workers em R≥2; feche revisor (`orq worker fechar <nome>`) só após aprovação.

## Recorrência técnica e decisões humanas

Registre achados por `(PR, classe)` via `orq us achado` (padrão `--natureza tecnica`):

- **1ª ocorrência:** correção pontual; **2ª:** correção da classe com variantes e regressões (`corrigir_classe_com_matriz`).
- **3ª ocorrência técnica (ou R3 sem convergência):** **troque automaticamente o executor** via `orq alias selecionar --risco recorrencia-tecnica` (família distinta; registre em `orq us classe-escalar`). **Nunca abra pendência humana engessada de desenho interno.**
- **Bloqueio pós-escalada:** só após falhar depois da troca (ou sem alternativa autorizada), abra pendência em linguagem de negócio (fatiar US, reduzir escopo ou intervenção manual).
- **Decisões humanas genuínas:** só escopo, risco aceito, regra de negócio ou autorização (`--natureza decisao_humana`), publicando a pendência via `orq pend abrir` e vinculando via `orq us classe-decisao`.

## Conflito, Draft, merge e autonomia

Política vem de `[autonomia]` / `[projetos.<p>.autonomia]` no TOML:

- <a id="atras-da-base"></a>**`rebase-conflito` / `atras-da-base`:** executor traz a base; revisor confirma só o delta. Só a **próxima MR elegível** da fila por destino traz a base (sem rebase antecipado; máx. **3 voltas**). Conflito semântico vira pendência.
- **`tirar-draft`:** tire Draft com revisão aprovada e CI verde no head (salvo `Mesclar depois de …`); confira `draft=false`.
- <a id="merge_automatico"></a>**`merge_automatico`:** mescle automaticamente **só** se a branch constar no TOML efetivo do projeto (zero hardcode) e no head valerem: revisão aprovada (`--aprovado`; `config` segue humano), CI verde, quality gate Sonar OK (se usa Sonar), sem Draft/discussão bloqueante, sem conflito e `diverged_commits_count=0`. Mescle com `--sha <sha>` e confirme `merged`. Fora da lista, merge humano.
- **`hotspot-revisado`:** ação opt-in em `acoes_automaticas`; marca Security Hotspot Safe/Fixed no Sonar **com justificativa escrita** (nunca cobre issue/bug/vulnerabilidade). Sem a entrada no TOML, segue humano. Reconfira o gate.
- **`transicoes_automaticas`:** aplique por evento comprovado conforme TOML (`Done:main` substitui checagem de produção mantendo registro de teste).

## Auditoria e limpeza

- **Pós-merge e `orq limpar`:** audite entrega, aplique `transicoes_automaticas` e libere dependentes. `orq limpar <ref>` roda pelo daemon (ou manual com `"limpeza"`), removendo workers/terminais `idle`/`done` (no TUI e no `hc` com `keep=false` e `core_id` confirmado), worktree limpo (`--worktree-revisao`/ausentes), branches integradas, `TMPDIR`, Docker `orq.us` e pasta da US. Em `preservado`, resolva sem forçar. Para corrigir pós-teste, rode `orq recursos reabrir <ref>` **antes** de recriar worktree/branch.
- **Fim de onda:** (1) `orq onda ver`/`diario` sem `preservado` (`orq limpar --onda <id>`); (2) `orq pend list --abertas --onda <id>` zerada; (3) encerre servidores órfãos (`http.server`/`port-forward`) da onda via `ps`/`/proc/<pid>/cwd`/`ss -ltnp` com `kill <pid>`; (4) entregue tabela final de merge.
