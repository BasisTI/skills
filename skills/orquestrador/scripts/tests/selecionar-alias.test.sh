#!/bin/bash
# Testes de aceitação, regressão e casos adversos de scripts/selecionar-alias.py (orq #139).
set -euo pipefail

DIR="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="$DIR/selecionar-alias.py"
EXEMPLO="$DIR/../assets/orquestrador.example.toml"

TMP="$(mktemp -d "${TMPDIR:-/tmp}/selecionar-alias-test.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

FALHAS=0
TOTAL=0

confere() {
  local nome="$1" ok="$2" detalhe="${3:-}"
  TOTAL=$((TOTAL + 1))
  if [ "$ok" -eq 0 ]; then
    printf 'ok   %s\n' "$nome"
  else
    printf 'FAIL %s%s\n' "$nome" "${detalhe:+ — $detalhe}"
    FALHAS=$((FALHAS + 1))
  fi
}

rodar() {
  local nome="$1" rc_esperado="$2" expr_py="$3"
  shift 3
  local saida rc=0
  saida="$("$SCRIPT" "$@" 2>&1)" || rc=$?
  if [ "$rc" -ne "$rc_esperado" ]; then
    confere "$nome" 1 "rc=$rc (esperado $rc_esperado); saida=$saida"
    return
  fi
  if python3 -c "import json, sys; d = json.loads(sys.argv[1]); assert ($expr_py), f'JSON={d}'" "$saida" 2>/dev/null; then
    confere "$nome" 0
  else
    confere "$nome" 1 "asserção falhou ($expr_py); saida=$saida"
  fi
}

# 0. Integridade do script e do orquestrador.example.toml
test -x "$SCRIPT"
confere "selecionar-alias.py é executável" $?

python3 - "$EXEMPLO" "$SCRIPT" <<'PY'
import importlib.util, sys, tomllib
from pathlib import Path

cfg = tomllib.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
spec = importlib.util.spec_from_file_location("sel", sys.argv[2])
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)

aliases = cfg["aliases"]
assert aliases, "orquestrador.example.toml sem aliases"
for nome, dados in aliases.items():
    info, erro = mod.validar_alias(nome, dados)
    assert erro is None and info is not None, f"alias inválido no exemplo: {nome} -> {erro}"
PY
confere "todos os aliases de orquestrador.example.toml têm família explícita e válida" $?

# 1. Padrão atualizado: Neon + Astra disponível -> Astra Medium (antes de Sol)
rodar "Neon + Astra disponível escolhe Astra Medium padrão" 0 \
  "d['escolhido']['alias'] == 'revisao-padrao' and d['escolhido']['modelo'] == 'gpt-6.3-astra' and d['escolhido']['familia'] == 'gpt'" \
  --config "$EXEMPLO" --papel revisao --executor-alias implementacao-agy

# 2. Neon + Astra esgotado + Sol disponível -> mantém Sol Medium
rodar "Neon + Astra esgotado + Sol disponível mantém Sol Medium" 0 \
  "d['escolhido']['alias'] == 'revisao-sol' and d['escolhido']['modelo'] == 'gpt-6-sol' and d['descartes'][0]['motivo'] == 'cota_esgotada' and d['proximo_reavaliar_em'] == '2026-12-13T21:00:00Z'" \
  --config "$EXEMPLO" --papel revisao --executor-alias implementacao-agy \
  --agora "2026-12-13T20:00:00Z" \
  --indisponivel "revisao-padrao=cota_esgotada@2026-12-13T21:00:00Z"

# 3. Ordem anterior do TOML (Sol primeiro): Neon + Sol disponível mantém Sol
cat >"$TMP/ordem-antiga.toml" <<'TOML'
[aliases.implementacao-agy]
harness = "agy"
modelo = "gemini-4-neon-medium"
familia = "gemini"
esforco = ""

[aliases.revisao-padrao]
harness = "codex"
modelo = "gpt-6-sol"
familia = "gpt"
esforco = "medium"

[aliases.revisao-agy]
harness = "agy"
modelo = "gemini-4-neon-high"
familia = "gemini"
esforco = ""

[aliases.revisao-fallback]
harness = "claude-code"
modelo = "claude-opus-5-5"
familia = "claude"
esforco = "medium"

[aliases.revisao-reserva]
harness = "claude-code"
modelo = "claude-fable-5-2"
familia = "claude"
esforco = "medium"

[[selecao]]
papel = "revisao"
complexidade = "*"
risco = "*"
alias = "revisao-padrao"
fallback = ["revisao-agy", "revisao-fallback", "revisao-reserva"]
TOML

rodar "ordem antiga TOML: Neon + Sol disponível mantém Sol" 0 \
  "d['escolhido']['alias'] == 'revisao-padrao' and d['escolhido']['modelo'] == 'gpt-6-sol'" \
  --config "$TMP/ordem-antiga.toml" --papel revisao --executor-alias implementacao-agy

# 4. Sol e Astra esgotados + executor Neon -> pula Neon High e usa Opus
rodar "Astra e Sol esgotados com executor Neon pula Neon High e usa Opus" 0 \
  "d['escolhido']['alias'] == 'revisao-fallback' and d['escolhido']['modelo'] == 'claude-opus-5-5' and any(x['alias'] == 'revisao-agy' and x['motivo'] == 'mesma_familia_executor' for x in d['descartes'])" \
  --config "$EXEMPLO" --papel revisao --executor-alias implementacao-agy \
  --agora "2026-12-13T20:00:00Z" \
  --indisponivel "revisao-padrao=cota_esgotada@2026-12-13T21:00:00Z" \
  --indisponivel "revisao-sol=cota_esgotada@2026-12-13T20:30:00Z"

# 5. Sem Opus -> tenta Fable se tiver cota independente disponível
rodar "sem Opus tenta Fable quando há cota independente disponível" 0 \
  "d['escolhido']['alias'] == 'revisao-reserva' and d['escolhido']['modelo'] == 'claude-fable-5-2' and d['proximo_reavaliar_em'] == '2026-12-13T20:30:00Z'" \
  --config "$EXEMPLO" --papel revisao --executor-alias implementacao-agy \
  --agora "2026-12-13T20:00:00Z" \
  --indisponivel "revisao-padrao=cota_esgotada@2026-12-13T21:00:00Z" \
  --indisponivel "revisao-sol=cota_esgotada@2026-12-13T20:30:00Z" \
  --indisponivel "revisao-fallback=cota_esgotada@2026-12-13T22:00:00Z"

# 6. Opus e Fable com cota compartilhada esgotada -> revisão pendente, libera capacidade e avança independentes
cat >"$TMP/cota-compartilhada.toml" <<'TOML'
[aliases.implementacao-agy]
harness = "agy"
modelo = "gemini-4-neon-medium"
familia = "gemini"
esforco = ""

[aliases.revisao-padrao]
harness = "codex"
modelo = "gpt-6.3-astra"
familia = "gpt"
esforco = "medium"

[aliases.revisao-agy]
harness = "agy"
modelo = "gemini-4-neon-high"
familia = "gemini"
esforco = ""

[aliases.revisao-fallback]
harness = "claude-code"
modelo = "claude-opus-5-5"
familia = "claude"
esforco = "medium"
cota_grupo = "claude-conta-a"

[aliases.revisao-reserva]
harness = "claude-code"
modelo = "claude-fable-5-2"
familia = "claude"
esforco = "medium"
cota_grupo = "claude-conta-a"

[[selecao]]
papel = "revisao"
complexidade = "*"
risco = "*"
alias = "revisao-padrao"
fallback = ["revisao-agy", "revisao-fallback", "revisao-reserva"]
TOML

rodar "sem família distinta disponível (cota compartilhada esgotada) deixa revisão pendente" 3 \
  "d['status'] == 'revisao_pendente' and d['liberar_capacidade'] is True and d['avancar_us_independentes'] is True and d['exige_decisao_explicita_para_excecao'] is True and any(x['alias'] == 'revisao-reserva' and x['motivo'] == 'cota_compartilhada_esgotada' for x in d['descartes'])" \
  --config "$TMP/cota-compartilhada.toml" --papel revisao --executor-alias implementacao-agy \
  --agora "2026-12-13T20:00:00Z" \
  --indisponivel "revisao-padrao=cota_esgotada@2026-12-13T21:00:00Z" \
  --cota-esgotada "claude-conta-a=2026-12-13T22:00:00Z"

# 7. Com executor Claude e Astra/Sol esgotados -> Neon High é elegível
rodar "com executor Claude e Astra/Sol esgotados, Neon High é elegível" 0 \
  "d['escolhido']['alias'] == 'revisao-agy' and d['escolhido']['modelo'] == 'gemini-4-neon-high' and d['escolhido']['familia'] == 'gemini'" \
  --config "$EXEMPLO" --papel revisao --executor-alias implementacao-padrao \
  --agora "2026-12-13T20:00:00Z" \
  --indisponivel "revisao-padrao=cota_esgotada@2026-12-13T21:00:00Z" \
  --indisponivel "revisao-sol=cota_esgotada@2026-12-13T21:00:00Z"

# 8. Sol e Astra não formam par (ambos gpt)
rodar "Sol e Astra não formam par (executor Sol descarta Astra e Sol)" 0 \
  "d['escolhido']['alias'] == 'revisao-agy' and any(x['alias'] == 'revisao-padrao' and x['motivo'] == 'mesma_familia_executor' for x in d['descartes']) and any(x['alias'] == 'revisao-sol' and x['motivo'] == 'mesma_familia_executor' for x in d['descartes'])" \
  --config "$EXEMPLO" --papel revisao --executor-modelo gpt-6-sol

rodar "Astra e Sol não formam par via escolha avulsa" 4 \
  "d['status'] == 'conflito_escolha_avulsa' and d['exige_decisao_explicita'] is True and 'revisao-agy' in d['alternativas_validas']" \
  --config "$EXEMPLO" --papel revisao --executor-modelo gpt-6.3-astra --escolha-avulsa revisao-sol

# 9. Clientes diferentes com mesma família continuam rejeitados; DeepSeek e GLM sob mesmo cliente têm famílias próprias
cat >"$TMP/clientes-familias.toml" <<'TOML'
[aliases.exec-claude]
harness = "claude-code"
modelo = "claude-opus-5-5"
familia = "claude"
esforco = "medium"

[aliases.rev-claude-outro-cliente]
harness = "opencode"
modelo = "claude-fable-5-2"
familia = "claude"
esforco = "medium"

[aliases.exec-deepseek]
harness = "opencode"
modelo = "deepseek-r1"
familia = "deepseek"
esforco = "medium"

[aliases.rev-deepseek]
harness = "opencode"
modelo = "deepseek-v3"
familia = "deepseek"
esforco = "medium"

[aliases.rev-glm]
harness = "opencode"
modelo = "glm-4.5"
familia = "glm"
esforco = "medium"

[[selecao]]
papel = "revisao"
complexidade = "*"
risco = "*"
alias = "rev-claude-outro-cliente"
fallback = ["rev-deepseek", "rev-glm"]
TOML

rodar "rejeita mesma família mesmo quando os clientes diferirem (claude-code vs opencode)" 4 \
  "d['status'] == 'conflito_escolha_avulsa' and d['descartes'][0]['motivo'] == 'mesma_familia_executor'" \
  --config "$TMP/clientes-familias.toml" --papel revisao --executor-alias exec-claude --escolha-avulsa rev-claude-outro-cliente

rodar "DeepSeek e GLM sob o mesmo cliente têm famílias próprias (pula DeepSeek e escolhe GLM)" 0 \
  "d['escolhido']['alias'] == 'rev-glm' and d['escolhido']['familia'] == 'glm' and any(x['alias'] == 'rev-deepseek' and x['motivo'] == 'mesma_familia_executor' for x in d['descartes'])" \
  --config "$TMP/clientes-familias.toml" --papel revisao --executor-alias exec-deepseek \
  --indisponivel rev-claude-outro-cliente

# 10. Conflito escolha avulsa com exceção explícita autorizada
rodar "escolha avulsa conflitante só passa com --excecao-autorizada e não propaga" 0 \
  "d['escolhido']['alias'] == 'revisao-sol' and d['excecao_familia'] is True and d['propagar_para_outras_us'] is False" \
  --config "$EXEMPLO" --papel revisao --executor-modelo gpt-6.3-astra --escolha-avulsa revisao-sol --excecao-autorizada

# 11. Executor muda na correção (r>=2): revisor ativo da nova família do executor é trocado
rodar "mudança de executor na correção invalida revisor ativo da mesma família e troca" 0 \
  "d['acao'] == 'trocar' and d['escolhido']['alias'] == 'revisao-padrao' and d['descartes'][0]['alias'] == 'revisao-agy' and d['descartes'][0]['revisor_ativo'] is True and d['descartes'][0]['motivo'] == 'mesma_familia_executor'" \
  --config "$EXEMPLO" --papel revisao --executor-alias implementacao-agy --revisor-ativo revisao-agy

# 12. Não reiniciar revisor ativo apenas porque a cota do padrão voltou
rodar "não reinicia revisor ativo elegível apenas porque a cota do padrão voltou" 0 \
  "d['acao'] == 'manter_ativo' and d['escolhido']['alias'] == 'revisao-fallback'" \
  --config "$EXEMPLO" --papel revisao --executor-alias implementacao-agy \
  --revisor-ativo revisao-fallback \
  --indisponivel "revisao-padrao=cota_esgotada@2026-12-13T18:00:00Z" \
  --agora "2026-12-13T19:00:00Z"

# 13. Não transportar substituição indefinidamente para outras US quando a cota já renovou
rodar "nova US reavalia cadeia quando cota já renovou (não propaga substituição)" 0 \
  "d['acao'] == 'selecionar' and d['escolhido']['alias'] == 'revisao-padrao' and d['propagar_para_outras_us'] is False" \
  --config "$EXEMPLO" --papel revisao --executor-alias implementacao-agy \
  --indisponivel "revisao-padrao=cota_esgotada@2026-12-13T18:00:00Z" \
  --agora "2026-12-13T19:00:00Z"

# 14. Conferência do modelo efetivo do pane antes do envio
rodar "modelo efetivo do pane confere com escolhido" 0 \
  "d['escolhido']['modelo'] == 'gpt-6.3-astra'" \
  --config "$EXEMPLO" --papel revisao --executor-alias implementacao-agy --modelo-efetivo-pane gpt-6.3-astra

rodar "pane degradado para modelo desconhecido (gpt-6-luna) barra envio" 5 \
  "d['status'] == 'pane_divergente' and d['acao'] == 'barrar_envio' and d['conferencia_pane']['motivo'] == 'modelo_pane_desconhecido'" \
  --config "$EXEMPLO" --papel revisao --executor-alias implementacao-agy --modelo-efetivo-pane gpt-6-luna

rodar "pane com modelo da mesma família do executor barra envio" 5 \
  "d['status'] == 'pane_divergente' and d['conferencia_pane']['motivo'] == 'modelo_pane_mesma_familia_executor'" \
  --config "$EXEMPLO" --papel revisao --executor-alias implementacao-agy --modelo-efetivo-pane gemini-4-neon-high

rodar "pane com modelo conhecido mas divergente do alias barra envio" 5 \
  "d['status'] == 'pane_divergente' and d['conferencia_pane']['motivo'] == 'modelo_pane_divergente'" \
  --config "$EXEMPLO" --papel revisao --executor-alias implementacao-agy --modelo-efetivo-pane gpt-6-sol

# 15. Rejeição de modelos desconhecidos, família ausente ou inconsistente e agy com esforço
cat >"$TMP/invalidos.toml" <<'TOML'
[aliases.sem-familia]
harness = "codex"
modelo = "gpt-6.3-astra"
esforco = "medium"

[aliases.modelo-desconhecido]
harness = "codex"
modelo = "mystery-99"
familia = "gpt"
esforco = "medium"

[aliases.familia-inconsistente]
harness = "codex"
modelo = "gpt-6.3-astra"
familia = "claude"
esforco = "medium"

[aliases.agy-com-esforco]
harness = "agy"
modelo = "gemini-4-neon-high"
familia = "gemini"
esforco = "high"

[aliases.valido]
harness = "claude-code"
modelo = "claude-opus-5-5"
familia = "claude"
esforco = "medium"

[[selecao]]
papel = "revisao"
complexidade = "*"
risco = "*"
alias = "sem-familia"
fallback = ["modelo-desconhecido", "familia-inconsistente", "agy-com-esforco", "valido"]
TOML

rodar "descarta família ausente, modelo desconhecido, família inconsistente e agy com esforço" 0 \
  "d['escolhido']['alias'] == 'valido' and [x['motivo'] for x in d['descartes']] == ['familia_ausente', 'modelo_desconhecido', 'familia_inconsistente', 'esforco_invalido_agy']" \
  --config "$TMP/invalidos.toml" --papel revisao --executor-modelo gemini-4-neon-medium

rodar "executor desconhecido bloqueia validação do par" 4 \
  "d['status'] == 'par_invalido' and d['motivo'].startswith('executor_modelo_desconhecido')" \
  --config "$EXEMPLO" --papel revisao --executor-modelo mystery-99

rodar "revisão sem executor informado é bloqueada (não omite verificação de família)" 4 \
  "d['status'] == 'par_invalido' and d['motivo'] == 'executor_nao_informado'" \
  --config "$EXEMPLO" --papel revisao

rodar "modelo ambíguo com duas famílias no nome (claude-opus-neon) é rejeitado" 4 \
  "d['status'] == 'par_invalido' and d['motivo'].startswith('executor_modelo_desconhecido')" \
  --config "$EXEMPLO" --papel revisao --executor-modelo claude-opus-neon

# 16. Autorização da onda preserva filtro
rodar "autorização da onda descarta alias não autorizado" 0 \
  "d['escolhido']['alias'] == 'revisao-sol' and d['descartes'][0]['motivo'] == 'nao_autorizado_onda'" \
  --config "$EXEMPLO" --papel revisao --executor-alias implementacao-agy --autorizados "revisao-sol,revisao-fallback"

# 17. Planejamento complexo: Fable temporário, fallback permanente Astra High e Neon XHigh
rodar "planejamento complexo seleciona Fable quando disponível" 0 \
  "d['escolhido']['alias'] == 'planejamento-complexo' and d['escolhido']['modelo'] == 'claude-fable-5-2'" \
  --config "$EXEMPLO" --papel planejamento --complexidade alta

rodar "planejamento complexo sem Fable cai no fallback permanente Astra High" 0 \
  "d['escolhido']['alias'] == 'planejamento-astra' and d['escolhido']['modelo'] == 'gpt-6.3-astra' and d['escolhido']['esforco'] == 'high'" \
  --config "$EXEMPLO" --papel planejamento --complexidade alta --indisponivel planejamento-complexo=indisponivel

rodar "planejamento complexo sem Fable e sem Astra cai no fallback permanente Neon XHigh" 0 \
  "d['escolhido']['alias'] == 'planejamento-agy' and d['escolhido']['modelo'] == 'gemini-4-neon-xhigh' and d['escolhido']['esforco'] == ''" \
  --config "$EXEMPLO" --papel planejamento --complexidade alta \
  --indisponivel planejamento-complexo=indisponivel \
  --indisponivel planejamento-astra=cota_esgotada

# 18. Mescla com orquestrador.local.toml
cat >"$TMP/local.toml" <<'TOML'
[aliases.revisao-local]
harness = "codex"
modelo = "gpt-6-sol"
familia = "gpt"
esforco = "high"

[[selecao]]
papel = "revisao"
complexidade = "*"
risco = "*"
alias = "revisao-local"
fallback = ["revisao-fallback"]
TOML

rodar "mescla orquestrador.local.toml preservando validação de família" 0 \
  "d['escolhido']['alias'] == 'revisao-local' and d['escolhido']['esforco'] == 'high'" \
  --config "$EXEMPLO" --local-config "$TMP/local.toml" --papel revisao --executor-alias implementacao-agy

# 19. Regressão r1 (Sério): relógio UTC padrão reavalia cota vencida sem --agora (alias e grupo)
rodar "sem --agora: janela de alias vencida no relógio UTC padrão libera Astra" 0 \
  "d['escolhido']['alias'] == 'revisao-padrao' and d['descartes'] == []" \
  --config "$EXEMPLO" --papel revisao --executor-alias implementacao-agy \
  --indisponivel "revisao-padrao@2020-01-01T00:00:00Z"

rodar "sem --agora: janela de grupo de cota vencida no relógio UTC padrão libera Opus" 0 \
  "d['escolhido']['alias'] == 'revisao-fallback' and not any(x['motivo'] == 'cota_compartilhada_esgotada' for x in d['descartes'])" \
  --config "$TMP/cota-compartilhada.toml" --papel revisao --executor-alias implementacao-agy \
  --indisponivel "revisao-padrao@2099-01-01T00:00:00Z" \
  --cota-esgotada "claude-conta-a=2020-01-01T00:00:00Z"

rodar "sem --agora: janela futura no relógio UTC padrão mantém descarte" 0 \
  "d['escolhido']['alias'] == 'revisao-sol' and d['proximo_reavaliar_em'] == '2099-01-01T00:00:00Z'" \
  --config "$EXEMPLO" --papel revisao --executor-alias implementacao-agy \
  --indisponivel "revisao-padrao@2099-01-01T00:00:00Z"

# 20. Regressão r1 (Menor): valores vazios explícitos não pulam validação
rodar "--modelo-efetivo-pane vazio explícito barra envio (diferente de omitido)" 5 \
  "d['status'] == 'pane_divergente' and d['conferencia_pane']['motivo'] == 'modelo_pane_desconhecido'" \
  --config "$EXEMPLO" --papel revisao --executor-alias implementacao-agy --modelo-efetivo-pane ""

rodar "--agora vazio explícito falha com erro de uso" 2 \
  "d['status'] == 'erro_uso'" \
  --config "$EXEMPLO" --papel revisao --executor-alias implementacao-agy --agora ""

rodar "--revisor-ativo vazio explícito falha com erro de uso" 2 \
  "d['status'] == 'erro_uso'" \
  --config "$EXEMPLO" --papel revisao --executor-alias implementacao-agy --revisor-ativo ""

rodar "--escolha-avulsa vazio explícito é rejeitado" 4 \
  "d['status'] == 'par_invalido' and d['descartes'][0]['motivo'] == 'alias_inexistente'" \
  --config "$EXEMPLO" --papel revisao --executor-alias implementacao-agy --escolha-avulsa ""

rodar "--executor-modelo vazio explícito é rejeitado" 4 \
  "d['status'] == 'par_invalido' and d['motivo'] == 'executor_modelo_desconhecido:'" \
  --config "$EXEMPLO" --papel revisao --executor-modelo ""

rodar "--executor-alias vazio explícito é rejeitado" 4 \
  "d['status'] == 'par_invalido' and d['motivo'] == 'executor_alias_inexistente:'" \
  --config "$EXEMPLO" --papel revisao --executor-alias ""

rodar "--executor-familia vazio explícito é rejeitado" 4 \
  "d['status'] == 'par_invalido' and d['motivo'] == 'executor_familia_desconhecida:'" \
  --config "$EXEMPLO" --papel revisao --executor-familia ""

# 21. Regressão r1 (Menor): identificador inventado com substring conhecida é rejeitado; prefixo de provedor válido passa
rodar "identificador inventado mystery-neon-999 é rejeitado" 4 \
  "d['status'] == 'par_invalido' and d['motivo'] == 'executor_modelo_desconhecido:mystery-neon-999'" \
  --config "$EXEMPLO" --papel revisao --executor-modelo mystery-neon-999

rodar "identificador inventado fake-astra-1 é rejeitado" 4 \
  "d['status'] == 'par_invalido' and d['motivo'] == 'executor_modelo_desconhecido:fake-astra-1'" \
  --config "$EXEMPLO" --papel revisao --executor-modelo fake-astra-1

rodar "variante com prefixo de provedor (google/gemini-4-neon-medium) é reconhecida" 0 \
  "d['executor_familia'] == 'gemini' and d['escolhido']['alias'] == 'revisao-padrao'" \
  --config "$EXEMPLO" --papel revisao --executor-modelo google/gemini-4-neon-medium

rodar "variante com prefixo de provedor (openai/gpt-6.3-astra) separa família gpt" 0 \
  "d['executor_familia'] == 'gpt' and d['escolhido']['alias'] == 'revisao-agy'" \
  --config "$EXEMPLO" --papel revisao --executor-modelo openai/gpt-6.3-astra

# 22. Regressão r1 (Menor): conflito avulso preserva descartes das alternativas e proximo_reavaliar_em
rodar "conflito de escolha avulsa preserva descartes das alternativas e proximo_reavaliar_em" 4 \
  "d['status'] == 'conflito_escolha_avulsa' and d['exige_decisao_explicita'] is True and d['proximo_reavaliar_em'] == '2026-12-13T21:00:00Z' and any(x['alias'] == 'revisao-agy' and x['motivo'] == 'mesma_familia_executor' for x in d['descartes']) and any(x['alias'] == 'revisao-padrao' and x['motivo'] == 'cota_esgotada' for x in d['descartes'])" \
  --config "$EXEMPLO" --papel revisao --executor-alias implementacao-agy \
  --escolha-avulsa revisao-agy \
  --indisponivel "revisao-padrao@2026-12-13T21:00:00Z" \
  --agora "2026-12-13T20:00:00Z"

# 23. Regressão r1 (Menor): conflito de autorização em escolha avulsa exige decisão explícita
rodar "conflito de autorização em escolha avulsa sinaliza conflito_escolha_avulsa e exige_decisao_explicita" 4 \
  "d['status'] == 'conflito_escolha_avulsa' and d['exige_decisao_explicita'] is True and d['descartes'][0]['motivo'] == 'nao_autorizado_onda' and d['alternativas_validas'] == ['revisao-padrao']" \
  --config "$EXEMPLO" --papel revisao --executor-alias implementacao-agy \
  --escolha-avulsa revisao-sol --autorizados revisao-padrao

# 24. Disponibilidade por alias declarada no TOML (disponivel = false)
cat >"$TMP/disponibilidade-alias.toml" <<'TOML'
[aliases.revisao-padrao]
disponivel = false
TOML

rodar "alias marcado disponivel = false no TOML é descartado com indisponivel_config" 0 \
  "d['escolhido']['alias'] == 'revisao-sol' and d['descartes'][0]['alias'] == 'revisao-padrao' and d['descartes'][0]['motivo'] == 'indisponivel_config'" \
  --config "$EXEMPLO" --local-config "$TMP/disponibilidade-alias.toml" --papel revisao --executor-alias implementacao-agy

# 25. Regressão r2 (Sério): prefixo opencode-go/ real para DeepSeek e GLM (executores e cadeia Neon -> DeepSeek -> GLM)
cat >"$TMP/opencode-go.toml" <<'TOML'
[aliases.implementacao-padrao]
harness = "agy"
modelo = "gemini-4-neon-medium"
familia = "gemini"
esforco = ""

[aliases.implementacao-fallback]
harness = "opencode"
modelo = "opencode-go/deepseek-v4.1-flash"
familia = "deepseek"
esforco = "medium"

[aliases.implementacao-reserva]
harness = "opencode"
modelo = "opencode-go/glm-5.3-flash"
familia = "glm"
esforco = "medium"

[aliases.revisao-padrao]
harness = "codex"
modelo = "gpt-6.3-astra"
familia = "gpt"
esforco = "medium"

[[selecao]]
papel = "implementacao"
complexidade = "*"
risco = "*"
alias = "implementacao-padrao"
fallback = ["implementacao-fallback", "implementacao-reserva"]

[[selecao]]
papel = "revisao"
complexidade = "*"
risco = "*"
alias = "revisao-padrao"
fallback = []
TOML

rodar "opencode-go/ cadeia implementacao: sem Neon cai para DeepSeek" 0 \
  "d['escolhido']['alias'] == 'implementacao-fallback' and d['escolhido']['modelo'] == 'opencode-go/deepseek-v4.1-flash' and d['escolhido']['familia'] == 'deepseek'" \
  --config "$TMP/opencode-go.toml" --papel implementacao --indisponivel implementacao-padrao

rodar "opencode-go/ cadeia implementacao: sem Neon e sem DeepSeek cai para GLM" 0 \
  "d['escolhido']['alias'] == 'implementacao-reserva' and d['escolhido']['modelo'] == 'opencode-go/glm-5.3-flash' and d['escolhido']['familia'] == 'glm'" \
  --config "$TMP/opencode-go.toml" --papel implementacao \
  --indisponivel implementacao-padrao --indisponivel implementacao-fallback

rodar "opencode-go/deepseek-v4.1-flash como executor na revisão resolve deepseek e escolhe Astra" 0 \
  "d['executor_familia'] == 'deepseek' and d['escolhido']['alias'] == 'revisao-padrao'" \
  --config "$TMP/opencode-go.toml" --papel revisao --executor-alias implementacao-fallback

rodar "opencode-go/glm-5.3-flash como executor na revisão resolve glm e escolhe Astra" 0 \
  "d['executor_familia'] == 'glm' and d['escolhido']['alias'] == 'revisao-padrao'" \
  --config "$TMP/opencode-go.toml" --papel revisao --executor-alias implementacao-reserva

rodar "opencode-go/ com modelo desconhecido (opencode-go/mystery-99) continua rejeitado" 4 \
  "d['status'] == 'par_invalido' and d['motivo'] == 'executor_modelo_desconhecido:opencode-go/mystery-99'" \
  --config "$TMP/opencode-go.toml" --papel revisao --executor-modelo opencode-go/mystery-99

rodar "opencode-go/ com modelo inventado (opencode-go/mystery-deepseek-99) continua rejeitado" 4 \
  "d['status'] == 'par_invalido' and d['motivo'] == 'executor_modelo_desconhecido:opencode-go/mystery-deepseek-99'" \
  --config "$TMP/opencode-go.toml" --papel revisao --executor-modelo opencode-go/mystery-deepseek-99

# 26. Roadmap 2A (orq #141): Fixture pública sintética com 14 aliases, contrato JSON versionado e hash não sensível
FIXTURES="$DIR/tests/fixtures"
FIX14="$FIXTURES/orquestrador-14-aliases.toml"
FIX_LOCAL="$FIXTURES/orquestrador-local-sintetico.toml"
FIX_POL_DESC="$FIXTURES/politica-desconhecida.toml"

python3 - "$FIX14" "$SCRIPT" <<'PY'
import importlib.util, sys, tomllib
from pathlib import Path

cfg = tomllib.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
spec = importlib.util.spec_from_file_location("sel", sys.argv[2])
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)

aliases = cfg["aliases"]
assert len(aliases) == 14, f"esperado 14 aliases na fixture sintética, veio {len(aliases)}"
for nome, dados in aliases.items():
    info, erro = mod.validar_alias(nome, dados)
    assert erro is None and info is not None, f"alias inválido na fixture: {nome} -> {erro}"
PY
confere "fixture pública sintética tem 14 aliases válidos" $?

CONTRATO_OK="$TMP/contrato-r1.json"
rodar "emite contrato JSON versionado completo em stdout e --saida atômico (base inferida do projeto)" 0 \
  "d['versao_contrato'] == '1.0' and d['politica'] == 'separacao-familias-v1' and d['hash_politica'].startswith('sha256:') and len(d['hash_politica']) == 71 and d['onda'] == '434' and d['projeto'] == 'exemplo' and d['us'] == 'TG-141' and d['papel'] == 'revisao' and d['rodada'] == 1 and d['base'] == 'main' and d['sha'] == 'a1b2c3d' and d['escopo_autorizacao']['escopo'] == 'revisao_somente_leitura' and d['escolhido']['alias'] == 'revisao-padrao' and d['observado'] == {'conferido': True, 'modelo': 'gpt-6.3-astra', 'familia': 'gpt', 'divergencia': False, 'motivo': None} and d['bloqueia_apenas_despacho_afetado'] is False" \
  --config "$FIX14" --papel revisao --onda 434 --projeto exemplo --us TG-141 --rodada 1 \
  --sha a1b2c3d --escopo-autorizacao revisao_somente_leitura \
  --executor-alias implementacao-agy --modelo-efetivo-pane gpt-6.3-astra --saida "$CONTRATO_OK"

python3 - "$CONTRATO_OK" <<'PY'
import json, sys
from pathlib import Path
texto = Path(sys.argv[1]).read_text(encoding="utf-8")
d = json.loads(texto)
assert d["versao_contrato"] == "1.0"
for proibido in ("glab_config_dir", "/tmp/sintetico/glab", "/tmp/sintetico/repos", ".ai-memory.toml", "exemplo.usuario", "settings.json"):
    assert proibido not in texto, f"dado sensível/pessoal vazou no contrato: {proibido}"
PY
confere "contrato gravado em --saida não transporta credenciais, caminhos pessoais, prompts ou settings" $?

# 27. Hash da política é insensível a caminhos pessoais/identidades e sensível à configuração local
cat >"$TMP/sensivel-alterado.toml" <<'TOML'
politica = "separacao-familias-v1"

[coordenador]
artefatos = "/outro/caminho/pessoal/nao-sensivel-ao-hash"
taiga_responsavel_padrao = "outra.pessoa"

[autonomia]
modo_autonomo = true
transicoes_automaticas = ["Ready for test", "Waiting for deployment:testado", "Done:main", "Done:testado-main", "Done:config"]
merge_automatico = ["develop"]
acoes_automaticas = ["limpeza", "tirar-draft", "rebase-conflito", "par-padrao"]

[identidades.revisao]
glab_config_dir = "/caminho/privado/do/usuario/glab"

[projetos.exemplo]
caminho = "/caminho/privado/repo"
memoria_config = "/caminho/privado/.ai-memory.toml"
branch_base = "main"
TOML

python3 - "$FIX14" "$TMP/sensivel-alterado.toml" "$FIX_LOCAL" "$SCRIPT" <<'PY'
import json, subprocess, sys, tomllib
from pathlib import Path

base_txt = Path(sys.argv[1]).read_text(encoding="utf-8")
# Copia só aliases e selecao da fixture 14 para o arquivo com dados sensíveis alterados
base_cfg = tomllib.loads(base_txt)
alt_txt = Path(sys.argv[2]).read_text(encoding="utf-8")
# Acrescenta aliases e selecao idênticos aos da fixture 14
linhas = [alt_txt]
for nome, dados in base_cfg["aliases"].items():
    linhas.append(f"\n[aliases.{nome}]")
    for k, v in dados.items():
        if isinstance(v, bool):
            linhas.append(f"{k} = {'true' if v else 'false'}")
        else:
            linhas.append(f'{k} = "{v}"')
for sel in base_cfg["selecao"]:
    linhas.append("\n[[selecao]]")
    for k, v in sel.items():
        if isinstance(v, list):
            itens = ", ".join(f'"{x}"' for x in v)
            linhas.append(f"{k} = [{itens}]")
        else:
            linhas.append(f'{k} = "{v}"')
Path(sys.argv[2]).write_text("\n".join(linhas) + "\n", encoding="utf-8")

def rodar_json(args):
    out = subprocess.check_output([sys.argv[4], *args], text=True)
    return json.loads(out)

c1 = rodar_json(["--config", sys.argv[1], "--papel", "revisao", "--projeto", "exemplo", "--executor-alias", "implementacao-agy"])
c2 = rodar_json(["--config", sys.argv[2], "--papel", "revisao", "--projeto", "exemplo", "--executor-alias", "implementacao-agy"])
c3 = rodar_json(["--config", sys.argv[1], "--local-config", sys.argv[3], "--papel", "revisao", "--projeto", "exemplo", "--executor-alias", "implementacao-agy"])

assert c1["hash_politica"] == c2["hash_politica"], "hash mudou ao alterar apenas caminhos pessoais/identidades"
assert c1["hash_politica"] != c3["hash_politica"], "hash não mudou ao aplicar orquestrador.local.toml"
assert c3["escolhido"]["alias"] == "revisao-opencode-deepseek"
assert c3["escolhido"]["modelo"] == "opencode/deepseek-v3.2"
assert c3["escolhido"]["familia"] == "deepseek"
PY
confere "hash_politica ignora dados sensíveis/pessoais e muda com configuração local (incluindo ID OpenCode)" $?

# 28. Múltiplos executores do delta: família de QUALQUER executor do delta fica inelegível na revisão
rodar "múltiplos executores no delta (claude + gemini) descartam ambas famílias e escolhem gpt" 0 \
  "d['escolhido']['familia'] == 'gpt' and d['executor_familias'] == ['claude', 'gemini'] and d['executor_familia'] is None" \
  --config "$FIX14" --papel revisao --executor-alias implementacao-padrao --executor-alias implementacao-agy

rodar "múltiplos executores no delta (gpt + gemini + claude) pulam todas e caem para deepseek (opencode-go)" 0 \
  "d['escolhido']['alias'] == 'implementacao-deepseek' and d['escolhido']['familia'] == 'deepseek' and set(d['executor_familias']) == {'gpt', 'gemini', 'claude'}" \
  --config "$FIX14" --papel revisao \
  --executor-alias implementacao-codex \
  --executor-alias implementacao-agy \
  --executor-modelo claude-opus-5-5

rodar "múltiplos executores no delta invalidam revisor ativo que colida com qualquer executor" 0 \
  "d['acao'] == 'trocar' and d['escolhido']['alias'] == 'implementacao-deepseek' and d['descartes'][0]['revisor_ativo'] is True and d['descartes'][0]['motivo'] == 'mesma_familia_executor'" \
  --config "$FIX14" --papel revisao \
  --executor-alias implementacao-codex \
  --executor-alias implementacao-agy \
  --executor-alias implementacao-padrao \
  --revisor-ativo revisao-fallback

# 29. Diferenciação escolhido vs observado e bloqueio apenas do despacho afetado
CONTRATO_DIV="$TMP/contrato-divergente.json"
rodar "pane divergente registra escolhido vs observado e bloqueia apenas o despacho afetado" 5 \
  "d['status'] == 'pane_divergente' and d['escolhido']['modelo'] == 'gpt-6.3-astra' and d['observado'] == {'conferido': True, 'modelo': 'gpt-6-sol', 'familia': 'gpt', 'divergencia': True, 'motivo': 'modelo_pane_divergente'} and d['bloqueia_apenas_despacho_afetado'] is True and d['propagar_para_outras_us'] is False" \
  --config "$FIX14" --papel revisao --executor-alias implementacao-agy --modelo-efetivo-pane gpt-6-sol --saida "$CONTRATO_DIV"

# 30. Fable opcional no planejamento complexo sem depender de data fixa
rodar "planejamento complexo com Fable disponível em 2099 continua elegível (sem expiração por data fixa)" 0 \
  "d['escolhido']['alias'] == 'planejamento-complexo' and d['escolhido']['modelo'] == 'claude-fable-5-2'" \
  --config "$FIX14" --papel planejamento --complexidade alta --agora "2099-12-31T23:59:59Z"

cat >"$TMP/sem-fable.toml" <<'TOML'
[aliases.planejamento-astra]
harness = "codex"
modelo = "gpt-6.3-astra"
familia = "gpt"
esforco = "high"

[aliases.planejamento-agy]
harness = "agy"
modelo = "gemini-4-neon-xhigh"
familia = "gemini"
esforco = ""

[[selecao]]
papel = "planejamento"
complexidade = "alta"
risco = "*"
alias = "planejamento-complexo"
fallback = ["planejamento-astra", "planejamento-agy"]
TOML

rodar "planejamento complexo com Fable ausente do TOML cai para Astra High e Neon XHigh" 0 \
  "d['escolhido']['alias'] == 'planejamento-astra' and d['descartes'][0]['alias'] == 'planejamento-complexo' and d['descartes'][0]['motivo'] == 'alias_inexistente'" \
  --config "$TMP/sem-fable.toml" --papel planejamento --complexidade alta

# 31. Política desconhecida (TOML e CLI)
rodar "política desconhecida no TOML falha com erro_config (rc 2)" 2 \
  "d['status'] == 'erro_config' and d['motivo'] == 'politica_desconhecida'" \
  --config "$FIX_POL_DESC" --papel implementacao

rodar "política desconhecida via --politica falha com erro_config (rc 2)" 2 \
  "d['status'] == 'erro_config' and d['motivo'] == 'politica_desconhecida'" \
  --config "$FIX14" --politica outra-politica --papel implementacao

# 32. Campo ausente no TOML (harness_ausente) e no contrato (--validar-contrato)
cat >"$TMP/sem-harness.toml" <<'TOML'
[aliases.sem-harness]
modelo = "gpt-6.3-astra"
familia = "gpt"
esforco = "medium"

[aliases.valido]
harness = "codex"
modelo = "gpt-6-sol"
familia = "gpt"
esforco = "medium"

[[selecao]]
papel = "revisao"
complexidade = "*"
risco = "*"
alias = "sem-harness"
fallback = ["valido"]
TOML

rodar "alias com campo harness ausente é descartado com harness_ausente" 0 \
  "d['escolhido']['alias'] == 'valido' and d['descartes'][0]['motivo'] == 'harness_ausente'" \
  --config "$TMP/sem-harness.toml" --papel revisao --executor-modelo gemini-4-neon-medium

rodar "--validar-contrato aceita contrato válido com SHA e política conferidos" 0 \
  "d['status'] == 'contrato_valido' and d['sha'] == 'a1b2c3d'" \
  --validar-contrato "$CONTRATO_OK" --sha a1b2c3d --config "$FIX14" --modelo-efetivo-pane gpt-6.3-astra

# Remover campo obrigatório do contrato
python3 - "$CONTRATO_OK" "$TMP/contrato-campo-ausente.json" <<'PY'
import json, sys
from pathlib import Path
d = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
del d["hash_politica"]
Path(sys.argv[2]).write_text(json.dumps(d), encoding="utf-8")
PY
rodar "--validar-contrato detecta campo ausente (hash_politica)" 2 \
  "d['status'] == 'contrato_invalido' and d['motivo'] == 'campo_ausente' and 'hash_politica' in d['campos_ausentes']" \
  --validar-contrato "$TMP/contrato-campo-ausente.json"

# Inserir campo proibido (prompt / token / settings_json)
python3 - "$CONTRATO_OK" "$TMP/contrato-campo-proibido.json" <<'PY'
import json, sys
from pathlib import Path
d = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
d["prompt"] = "texto de prompt nao permitido"
Path(sys.argv[2]).write_text(json.dumps(d), encoding="utf-8")
PY
rodar "--validar-contrato rejeita campo proibido (prompt)" 2 \
  "d['status'] == 'contrato_invalido' and d['motivo'] == 'campo_proibido_no_contrato' and 'prompt' in d['campos_proibidos']" \
  --validar-contrato "$TMP/contrato-campo-proibido.json"

rodar "--validar-contrato rejeita contrato gravado com pane_divergente" 5 \
  "d['status'] == 'pane_divergente'" \
  --validar-contrato "$CONTRATO_DIV"

# 33. Alteração de SHA (na emissão e na validação) e alteração de política
rodar "alteração de SHA na emissão (--sha != --sha-esperado) bloqueia com sha_alterado (rc 6)" 6 \
  "d['status'] == 'sha_alterado' and d['sha'] == 'deadbee' and d['sha_esperado'] == 'a1b2c3d' and d['bloqueia_apenas_despacho_afetado'] is True" \
  --config "$FIX14" --papel revisao --executor-alias implementacao-agy --sha deadbee --sha-esperado a1b2c3d

rodar "alteração de SHA em --validar-contrato bloqueia com sha_alterado (rc 6)" 6 \
  "d['status'] == 'sha_alterado' and d['sha_contrato'] == 'a1b2c3d' and d['sha_atual'] == 'deadbee'" \
  --validar-contrato "$CONTRATO_OK" --sha deadbee

rodar "alteração de política em --validar-contrato (--local-config diferente) bloqueia com politica_alterada (rc 6)" 6 \
  "d['status'] == 'politica_alterada' and d['bloqueia_apenas_despacho_afetado'] is True" \
  --validar-contrato "$CONTRATO_OK" --config "$FIX14" --local-config "$FIX_LOCAL"

rodar "--sha com formato inválido falha com erro_uso (rc 2)" 2 \
  "d['status'] == 'erro_uso'" \
  --config "$FIX14" --papel implementacao --sha "nao-eh-sha!"

# 34. IDs de OpenCode cruzados/inventados continuam rejeitados
rodar "opencode-go/deepseek-v3-neon (família cruzada) é rejeitado" 4 \
  "d['status'] == 'par_invalido' and d['motivo'] == 'executor_modelo_desconhecido:opencode-go/deepseek-v3-neon'" \
  --config "$FIX14" --papel revisao --executor-modelo opencode-go/deepseek-v3-neon

rodar "opencode-go/glm-5-astra (família cruzada) é rejeitado" 4 \
  "d['status'] == 'par_invalido' and d['motivo'] == 'executor_modelo_desconhecido:opencode-go/glm-5-astra'" \
  --config "$FIX14" --papel revisao --executor-modelo opencode-go/glm-5-astra

# 35. Regressões r1 (orq #141): ida e volta em duas etapas (observado real, divergente, ausente), identificação, base alterada e escopo incoerente
CONTRATO_DUAS_ETAPAS="$TMP/contrato-duas-etapas.json"
rodar "r2 etapa 1: gera contrato sem --modelo-efetivo-pane (observado ainda não conferido)" 0 \
  "d['status'] == 'selecionado' and d['observado'] == {'conferido': False, 'modelo': None, 'familia': None, 'divergencia': False, 'motivo': None}" \
  --config "$FIX14" --papel revisao --executor-familia gemini \
  --onda 434 --projeto exemplo --us 141 --rodada 1 --sha eeeae0ce2d259406ca6ce3d8b59ddf4c42ebe6bc \
  --saida "$CONTRATO_DUAS_ETAPAS"

rodar "r2 etapa 2 (Sério): --validar-contrato com --modelo-efetivo-pane registra modelo real e família no sucesso" 0 \
  "d['status'] == 'contrato_valido' and d['base'] == 'main' and d['observado'] == {'conferido': True, 'modelo': 'gpt-6.3-astra', 'familia': 'gpt', 'divergencia': False, 'motivo': None}" \
  --validar-contrato "$CONTRATO_DUAS_ETAPAS" --config "$FIX14" \
  --sha eeeae0ce2d259406ca6ce3d8b59ddf4c42ebe6bc --modelo-efetivo-pane gpt-6.3-astra

rodar "r2 etapa 2 sem --modelo-efetivo-pane preserva observado anterior (não conferido)" 0 \
  "d['status'] == 'contrato_valido' and d['observado'] == {'conferido': False, 'modelo': None, 'familia': None, 'divergencia': False, 'motivo': None}" \
  --validar-contrato "$CONTRATO_DUAS_ETAPAS" --config "$FIX14" \
  --sha eeeae0ce2d259406ca6ce3d8b59ddf4c42ebe6bc

rodar "r2 etapa 2 com modelo divergente no pane barra com pane_divergente (rc 5)" 5 \
  "d['status'] == 'pane_divergente' and d['observado'] == {'conferido': True, 'modelo': 'gpt-6-sol', 'familia': 'gpt', 'divergencia': True, 'motivo': 'modelo_pane_divergente'}" \
  --validar-contrato "$CONTRATO_DUAS_ETAPAS" --config "$FIX14" \
  --sha eeeae0ce2d259406ca6ce3d8b59ddf4c42ebe6bc --modelo-efetivo-pane gpt-6-sol

rodar "r2 etapa 2 com modelo da mesma família do executor no pane barra (rc 5)" 5 \
  "d['status'] == 'pane_divergente' and d['observado'] == {'conferido': True, 'modelo': 'gemini-4-neon-high', 'familia': 'gemini', 'divergencia': True, 'motivo': 'modelo_pane_mesma_familia_executor'}" \
  --validar-contrato "$CONTRATO_DUAS_ETAPAS" --config "$FIX14" \
  --sha eeeae0ce2d259406ca6ce3d8b59ddf4c42ebe6bc --modelo-efetivo-pane gemini-4-neon-high

rodar "r2 etapa 2 com modelo ausente/vazio no pane barra com modelo_pane_desconhecido (rc 5)" 5 \
  "d['status'] == 'pane_divergente' and d['observado'] == {'conferido': True, 'modelo': None, 'familia': None, 'divergencia': True, 'motivo': 'modelo_pane_desconhecido'}" \
  --validar-contrato "$CONTRATO_DUAS_ETAPAS" --config "$FIX14" \
  --sha eeeae0ce2d259406ca6ce3d8b59ddf4c42ebe6bc --modelo-efetivo-pane ""

# Menor 1: contrato sem identificação do despacho é recusado na validação; SHA opcional continua válido
CONTRATO_SEM_ID="$TMP/contrato-sem-id.json"
rodar "r2 consulta simples sem identificação do despacho continua permitida na emissão" 0 \
  "d['status'] == 'selecionado' and d['onda'] is None and d['projeto'] is None and d['us'] is None and d['rodada'] is None and d['base'] is None" \
  --config "$FIX14" --papel revisao --executor-familia gemini --saida "$CONTRATO_SEM_ID"

rodar "r2 (Menor 1): --validar-contrato recusa contrato sem identificação do despacho" 2 \
  "d['status'] == 'contrato_invalido' and d['motivo'] == 'identificacao_despacho_invalida' and set(d['campos_invalidos']) == {'onda', 'projeto', 'us', 'base', 'rodada'}" \
  --validar-contrato "$CONTRATO_SEM_ID"

CONTRATO_SEM_SHA="$TMP/contrato-sem-sha.json"
rodar "r2 contrato com identificação completa e sem SHA passa em --validar-contrato" 0 \
  "d['status'] == 'selecionado' and d['sha'] is None" \
  --config "$FIX14" --papel implementacao --onda 434 --projeto exemplo --us TG-141 --rodada 1 \
  --saida "$CONTRATO_SEM_SHA"

rodar "r2 --validar-contrato aceita contrato completo com SHA ausente (opcional)" 0 \
  "d['status'] == 'contrato_valido' and d['sha'] is None and d['base'] == 'main'" \
  --validar-contrato "$CONTRATO_SEM_SHA" --config "$FIX14"

# Menor 2: troca da base inferida na configuração local é detectada; --base explícita é respeitada
cat >"$TMP/local-base-develop.toml" <<'TOML'
[projetos.exemplo]
branch_base = "develop"
TOML

rodar "r2 (Menor 2): troca de branch_base inferida no local-config retorna base_alterada (rc 6)" 6 \
  "d['status'] == 'base_alterada' and d['base_contrato'] == 'main' and d['base_atual'] == 'develop' and d['bloqueia_apenas_despacho_afetado'] is True" \
  --validar-contrato "$CONTRATO_DUAS_ETAPAS" --config "$FIX14" --local-config "$TMP/local-base-develop.toml" \
  --sha eeeae0ce2d259406ca6ce3d8b59ddf4c42ebe6bc

CONTRATO_BASE_EXPLICITA="$TMP/contrato-base-explicita.json"
rodar "r2 emite contrato com --base explícita (staging)" 0 \
  "d['status'] == 'selecionado' and d['base'] == 'staging'" \
  --config "$FIX14" --papel implementacao --onda 434 --projeto exemplo --us TG-141 --rodada 1 --base staging \
  --saida "$CONTRATO_BASE_EXPLICITA"

rodar "r2 (Menor 2): --validar-contrato com --base explícita igual respeita a escolha explícita" 0 \
  "d['status'] == 'contrato_valido' and d['base'] == 'staging'" \
  --validar-contrato "$CONTRATO_BASE_EXPLICITA" --config "$FIX14" --base staging

rodar "r2 (Menor 2): --validar-contrato com --base explícita diferente retorna base_alterada (rc 6)" 6 \
  "d['status'] == 'base_alterada' and d['base_contrato'] == 'staging' and d['base_atual'] == 'main'" \
  --validar-contrato "$CONTRATO_BASE_EXPLICITA" --config "$FIX14" --base main

# Menor 3: escopo incoerente com seleção (aliases_autorizados) e com autonomia configurada é recusado
python3 - "$CONTRATO_DUAS_ETAPAS" "$TMP/contrato-escopo-aliases.json" "$TMP/contrato-escopo-merge.json" <<'PY'
import json, sys
from pathlib import Path

base = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))

d1 = json.loads(json.dumps(base))
d1["escopo_autorizacao"]["aliases_autorizados"] = []
Path(sys.argv[2]).write_text(json.dumps(d1), encoding="utf-8")

d2 = json.loads(json.dumps(base))
d2["escopo_autorizacao"]["merge_automatico"] = ["main"]
Path(sys.argv[3]).write_text(json.dumps(d2), encoding="utf-8")
PY

rodar "r2 (Menor 3): escolhido fora de aliases_autorizados é recusado como contrato_invalido (rc 2)" 2 \
  "d['status'] == 'contrato_invalido' and d['motivo'] == 'escopo_autorizacao_incompativel'" \
  --validar-contrato "$TMP/contrato-escopo-aliases.json" --config "$FIX14"

rodar "r2 (Menor 3): merge_automatico adulterado para ['main'] é recusado mesmo com hash intacto (rc 2)" 2 \
  "d['status'] == 'contrato_invalido' and d['motivo'] == 'escopo_autorizacao_incompativel' and 'merge_automatico' in d['campos_divergentes']" \
  --validar-contrato "$TMP/contrato-escopo-merge.json" --config "$FIX14"

# Modelos Claude no agy com sufixo de esforço (-low/-medium/-high/-xhigh)
cat >"$TMP/agy-claude-esforco.toml" <<'TOML'
[aliases.implementacao-agy-opus]
harness = "agy"
modelo = "claude-opus-5-5-medium"
esforco = ""
familia = "claude"
cota_grupo = "agy-claude-gpt"

[aliases.implementacao-agy-sonnet]
harness = "agy"
modelo = "claude-sonnet-5-5-high"
esforco = ""
familia = "claude"

[aliases.implementacao-agy-opus-invalido]
harness = "agy"
modelo = "claude-opus-5-5-ultra"
esforco = ""
familia = "claude"

[aliases.implementacao-agy-opus-com-esforco]
harness = "agy"
modelo = "claude-opus-5-5-medium"
esforco = "medium"
familia = "claude"

[aliases.implementacao-fallback]
harness = "open-code"
modelo = "opencode-go/deepseek-v4.1-flash"
esforco = "high"
familia = "deepseek"

[aliases.revisao-claude-opus]
harness = "claude-code"
modelo = "claude-opus-5-5"
esforco = "medium"
familia = "claude"

[aliases.revisao-padrao]
harness = "codex"
modelo = "gpt-6.3-astra"
esforco = "medium"
familia = "gpt"

[[selecao]]
papel = "implementacao"
complexidade = "*"
risco = "recorrencia-tecnica"
alias = "implementacao-agy-opus"
fallback = ["implementacao-fallback"]

[[selecao]]
papel = "revisao"
complexidade = "*"
risco = "*"
alias = "revisao-claude-opus"
fallback = ["revisao-padrao"]
TOML

rodar "agy claude-opus-5-5-medium é reconhecido como família claude em recorrencia-tecnica" 0 \
  "d['status'] == 'selecionado' and d['escolhido']['alias'] == 'implementacao-agy-opus' and d['escolhido']['modelo'] == 'claude-opus-5-5-medium' and d['escolhido']['familia'] == 'claude'" \
  --config "$TMP/agy-claude-esforco.toml" --papel implementacao --risco recorrencia-tecnica

rodar "agy claude-opus-5-5-medium com cota_grupo esgotada cai para implementacao-fallback com motivo cota_compartilhada_esgotada" 0 \
  "d['status'] == 'selecionado' and d['escolhido']['alias'] == 'implementacao-fallback' and any(x['alias'] == 'implementacao-agy-opus' and x['motivo'] == 'cota_compartilhada_esgotada' and x['reavaliar_em'] == '2026-12-29T17:05:00-03:00' for x in d['descartes'])" \
  --config "$TMP/agy-claude-esforco.toml" --papel implementacao --risco recorrencia-tecnica \
  --agora "2026-12-25T18:00:00Z" \
  --cota-esgotada "agy-claude-gpt=2026-12-29T17:05:00-03:00"

rodar "executor agy claude-opus-5-5-medium descarta revisor da mesma família claude e escolhe gpt" 0 \
  "d['status'] == 'selecionado' and d['escolhido']['alias'] == 'revisao-padrao' and d['executor_familias'] == ['claude'] and any(x['alias'] == 'revisao-claude-opus' and x['motivo'] == 'mesma_familia_executor' for x in d['descartes'])" \
  --config "$TMP/agy-claude-esforco.toml" --papel revisao --executor-alias implementacao-agy-opus

rodar "executor agy claude-sonnet-5-5-high também é aceito como família claude" 0 \
  "d['status'] == 'selecionado' and d['escolhido']['alias'] == 'revisao-padrao' and d['executor_familias'] == ['claude']" \
  --config "$TMP/agy-claude-esforco.toml" --papel revisao --executor-alias implementacao-agy-sonnet

rodar "sufixo de esforço inválido em claude (claude-opus-5-5-ultra) continua recusado como modelo_desconhecido" 4 \
  "any(x['alias'] == 'implementacao-agy-opus-invalido' and x['motivo'] == 'modelo_desconhecido' for x in d['descartes'])" \
  --config "$TMP/agy-claude-esforco.toml" --papel implementacao --escolha-avulsa implementacao-agy-opus-invalido

rodar "agy com claude-opus-5-5-medium e esforco preenchido continua recusado como esforco_invalido_agy" 4 \
  "any(x['alias'] == 'implementacao-agy-opus-com-esforco' and x['motivo'] == 'esforco_invalido_agy' for x in d['descartes'])" \
  --config "$TMP/agy-claude-esforco.toml" --papel implementacao --escolha-avulsa implementacao-agy-opus-com-esforco

# Regressão local (2026-12-27): família kimi-k3 (Kimi K3.2 Flash) e separação com DeepSeek
cat >"$TMP/kimi.toml" <<'TOML'
[aliases.exec-deepseek]
harness = "open-code"
modelo = "opencode-go/deepseek-v4.1-flash"
esforco = "high"
familia = "deepseek"

[aliases.rev-kimi]
harness = "open-code"
modelo = "opencode-go/kimi-k3.2-flash"
esforco = "low"
familia = "kimi-k3"

[[selecao]]
papel = "implementacao"
complexidade = "*"
risco = "*"
alias = "exec-deepseek"
fallback = []

[[selecao]]
papel = "revisao"
complexidade = "*"
risco = "*"
alias = "rev-kimi"
fallback = []
TOML

rodar "revisor kimi-k3 aceito com executor deepseek" 0 \
  "d['status'] == 'selecionado' and d['escolhido']['alias'] == 'rev-kimi' and d['escolhido']['familia'] == 'kimi-k3'" \
  --config "$TMP/kimi.toml" --papel revisao --escolha-avulsa rev-kimi \
  --executor-alias exec-deepseek --executor-familia deepseek --executor-modelo opencode-go/deepseek-v4.1-flash

rodar "revisor kimi-k3 recusado quando executor também é kimi-k3" 4 \
  "d['status'] == 'conflito_escolha_avulsa' and any(x['motivo'] == 'mesma_familia_executor' for x in d['descartes'])" \
  --config "$TMP/kimi.toml" --papel revisao --escolha-avulsa rev-kimi \
  --executor-modelo opencode-go/kimi-k3.2-flash

printf '\nTotal: %d, falhas: %d\n' "$TOTAL" "$FALHAS"
[ "$FALHAS" -eq 0 ]
