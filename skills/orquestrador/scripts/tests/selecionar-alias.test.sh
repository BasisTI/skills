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

printf '\nTotal: %d, falhas: %d\n' "$TOTAL" "$FALHAS"
[ "$FALHAS" -eq 0 ]
