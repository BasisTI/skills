#!/bin/bash
# Testes de scripts/registrar-recorrencia.sh (US #145).

set -euo pipefail

AQUI=$(cd "${BASH_SOURCE[0]%/*}" && pwd)
SCRIPT="$AQUI/../registrar-recorrencia.sh"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

FAKEBIN="$TMP/bin"
PEND_DIR="$TMP/pendencias"
STATE="$TMP/state"
mkdir -p "$FAKEBIN" "$PEND_DIR" "$STATE"
export PATH="$FAKEBIN:$PATH"
export TEST_STATE="$STATE"

cat >"$FAKEBIN/orq" <<'EOF'
#!/bin/bash
if [ "$1" = "us" ] && [ "$2" = "pr-aprovar" ]; then
  if [ -f "$TEST_STATE/replay_ignorado_vigente" ]; then
    echo '{"pr_url":"https://github.com/BasisTI/skills/pull/100","sha":"aaaaaaa1111111","rodada":2,"versao":1,"vigente":true,"replay_ignorado":true}'
    exit 0
  fi
  if [ -f "$TEST_STATE/replay_ignorado" ]; then
    echo '{"pr_url":"https://github.com/BasisTI/skills/pull/100","sha":"aaaaaaa1111111","rodada":1,"versao":1,"vigente":false,"replay_ignorado":true}'
    exit 0
  fi
  echo '{"pr_url":"https://github.com/BasisTI/skills/pull/100","sha":"aaaaaaa1111111","rodada":9,"versao":1,"vigente":true}'
  exit 0
fi
if [ "$1" = "us" ] && [ "$2" = "achado" ]; then
  if [ -f "$TEST_STATE/pr_aprovada" ]; then
    echo '{"error":{"code":"pr_ja_aprovada_mesmo_sha","cause":"PR já aprovada"}}'
    exit 1
  fi
  n=$(cat "$TEST_STATE/count" 2>/dev/null || echo 0)
  n=$((n + 1))
  echo "$n" >"$TEST_STATE/count"
  # Extrai --pr e normaliza (remove /files) como a Central real faz
  pr_raw=""
  prev=""
  for a in "$@"; do
    [ "$prev" = "--pr" ] && pr_raw="$a"
    prev="$a"
  done
  pr_norm=$(printf '%s' "$pr_raw" | sed -E 's#(/pull/[0-9]+)/.*$#\1#')
  seq=$(cat "$TEST_STATE/esc_seq" 2>/dev/null || echo 1)
  acao="corrigir_caso"
  [ "$n" -eq 2 ] && acao="corrigir_classe_com_matriz"
  [ "$n" -ge 3 ] && acao="interromper_e_decidir"
  printf '{"achado":{"rodada":%d,"ciclo":1,"pr_url":"%s","classe_causa":"aceite_indevido_ci"},"avaliacao":{"opcoes":[{"id":1,"titulo":"Redesenhar agora","descricao":"Redesenhar agora.","acao":"resolver_episodio","recomendada":true},{"id":2,"titulo":"Adiar a decisão","descricao":"Avaliar depois.","acao":"adiar","recomendada":false}],"pr_url":"%s","ocorrencias_rodadas":%d,"acao":"%s","variantes_anteriores":["r1: checks homonimos","r3: resposta parcial","r5: reinicio"],"modelos_envolvidos":["gemini-4-neon-medium","claude-opus-5-5"],"decisao_unica":{"sequencia":%d,"escalada_codigo":"esc-orq-143-c1-abc123-aceite_indevido_ci-e%d"}}}\n' "$n" "$pr_norm" "$pr_norm" "$n" "$acao" "$seq" "$seq"
  exit 0
fi
exit 1
EOF
chmod +x "$FAKEBIN/orq"

falhas=0

# 1ª ocorrência -> corrigir_caso
out1=$("$SCRIPT" --us orq/143 --rodada 1 --pr https://github.com/BasisTI/orq/pull/76 --classe aceite_indevido_ci --severidade bloqueante --variante "checks homonimos" --pendencias-dir "$PEND_DIR")
if [ "$(jq -r '.sinal' <<<"$out1")" = "corrigir_caso" ] && [ "$(ls -A "$PEND_DIR" | wc -l)" -eq 0 ]; then
  echo "ok   1ª ocorrência -> corrigir_caso sem abrir pendência"
else
  echo "FAIL 1ª ocorrência: $out1"
  falhas=$((falhas + 1))
fi

# 2ª ocorrência -> corrigir_classe_com_matriz
out2=$("$SCRIPT" --us orq/143 --rodada 3 --pr https://github.com/BasisTI/orq/pull/76 --classe aceite_indevido_ci --severidade bloqueante --variante "resposta parcial" --regressao --pendencias-dir "$PEND_DIR")
if [ "$(jq -r '.sinal' <<<"$out2")" = "corrigir_classe_com_matriz" ]; then
  echo "ok   2ª ocorrência -> corrigir_classe_com_matriz"
else
  echo "FAIL 2ª ocorrência: $out2"
  falhas=$((falhas + 1))
fi

# 3ª ocorrência -> interromper_e_decidir + cria arquivo único de pendência Markdown completa
out3=$("$SCRIPT" --us orq/143 --rodada 5 --pr https://github.com/BasisTI/orq/pull/76 --classe aceite_indevido_ci --severidade bloqueante --variante "reinicio" --falso-aceite --pendencias-dir "$PEND_DIR")
arq=$(jq -r '.pendencia_arquivo' <<<"$out3")
if [ "$(jq -r '.sinal' <<<"$out3")" = "interromper_e_decidir" ] && [ -f "$arq" ] && grep -q "## Contexto" "$arq" && grep -q "## Recomendação" "$arq" && grep -q "## Evidências" "$arq" && grep -q "descricao: Avaliar depois." "$arq" && grep -q "acao: adiar" "$arq"; then
  echo "ok   3ª ocorrência -> interromper_e_decidir e cria pendência Markdown completa"
else
  echo "FAIL 3ª ocorrência: $out3"
  falhas=$((falhas + 1))
fi

# 4ª ocorrência -> não cria segunda pendência (idempotente)
out4=$("$SCRIPT" --us orq/143 --rodada 6 --pr https://github.com/BasisTI/orq/pull/76 --classe aceite_indevido_ci --severidade serio --variante "quarta" --pendencias-dir "$PEND_DIR")
if [ "$(ls -1 "$PEND_DIR"/*.md | wc -l)" -eq 1 ]; then
  echo "ok   4ª ocorrência preserva única pendência"
else
  echo "FAIL criou mais de uma pendência"
  falhas=$((falhas + 1))
fi

# S5: mesma US, mesmo número #76 e mesma classe, mas OUTRO repositório (BasisTI/skills#76) -> slug distinto!
out5=$("$SCRIPT" --us orq/143 --rodada 5 --pr https://github.com/BasisTI/skills/pull/76 --classe aceite_indevido_ci --severidade bloqueante --variante "skills-var" --pendencias-dir "$PEND_DIR")
arq5=$(jq -r '.pendencia_arquivo' <<<"$out5")
if [ -f "$arq5" ] && [ "$arq5" != "$arq" ] && [ "$(ls -1 "$PEND_DIR"/*.md | wc -l)" -eq 2 ]; then
  echo "ok   S5: PR #76 de outro repositório gera arquivo de pendência distinto (sem colisão)"
else
  echo "FAIL S5: colisão de slug entre BasisTI/orq#76 e BasisTI/skills#76 ($arq vs $arq5)"
  falhas=$((falhas + 1))
fi

# S5 R3: URL com sufixo /files normalizada pela API gera EXATAMENTE o mesmo arquivo (sem duplicar!)
out_files=$("$SCRIPT" --us orq/143 --rodada 5 --pr https://github.com/BasisTI/orq/pull/76/files --classe aceite_indevido_ci --severidade bloqueante --variante "var-files" --pendencias-dir "$PEND_DIR")
arq_files=$(jq -r '.pendencia_arquivo' <<<"$out_files")
if [ "$arq_files" = "$arq" ] && [ "$(ls -1 "$PEND_DIR"/*.md | wc -l)" -eq 2 ]; then
  echo "ok   S5 R3: URL com /files usa identidade canônica da API e preserva arquivo único"
else
  echo "FAIL S5 R3: URL com /files gerou arquivo diferente ($arq_files vs $arq)"
  falhas=$((falhas + 1))
fi

# Aprovar PR e recusar reabertura no mesmo SHA
out_ap=$("$SCRIPT" --aprovar-pr --us orq/143 --rodada 9 --pr https://github.com/BasisTI/skills/pull/100 --sha aaaaaaa1111111)
if [ "$(jq -r '.sinal' <<<"$out_ap")" = "pr_aprovada" ]; then
  echo "ok   --aprovar-pr registra aprovação da PR no SHA"
else
  echo "FAIL --aprovar-pr: $out_ap"
  falhas=$((falhas + 1))
fi

touch "$STATE/pr_aprovada"
rc_re=0
out_re=$("$SCRIPT" --us orq/143 --rodada 10 --pr https://github.com/BasisTI/skills/pull/100 --classe qualquer --severidade serio --variante "reabrir" --sha aaaaaaa1111111) || rc_re=$?
if [ "$rc_re" -eq 3 ] && [ "$(jq -r '.sinal' <<<"$out_re")" = "pr_ja_aprovada_mesmo_sha" ]; then
  echo "ok   PR aprovada no mesmo SHA recusa reabertura (saída 3)"
else
  echo "FAIL reabertura PR aprovada: rc=$rc_re out=$out_re"
  falhas=$((falhas + 1))
fi

# S5 R4 (reaberta): episódio 2 (sequencia=2) gera NOVO arquivo distinto do episódio 1 e inclui escalada_codigo!
rm -f "$STATE/pr_aprovada"
echo 2 >"$STATE/esc_seq"
out_e2=$("$SCRIPT" --us orq/143 --rodada 6 --pr https://github.com/BasisTI/orq/pull/76 --classe aceite_indevido_ci --severidade bloqueante --variante "nova escalada" --pendencias-dir "$PEND_DIR")
arq_e2=$(jq -r '.pendencia_arquivo' <<<"$out_e2")
if [ -f "$arq_e2" ] && [ "$arq_e2" != "$arq" ] && grep -q "esc-orq-143-c1-abc123-aceite_indevido_ci-e2" "$arq_e2"; then
  echo "ok   S5 R4: nova escalada (episódio 2) gera arquivo próprio com escalada_codigo distinto"
else
  echo "FAIL S5 R4: esperava arquivo distinto com escalada_codigo e2 ($arq vs $arq_e2)"
  falhas=$((falhas + 1))
fi
echo 1 >"$STATE/esc_seq"

# S7 R6: replay ignorado (vigente=false) devolve sinal replay_ignorado e NUNCA pr_aprovada!
touch "$STATE/replay_ignorado"
out_rep=$("$SCRIPT" --aprovar-pr --us orq/143 --rodada 1 --pr https://github.com/BasisTI/skills/pull/100 --sha aaaaaaa1111111)
rm -f "$STATE/replay_ignorado"
if [ "$(jq -r '.sinal' <<<"$out_rep")" = "replay_ignorado" ] && [ "$(jq -r '.vigente' <<<"$out_rep")" = "false" ]; then
  echo "ok   S7 R6: replay ignorado devolve sinal replay_ignorado e vigente=false"
else
  echo "FAIL S7 R6: esperava sinal=replay_ignorado vigente=false, veio $out_rep"
  falhas=$((falhas + 1))
fi

# S7 R7: replay ignorado quando aprovação continua vigente (igualsha) devolve vigente=true (coerente com resultado.vigente)!
touch "$STATE/replay_ignorado_vigente"
out_rep_vig=$("$SCRIPT" --aprovar-pr --us orq/143 --rodada 1 --pr https://github.com/BasisTI/skills/pull/100 --sha aaaaaaa1111111)
rm -f "$STATE/replay_ignorado_vigente"
if [ "$(jq -r '.sinal' <<<"$out_rep_vig")" = "replay_ignorado" ] && [ "$(jq -r '.vigente' <<<"$out_rep_vig")" = "true" ]; then
  echo "ok   S7 R7: replay ignorado com aprovação vigente devolve vigente=true coerente com resultado.vigente"
else
  echo "FAIL S7 R7: esperava sinal=replay_ignorado vigente=true, veio $out_rep_vig"
  falhas=$((falhas + 1))
fi

if [ "$falhas" -gt 0 ]; then
  echo "FALHOU: $falhas caso(s)"
  exit 1
fi
echo "OK: todos os casos de registrar-recorrencia.sh passaram"
