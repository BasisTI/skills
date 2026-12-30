---
name: basis-skill-de-sessao
description: >-
  Converte sessões de agente (Claude Code ou Codex) em nova skill ou atualização de skill
  existente, e faz triagem de correções repetidas entre sessões. Use após incidentes, revisões
  de MR, debugs ou planejamentos para capturar becos sem saída, regras e scripts de coleta.
---

# Skill a partir de sessão

Uma sessão guarda o caminho que a documentação final descarta: becos sem saída, ferramentas que
mentiram e decisões com o motivo anexado. Esta skill produz **rascunho**, não versão final —
roteamento, generalização e limpeza de segredos exigem revisão humana.

## Fluxo

```
sessão conhecida ─┐
                  ├─→ extrair dossiê → limpar segredo → rotear → PORTÃO → generalizar → redigir → validar
não sabe qual    ─┘                         ↑            ↑        ↑
→ triagem (§0)                        revisão humana  1 destino  "com a instrução atual, um agente
                                       obrigatória   por achado   competente ainda erraria assim?"
```

## 0. Triagem de correções repetidas

Quando não souber qual sessão rendeu:

```bash
scripts/triagem-correcoes.py --dias 60 [--projeto <repo>]
```

Ranqueia termos por `peso = sessões × especificidade` (termos próximos de `1,0` aparecem quase
só em correções). O relatório é índice para leitura, não lista automática de tarefas.

## 1. Localizar e extrair o dossiê

Suporta Claude Code (`~/.claude/projects/<slug>/<id>.jsonl`) e Codex
(`~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl`), excluindo subagentes por padrão e detectando
formato pelo conteúdo (`references/formato-transcript.md`):

```bash
scripts/extrair-sessao.py --listar [termo]
scripts/extrair-sessao.py <sessionId|caminho.jsonl> -o dossie.md
```

Seções do dossiê: (1) prompts do relator → `description`; (2) becos sem saída → conhecimento
negativo; (3) comandos → script de coleta; (4) conclusões → regras/assinaturas; (5) arquivos
tocados → camada de correção.

## 2. Limpar segredos (obrigatório)

```bash
scripts/varrer-segredos.sh dossie.md
```

Exit `1` indica achado de bloqueio (chaves, JWT, PAT, credenciais, kubeconfig). Saída limpa
não basta: faça leitura humana item a item (dados de cliente saem; indícios essenciais ao
ensinamento viram marcadores como `<TOKEN>`, `host.exemplo.interno`, `203.0.113.10`).

## 3. Rotear cada achado (um destino por achado, um MR por destino)

| Escopo do achado | Destino |
|---|---|
| Qualquer app Basis daquele tipo | Acréscimo em skill existente (prefira sempre a criar skill nova) |
| Classe de problema sem skill | Skill nova (`references/anatomia-skill.md`) |
| Decisão específica deste repositório | `AGENTS.md` do projeto (com alternativa recusada e motivo) |
| Estado pontual daquele dia | Descartar por escrito |

## 4. O portão — quando não escrever nada

Escreva apenas quando **todas** forem verdade:
1. A falha veio de instrução faltando, errada ou vaga numa superfície nomeável.
2. Existe uma regra reaproveitável que teria evitado a falha.
3. O buraco reapareceu em mais de uma sessão (ou é grave o suficiente na 1ª ocorrência).

Não escreva se o agente apenas ignorou uma regra já clara, se for variância do modelo ou se o
conserto for de produto/infra/código. Prefira **substituir** texto antigo em vez de empilhar
parágrafos; se contradizer regra existente, remova o texto antigo no mesmo MR.

## 5. Generalizar e redigir

Passe o dossiê (N=1) com quem conhece o domínio para separar classe do problema, casos de
cauda longa (`references/`) e peculiaridades datadas do ambiente.

- **Acréscimo em skill existente:** entre na seção certa no formato **regra + mecanismo +
  contraexemplo curto**, seguindo `writing-for-agents` (evitar obesidade, no-ops e negações
  repetitivas).
- **Skill nova:** siga [`references/anatomia-skill.md`](references/anatomia-skill.md) (gatilho
  com frases reais + roteamento negativo, hábitos, procedimento, tabela de assinatura,
  conhecimento negativo).
- **Script de diagnóstico (se aplicável):** somente leitura por padrão, sem `set -e` silencioso
  engolindo diagnóstico, sem caminhos absolutos, reconciliando a evidência numa tela; declare
  mutações numa tabela no fim da skill.
- **Camada de correção no K8s/ArgoCD:** objeto vivo estanca, manifesto permanece. O padrão
  Basis é **`selfHeal: true`** (o ArgoCD reverte `kubectl patch` em minutos); `selfHeal: false`
  é usado apenas temporariamente para debugar/testar configurações antes de aplicar no Git.

## Checklist antes de publicar

- [ ] `varrer-segredos.sh` limpo + revisão humana de dados sensíveis/clientes.
- [ ] Cada achado tem destino único; nada específico de projeto entrou em skill compartilhada.
- [ ] Acréscimo entrou na seção correta, sem contradizer texto existente, e um MR por skill.
- [ ] Skill nova tem conhecimento negativo, roteamento negativo e scripts portáveis.
- [ ] Repositórios consumidores atualizados após merge no canônico (`skills update`).

## Scripts e References

| Arquivo | Muta? | Uso |
|---|---|---|
| `scripts/triagem-correcoes.py` | Só `-o` | Encontra correções repetidas entre sessões |
| `scripts/extrair-sessao.py` | Só `-o` | Lista e extrai dossiê de sessões Claude/Codex |
| `scripts/varrer-segredos.sh` | Não | Varre segredos e dados internos (exit 1 em bloqueio) |
| `scripts/transcripts.py` | Não | Camada interna de normalização Claude/Codex |
| [`references/formato-transcript.md`](references/formato-transcript.md) | — | Esquema JSONL de Claude e Codex |
| [`references/anatomia-skill.md`](references/anatomia-skill.md) | — | Modelo de skill nova |
