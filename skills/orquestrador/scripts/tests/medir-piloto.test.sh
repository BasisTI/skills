#!/bin/bash
# Testes de scripts/medir-piloto.py (US orq #155).

set -euo pipefail

AQUI=$(cd "${BASH_SOURCE[0]%/*}" && pwd)
SKILL_DIR=$(cd "$AQUI/../.." && pwd)
SCRIPT="$SKILL_DIR/scripts/medir-piloto.py"
EXEMPLO_DIR="$SKILL_DIR/assets/piloto-medicao-exemplo"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

falhas=0

assert_eq() {
  local nome="$1" obtido="$2" esperado="$3"
  if [ "$obtido" = "$esperado" ]; then
    echo "ok   $nome"
  else
    echo "FAIL $nome (obtido='$obtido' esperado='$esperado')"
    falhas=$((falhas + 1))
  fi
}

# 1. Reprodução das ondas 435 e 436 (#143=21, #144=17, #145=14, 49 devoluções, mediana 17)
OUT_BASE=$(python3 "$SCRIPT" \
  --metricas "$EXEMPLO_DIR/metricas-onda-435.json" \
  --metricas "$EXEMPLO_DIR/metricas-onda-436.json" \
  --complemento "$EXEMPLO_DIR/complemento-exemplo.json" \
  --formato json)

assert_eq "base: orq/143 = 21 rodadas" "$(jq -r '.ciclos[] | select(.us=="orq/143") | .rodadas_codigo' <<<"$OUT_BASE")" "21"
assert_eq "base: orq/144 = 17 rodadas" "$(jq -r '.ciclos[] | select(.us=="orq/144") | .rodadas_codigo' <<<"$OUT_BASE")" "17"
assert_eq "base: orq/145 = 14 rodadas" "$(jq -r '.ciclos[] | select(.us=="orq/145") | .rodadas_codigo' <<<"$OUT_BASE")" "14"
assert_eq "base: total devoluções = 49" "$(jq -r '.resumo.total_devolucoes' <<<"$OUT_BASE")" "49"
assert_eq "base: mediana rodadas = 17" "$(jq -r '.resumo.mediana_rodadas_codigo' <<<"$OUT_BASE")" "17"
assert_eq "base: orq/145 ciclo incompleto" "$(jq -r '.ciclos[] | select(.us=="orq/145") | .ciclo_completo' <<<"$OUT_BASE")" "false"
assert_eq "base: orq/145 tempo_decorrido nulo" "$(jq -r '.ciclos[] | select(.us=="orq/145") | .tempos_s.tempo_decorrido_s' <<<"$OUT_BASE")" "null"
assert_eq "base B2: orq/144 espera_humana = 10440s (resposta_s)" "$(jq -r '.ciclos[] | select(.us=="orq/144") | .tempos_s.espera_humana_s' <<<"$OUT_BASE")" "10440"
assert_eq "base B2: orq/144 pos_resposta = 181s" "$(jq -r '.ciclos[] | select(.us=="orq/144") | .tempos_s.pos_resposta_ate_retomada_s' <<<"$OUT_BASE")" "181"
assert_eq "base B2: orq/145 espera_humana = 26237s (resposta_s)" "$(jq -r '.ciclos[] | select(.us=="orq/145") | .tempos_s.espera_humana_s' <<<"$OUT_BASE")" "26237"
assert_eq "base B2: orq/145 pos_resposta = 4838s" "$(jq -r '.ciclos[] | select(.us=="orq/145") | .tempos_s.pos_resposta_ate_retomada_s' <<<"$OUT_BASE")" "4838"
assert_eq "base S1: orq/143 classes_recorrentes = null (sem cobertura)" "$(jq -r '.ciclos[] | select(.us=="orq/143") | .classes_recorrentes' <<<"$OUT_BASE")" "null"
assert_eq "base S1: resumo total_classes_recorrentes = null" "$(jq -r '.resumo.total_classes_recorrentes' <<<"$OUT_BASE")" "null"
assert_eq "base S1: resumo ciclos_sem_cobertura_recorrencia = 3" "$(jq -r '.resumo.ciclos_sem_cobertura_recorrencia' <<<"$OUT_BASE")" "3"
assert_eq "base S3: orq/144 caminho_critico = 34560s e decorrido = null sem diário" "$(jq -r '.ciclos[] | select(.us=="orq/144") | "\(.tempos_s.caminho_critico_s)|\(.tempos_s.tempo_decorrido_s)"' <<<"$OUT_BASE")" "34560|null"
assert_eq "base: hipótese em aberto" "$(jq -r '.avaliacao_hipotese.status' <<<"$OUT_BASE")" "em_aberto"
assert_eq "base: sem teto à revisão" "$(jq -r '.avaliacao_hipotese.teto_revisao_imposto' <<<"$OUT_BASE")" "false"

# Reprodutibilidade exata do relatório de exemplo
python3 "$SCRIPT" \
  --metricas "$EXEMPLO_DIR/metricas-onda-435.json" \
  --metricas "$EXEMPLO_DIR/metricas-onda-436.json" \
  --complemento "$EXEMPLO_DIR/complemento-exemplo.json" \
  --saida-md "$TMP/repro.md" >/dev/null
if diff -u "$EXEMPLO_DIR/relatorio-exemplo.md" "$TMP/repro.md" >/dev/null; then
  echo "ok   base: relatório de exemplo reproduzível byte a byte"
else
  echo "FAIL base: relatório de exemplo divergiu"
  falhas=$((falhas + 1))
fi

# 2. Reabertura (ciclo 1 e ciclo 2 separados na mesma US)
cat >"$TMP/reabertura.json" <<'EOF'
{
  "revisoes": [
    {"id": 1, "us": "orq/200", "onda_id": 450, "ciclo": 1, "rodada": 1, "resultado": "devolvida", "causa_retorno": "codigo", "achados": {"bloqueante": 1, "serio": 0, "menor": 0}},
    {"id": 2, "us": "orq/200", "onda_id": 450, "ciclo": 1, "rodada": 2, "resultado": "aprovada", "causa_retorno": null, "achados": {"bloqueante": 0, "serio": 0, "menor": 0}},
    {"id": 3, "us": "orq/200", "onda_id": 450, "ciclo": 2, "rodada": 1, "resultado": "devolvida", "causa_retorno": "codigo", "achados": {"bloqueante": 1, "serio": 0, "menor": 0}},
    {"id": 4, "us": "orq/200", "onda_id": 450, "ciclo": 2, "rodada": 2, "resultado": "devolvida", "causa_retorno": "codigo", "achados": {"bloqueante": 1, "serio": 0, "menor": 0}},
    {"id": 5, "us": "orq/200", "onda_id": 450, "ciclo": 2, "rodada": 3, "resultado": "aprovada", "causa_retorno": null, "achados": {"bloqueante": 0, "serio": 0, "menor": 0}}
  ],
  "ciclos": [
    {"us": "orq/200", "ciclo": 1, "ciclo_completo": true, "ciclo_total_s": 1000, "execucao_s": 700, "revisao_s": 300},
    {"us": "orq/200", "ciclo": 2, "ciclo_completo": true, "ciclo_total_s": 2000, "execucao_s": 1400, "revisao_s": 600}
  ]
}
EOF
OUT_REAB=$(python3 "$SCRIPT" --metricas "$TMP/reabertura.json" --formato json)
assert_eq "reabertura: 2 ciclos medidos" "$(jq -r '.resumo.total_us_ciclos' <<<"$OUT_REAB")" "2"
assert_eq "reabertura: 1 US distinta" "$(jq -r '.resumo.us_distintas' <<<"$OUT_REAB")" "1"
assert_eq "reabertura: ciclo 1 = 2 rodadas" "$(jq -r '.ciclos[] | select(.ciclo==1) | .rodadas_codigo' <<<"$OUT_REAB")" "2"
assert_eq "reabertura: ciclo 2 = 3 rodadas" "$(jq -r '.ciclos[] | select(.ciclo==2) | .rodadas_codigo' <<<"$OUT_REAB")" "3"

# 3. Aprovação parcial + canonicalização de PR (sem duplicar PRs)
cat >"$TMP/parcial-met.json" <<'EOF'
{
  "revisoes": [
    {"id": 10, "us": "orq/201", "onda_id": 451, "ciclo": 1, "rodada": 1, "resultado": "devolvida", "causa_retorno": "codigo", "achados": {"bloqueante": 1, "serio": 0, "menor": 0}}
  ],
  "ciclos": [
    {"us": "orq/201", "ciclo": 1, "ciclo_completo": true, "ciclo_total_s": 1500, "execucao_s": 1000, "revisao_s": 500}
  ]
}
EOF
cat >"$TMP/parcial-rec.json" <<'EOF'
{
  "achados": [
    {"id": 1, "us": "orq/201", "onda_id": 451, "ciclo": 1, "rodada": 1, "pr_url": "https://github.com/BasisTI/skills/pull/20", "classe_causa": "contrato", "severidade": "bloqueante", "variante": "v1", "regressao": false, "falso_aceite": false}
  ],
  "prs_aprovadas": [
    {"id": 1, "us": "orq/201", "onda_id": 451, "ciclo": 1, "rodada": 1, "pr_url": "http://GitHub.com:443/BasisTI/orq/pull/10/", "sha": "abc1234", "vigente": true},
    {"id": 2, "us": "orq/201", "onda_id": 451, "ciclo": 1, "rodada": 1, "pr_url": "https://github.com/basisti/orq/pull/10?tab=files", "sha": "abc1234", "vigente": true}
  ]
}
EOF
OUT_PARC=$(python3 "$SCRIPT" --metricas "$TMP/parcial-met.json" --recorrencia "$TMP/parcial-rec.json" --formato json)
assert_eq "parcial: aprovacao_parcial=true" "$(jq -r '.ciclos[0].aprovacao_parcial' <<<"$OUT_PARC")" "true"
assert_eq "parcial: ciclo_completo=false" "$(jq -r '.ciclos[0].ciclo_completo' <<<"$OUT_PARC")" "false"
assert_eq "parcial: PR aprovada deduplicada = 1" "$(jq -r '.ciclos[0].prs_aprovadas | length' <<<"$OUT_PARC")" "1"
assert_eq "parcial: PRs observadas = 2" "$(jq -r '.ciclos[0].prs_observadas | length' <<<"$OUT_PARC")" "2"

# 4. Eventos repetidos, revisões corrigidas, retries de CI e intervalos simultâneos
cat >"$TMP/dup-met1.json" <<'EOF'
{
  "revisoes": [
    {"id": 20, "us": "orq/202", "onda_id": 451, "ciclo": 1, "rodada": 1, "resultado": "devolvida", "causa_retorno": "codigo", "achados": {"bloqueante": 3, "serio": 0, "menor": 0}, "registrada_em": "2026-12-17T10:00:00Z", "atualizada_em": "2026-12-17T10:00:00Z"},
    {"id": 21, "us": "orq/202", "onda_id": 451, "ciclo": 1, "rodada": 2, "resultado": "devolvida", "causa_retorno": "ci", "achados": {"bloqueante": 0, "serio": 0, "menor": 0}, "registrada_em": "2026-12-17T10:30:00Z", "atualizada_em": "2026-12-17T10:30:00Z"},
    {"id": 22, "us": "orq/202", "onda_id": 451, "ciclo": 1, "rodada": 3, "resultado": "aprovada", "causa_retorno": null, "achados": {"bloqueante": 0, "serio": 0, "menor": 0}, "registrada_em": "2026-12-17T11:00:00Z", "atualizada_em": "2026-12-17T11:00:00Z"}
  ],
  "ciclos": [
    {"us": "orq/202", "ciclo": 1, "ciclo_completo": true, "ciclo_total_s": 3600, "execucao_s": 1800, "revisao_s": 600}
  ]
}
EOF
cat >"$TMP/dup-met2.json" <<'EOF'
{
  "revisoes": [
    {"id": 20, "us": "orq/202", "onda_id": 451, "ciclo": 1, "rodada": 1, "resultado": "devolvida", "causa_retorno": "codigo", "achados": {"bloqueante": 1, "serio": 0, "menor": 0}, "registrada_em": "2026-12-17T10:00:00Z", "atualizada_em": "2026-12-17T10:05:00Z"}
  ]
}
EOF
cat >"$TMP/dup-diario.json" <<'EOF'
[
  {"id": 500, "ts": "2026-12-17T10:25:00Z", "onda_id": 451, "us": "orq/202", "tipo": "ci.retry", "detalhe": {"retry": true}},
  {"id": 500, "ts": "2026-12-17T10:25:00Z", "onda_id": 451, "us": "orq/202", "tipo": "ci.retry", "detalhe": {"retry": true}}
]
EOF
cat >"$TMP/dup-rec.json" <<'EOF'
{
  "achados": [
    {"id": 1, "us": "orq/202", "onda_id": 451, "ciclo": 1, "rodada": 1, "pr_url": "https://github.com/BasisTI/skills/pull/55", "classe_causa": "idempotencia", "severidade": "bloqueante", "variante": "v1", "regressao": true, "falso_aceite": false},
    {"id": 2, "us": "orq/202", "onda_id": 451, "ciclo": 1, "rodada": 3, "pr_url": "http://github.com:443/basisti/skills/pull/55/", "classe_causa": "idempotencia", "severidade": "menor", "variante": "v2", "regressao": false, "falso_aceite": true}
  ],
  "avaliacoes": [
    {"us": "orq/202", "ciclo": 1, "pr_url": "https://github.com/basisti/skills/pull/55", "classe_causa": "idempotencia", "ocorrencias_rodadas": 2}
  ]
}
EOF
cat >"$TMP/dup-comp.json" <<'EOF'
{
  "registros": [
    {
      "onda_id": 451,
      "us": "orq/202",
      "ciclo": 1,
      "complexidade": "alta",
      "fluxo": "antecipado",
      "intervalos": {
        "planejamento": [
          {"inicio": "2026-12-17T09:00:00-03:00", "fim": "2026-12-17T09:30:00-03:00"},
          {"inicio": "2026-12-17T09:15:00-03:00", "fim": "2026-12-17T09:45:00-03:00"}
        ],
        "cota": [
          {"inicio": "2026-12-17T10:00:00Z", "fim": "2026-12-17T10:10:00Z"},
          {"inicio": "2026-12-17T10:05:00Z", "fim": "2026-12-17T10:10:00Z"}
        ]
      }
    }
  ]
}
EOF
OUT_DUP=$(python3 "$SCRIPT" \
  --metricas "$TMP/dup-met1.json" \
  --metricas "$TMP/dup-met2.json" \
  --diario "$TMP/dup-diario.json" \
  --diario "$TMP/dup-diario.json" \
  --recorrencia "$TMP/dup-rec.json" \
  --recorrencia "$TMP/dup-rec.json" \
  --complemento "$TMP/dup-comp.json" \
  --formato json)
assert_eq "dedup: rodadas_codigo = 2 (retry CI ignorado)" "$(jq -r '.ciclos[0].rodadas_codigo' <<<"$OUT_DUP")" "2"
assert_eq "dedup: retries_ci_ignorados = 2" "$(jq -r '.ciclos[0].retries_ci_ignorados' <<<"$OUT_DUP")" "2"
assert_eq "dedup: classes_recorrentes = 1" "$(jq -r '.ciclos[0].classes_recorrentes' <<<"$OUT_DUP")" "1"
assert_eq "dedup: regressoes = 1" "$(jq -r '.ciclos[0].regressoes' <<<"$OUT_DUP")" "1"
assert_eq "dedup: defeitos_pos_aprovacao (falso_aceite) = 1" "$(jq -r '.ciclos[0].defeitos_pos_aprovacao' <<<"$OUT_DUP")" "1"
assert_eq "dedup: união planejamento = 2700s" "$(jq -r '.ciclos[0].tempos_s.planejamento_s' <<<"$OUT_DUP")" "2700"
assert_eq "dedup: união cota = 600s" "$(jq -r '.ciclos[0].tempos_s.cota_s' <<<"$OUT_DUP")" "600"

# 5. Leitura estrita de contrato-comportamento.md (válido e inválidos)
OUT_CONTR=$(python3 "$SCRIPT" --contrato-comportamento "$EXEMPLO_DIR/contrato-comportamento.exemplo.md" --formato json)
assert_eq "contrato: us normalizada orq/999" "$(jq -r '.ciclos[0].us' <<<"$OUT_CONTR")" "orq/999"
assert_eq "contrato: planejamento_s = 1500s (25m)" "$(jq -r '.ciclos[0].tempos_s.planejamento_s' <<<"$OUT_CONTR")" "1500"
assert_eq "contrato: fluxo = antecipado" "$(jq -r '.ciclos[0].fluxo' <<<"$OUT_CONTR")" "antecipado"

cat >"$TMP/sem-fuso.md" <<'EOF'
# Contrato
- **Onda:** 451
- **US:** orq #998
- **Ciclo:** 1
- **Complexidade:** alta
- **Fluxo:** antecipado
- **Início:** 2026-12-17T10:00:00
- **Fim:** 2026-12-17T10:20:00
EOF
rc_fuso=0
python3 "$SCRIPT" --contrato-comportamento "$TMP/sem-fuso.md" --formato json >/dev/null 2>&1 || rc_fuso=$?
assert_eq "contrato: rejeita timestamp sem fuso (rc=2)" "$rc_fuso" "2"

cat >"$TMP/comp-invalida.md" <<'EOF'
# Contrato
- **Onda:** 451
- **US:** orq #997
- **Ciclo:** 1
- **Complexidade:** extrema
- **Fluxo:** antecipado
EOF
rc_comp=0
python3 "$SCRIPT" --contrato-comportamento "$TMP/comp-invalida.md" --formato json >/dev/null 2>&1 || rc_comp=$?
assert_eq "contrato: rejeita complexidade fora do domínio (rc=2)" "$rc_comp" "2"

# 5b. Integração com matriz da US #154 (H1 + texto + ## Cabeçalho (convenção do piloto) com bloco yaml)
cat >"$TMP/matriz-154.md" <<'EOF'
# Contrato de Comportamento — US orq #154

Este documento registra a matriz preenchida antes da implementação.
Nota: texto explicativo no topo não deve interferir no cabeçalho delimitado.

## Cabeçalho (convenção do piloto)

```yaml
onda: 451
US: orq#154
ciclo: 1
complexidade: alta
fluxo: antecipado
inicio: 2026-12-17T10:00:00-03:00
fim: 2026-12-17T10:20:00-03:00
executor: gemini-4-neon-medium
revisor: gpt-6.3-astra
pr: [skills#104](https://github.com/BasisTI/skills/pull/104)
```

## Matriz de cenários (corpo que NÃO deve ser varrido)

onda: 999
fluxo: direto
fim: 2026-12-17T12:00:00-03:00
EOF
OUT_M154=$(python3 "$SCRIPT" --contrato-comportamento "$TMP/matriz-154.md" --formato json)
assert_eq "matriz #154: onda = 451 (corpo ignorado)" "$(jq -r '.ciclos[0].onda_id' <<<"$OUT_M154")" "451"
assert_eq "matriz #154: US = orq/154" "$(jq -r '.ciclos[0].us' <<<"$OUT_M154")" "orq/154"
assert_eq "matriz #154: fluxo = antecipado (corpo ignorado)" "$(jq -r '.ciclos[0].fluxo' <<<"$OUT_M154")" "antecipado"
assert_eq "matriz #154: planejamento_s = 1200s (20m)" "$(jq -r '.ciclos[0].tempos_s.planejamento_s' <<<"$OUT_M154")" "1200"
assert_eq "matriz #154: executor extraído" "$(jq -r '.ciclos[0].papeis.executor' <<<"$OUT_M154")" "gemini-4-neon-medium"
assert_eq "matriz #154: revisor extraído" "$(jq -r '.ciclos[0].papeis.revisor' <<<"$OUT_M154")" "gpt-6.3-astra"
assert_eq "matriz #154 M1: PR extraída e canonicalizada" "$(jq -r '.ciclos[0].prs_observadas[0]' <<<"$OUT_M154")" "https://github.com/basisti/skills/pull/104"

# 5c. Matriz com fim vazio (ciclo aberto) — não inventa duração
cat >"$TMP/matriz-aberta.md" <<'EOF'
# Contrato de Comportamento — Ciclo Aberto

Explicação inicial antes do cabeçalho.

## Cabeçalho (convenção do piloto)

```yaml
onda: 451
US: orq#154
ciclo: 1
complexidade: alta
fluxo: antecipado
inicio: 2026-12-17T10:00:00-03:00
fim:
executor: gemini-4-neon-medium
revisor: gpt-6.3-astra
```

## Corpo
Texto livre.
EOF
OUT_ABERTA=$(python3 "$SCRIPT" --contrato-comportamento "$TMP/matriz-aberta.md" --formato json)
assert_eq "matriz aberta: analise_antecipada.inicio preservado" "$(jq -r '.ciclos[0].analise_antecipada.inicio' <<<"$OUT_ABERTA")" "2026-12-17T10:00:00-03:00"
assert_eq "matriz aberta: analise_antecipada.fim = null" "$(jq -r '.ciclos[0].analise_antecipada.fim' <<<"$OUT_ABERTA")" "null"
assert_eq "matriz aberta: planejamento_s = null (sem inventar duração)" "$(jq -r '.ciclos[0].tempos_s.planejamento_s' <<<"$OUT_ABERTA")" "null"
assert_eq "matriz aberta: lacuna analise_antecipada_em_aberto" "$(jq -r '.ciclos[0].lacunas | index("analise_antecipada_em_aberto") != null' <<<"$OUT_ABERTA")" "true"

# 5d. Matriz com fim preenchido sem início — rejeita com rc=2
cat >"$TMP/matriz-fim-sem-inicio.md" <<'EOF'
# Contrato

## Cabeçalho (convenção do piloto)

```yaml
onda: 451
US: orq#154
ciclo: 1
complexidade: alta
fluxo: antecipado
inicio:
fim: 2026-12-17T10:20:00-03:00
```
EOF
rc_fsi=0
python3 "$SCRIPT" --contrato-comportamento "$TMP/matriz-fim-sem-inicio.md" --formato json >/dev/null 2>&1 || rc_fsi=$?
assert_eq "matriz: rejeita fim sem início (rc=2)" "$rc_fsi" "2"

# 6. Comparação entre fluxos e hipótese do piloto (amostra insuficiente, suportada e não suportada)
cat >"$TMP/hip-met.json" <<'EOF'
{
  "us_rodadas": [
    {"us": "orq/301", "ciclo": 1, "rodadas": 2, "aprovada": true, "causas_retorno": {"codigo": 1}},
    {"us": "orq/302", "ciclo": 1, "rodadas": 3, "aprovada": true, "causas_retorno": {"codigo": 2}},
    {"us": "orq/303", "ciclo": 1, "rodadas": 3, "aprovada": true, "causas_retorno": {"codigo": 2}},
    {"us": "orq/304", "ciclo": 1, "rodadas": 4, "aprovada": true, "causas_retorno": {"codigo": 3}},
    {"us": "orq/305", "ciclo": 1, "rodadas": 5, "aprovada": true, "causas_retorno": {"codigo": 4}},
    {"us": "orq/310", "ciclo": 1, "rodadas": 17, "aprovada": true, "causas_retorno": {"codigo": 16}}
  ],
  "ciclos": [
    {"us": "orq/301", "ciclo": 1, "ciclo_completo": true, "ciclo_total_s": 1000},
    {"us": "orq/302", "ciclo": 1, "ciclo_completo": true, "ciclo_total_s": 1200},
    {"us": "orq/303", "ciclo": 1, "ciclo_completo": true, "ciclo_total_s": 1300},
    {"us": "orq/304", "ciclo": 1, "ciclo_completo": true, "ciclo_total_s": 1400},
    {"us": "orq/305", "ciclo": 1, "ciclo_completo": true, "ciclo_total_s": 1500},
    {"us": "orq/310", "ciclo": 1, "ciclo_completo": true, "ciclo_total_s": 9000}
  ]
}
EOF
cat >"$TMP/hip-ok.json" <<'EOF'
{
  "registros": [
    {"onda_id": 452, "us": "orq/301", "ciclo": 1, "complexidade": "alta", "fluxo": "antecipado", "defeitos_pos_aprovacao": 0},
    {"onda_id": 452, "us": "orq/302", "ciclo": 1, "complexidade": "alta", "fluxo": "antecipado", "defeitos_pos_aprovacao": 0},
    {"onda_id": 452, "us": "orq/303", "ciclo": 1, "complexidade": "alta", "fluxo": "antecipado", "defeitos_pos_aprovacao": 0},
    {"onda_id": 452, "us": "orq/304", "ciclo": 1, "complexidade": "alta", "fluxo": "antecipado", "defeitos_pos_aprovacao": 0},
    {"onda_id": 452, "us": "orq/305", "ciclo": 1, "complexidade": "alta", "fluxo": "antecipado", "defeitos_pos_aprovacao": 0},
    {"onda_id": 436, "us": "orq/310", "ciclo": 1, "complexidade": "alta", "fluxo": "direto", "defeitos_pos_aprovacao": 0}
  ]
}
EOF
OUT_HIP_OK=$(python3 "$SCRIPT" --metricas "$TMP/hip-met.json" --complemento "$TMP/hip-ok.json" --formato json)
assert_eq "hipótese: suportada com 5 US mediana 3 e 0 defeitos" "$(jq -r '.avaliacao_hipotese.status' <<<"$OUT_HIP_OK")" "hipotese_suportada"

cat >"$TMP/hip-defeito.json" <<'EOF'
{
  "registros": [
    {"onda_id": 452, "us": "orq/301", "ciclo": 1, "complexidade": "alta", "fluxo": "antecipado", "defeitos_pos_aprovacao": 1},
    {"onda_id": 452, "us": "orq/302", "ciclo": 1, "complexidade": "alta", "fluxo": "antecipado", "defeitos_pos_aprovacao": 1},
    {"onda_id": 452, "us": "orq/303", "ciclo": 1, "complexidade": "alta", "fluxo": "antecipado", "defeitos_pos_aprovacao": 0},
    {"onda_id": 452, "us": "orq/304", "ciclo": 1, "complexidade": "alta", "fluxo": "antecipado", "defeitos_pos_aprovacao": 0},
    {"onda_id": 452, "us": "orq/305", "ciclo": 1, "complexidade": "alta", "fluxo": "antecipado", "defeitos_pos_aprovacao": 0},
    {"onda_id": 436, "us": "orq/310", "ciclo": 1, "complexidade": "alta", "fluxo": "direto", "defeitos_pos_aprovacao": 0}
  ]
}
EOF
OUT_HIP_DEF=$(python3 "$SCRIPT" --metricas "$TMP/hip-met.json" --complemento "$TMP/hip-defeito.json" --formato json)
assert_eq "hipótese: não suportada com aumento de defeitos pós-aprovação" "$(jq -r '.avaliacao_hipotese.status' <<<"$OUT_HIP_DEF")" "hipotese_nao_suportada"

# Amostra parcial (3 US no fluxo antecipado)
OUT_HIP_PARC=$(python3 "$SCRIPT" --metricas "$TMP/hip-met.json" --complemento "$TMP/hip-ok.json" --us orq/301 --us orq/302 --us orq/303 --formato json)
assert_eq "hipótese: amostra_insuficiente com 3/5 US" "$(jq -r '.avaliacao_hipotese.status' <<<"$OUT_HIP_PARC")" "amostra_insuficiente"

# 6b. B1 controles negativos: 1 US medida + 4 apenas cadastradas; reabertura 5x da mesma US; 5 US medidas mas só 2 com pós-aprovação
cat >"$TMP/b1-met.json" <<'EOF'
{
  "us_rodadas": [
    {"us": "orq/301", "ciclo": 1, "rodadas": 2, "aprovada": true, "causas_retorno": {"codigo": 1}},
    {"us": "orq/310", "ciclo": 1, "rodadas": 17, "aprovada": true, "causas_retorno": {"codigo": 16}}
  ],
  "ciclos": [
    {"us": "orq/301", "ciclo": 1, "ciclo_completo": true, "caminho_critico_s": 1000},
    {"us": "orq/310", "ciclo": 1, "ciclo_completo": true, "caminho_critico_s": 9000}
  ]
}
EOF
cat >"$TMP/b1-comp.json" <<'EOF'
{
  "registros": [
    {"onda_id": 452, "us": "orq/301", "ciclo": 1, "complexidade": "alta", "fluxo": "antecipado", "defeitos_pos_aprovacao": 0},
    {"onda_id": 452, "us": "orq/302", "ciclo": 1, "complexidade": "alta", "fluxo": "antecipado"},
    {"onda_id": 452, "us": "orq/303", "ciclo": 1, "complexidade": "alta", "fluxo": "antecipado"},
    {"onda_id": 452, "us": "orq/304", "ciclo": 1, "complexidade": "alta", "fluxo": "antecipado"},
    {"onda_id": 452, "us": "orq/305", "ciclo": 1, "complexidade": "alta", "fluxo": "antecipado"},
    {"onda_id": 436, "us": "orq/310", "ciclo": 1, "complexidade": "alta", "fluxo": "direto", "defeitos_pos_aprovacao": 0}
  ]
}
EOF
OUT_B1=$(python3 "$SCRIPT" --metricas "$TMP/b1-met.json" --complemento "$TMP/b1-comp.json" --formato json)
assert_eq "B1 controle: 1 medida + 4 cadastros -> amostra_insuficiente" "$(jq -r '.avaliacao_hipotese.status' <<<"$OUT_B1")" "amostra_insuficiente"
assert_eq "B1 controle: amostra_antecipado_alta = 1 (não 5)" "$(jq -r '.avaliacao_hipotese.amostra_antecipado_alta' <<<"$OUT_B1")" "1"
assert_eq "B1 controle: us_cadastradas_antecipado_alta = 5" "$(jq -r '.avaliacao_hipotese.us_cadastradas_antecipado_alta' <<<"$OUT_B1")" "5"

cat >"$TMP/b1-reab-met.json" <<'EOF'
{
  "us_rodadas": [
    {"us": "orq/400", "ciclo": 1, "rodadas": 1, "aprovada": true, "causas_retorno": {}},
    {"us": "orq/400", "ciclo": 2, "rodadas": 1, "aprovada": true, "causas_retorno": {}},
    {"us": "orq/400", "ciclo": 3, "rodadas": 1, "aprovada": true, "causas_retorno": {}},
    {"us": "orq/400", "ciclo": 4, "rodadas": 1, "aprovada": true, "causas_retorno": {}},
    {"us": "orq/400", "ciclo": 5, "rodadas": 1, "aprovada": true, "causas_retorno": {}},
    {"us": "orq/310", "ciclo": 1, "rodadas": 17, "aprovada": true, "causas_retorno": {"codigo": 16}}
  ]
}
EOF
cat >"$TMP/b1-reab-comp.json" <<'EOF'
{
  "registros": [
    {"onda_id": 452, "us": "orq/400", "ciclo": 1, "complexidade": "alta", "fluxo": "antecipado", "defeitos_pos_aprovacao": 0},
    {"onda_id": 452, "us": "orq/400", "ciclo": 2, "complexidade": "alta", "fluxo": "antecipado", "defeitos_pos_aprovacao": 0},
    {"onda_id": 452, "us": "orq/400", "ciclo": 3, "complexidade": "alta", "fluxo": "antecipado", "defeitos_pos_aprovacao": 0},
    {"onda_id": 452, "us": "orq/400", "ciclo": 4, "complexidade": "alta", "fluxo": "antecipado", "defeitos_pos_aprovacao": 0},
    {"onda_id": 452, "us": "orq/400", "ciclo": 5, "complexidade": "alta", "fluxo": "antecipado", "defeitos_pos_aprovacao": 0},
    {"onda_id": 436, "us": "orq/310", "ciclo": 1, "complexidade": "alta", "fluxo": "direto", "defeitos_pos_aprovacao": 0}
  ]
}
EOF
OUT_B1_REAB=$(python3 "$SCRIPT" --metricas "$TMP/b1-reab-met.json" --complemento "$TMP/b1-reab-comp.json" --formato json)
assert_eq "B1 reabertura: 5 ciclos da mesma US = 1 US distinta" "$(jq -r '.avaliacao_hipotese.amostra_antecipado_alta' <<<"$OUT_B1_REAB")" "1"
assert_eq "B1 reabertura: status amostra_insuficiente" "$(jq -r '.avaliacao_hipotese.status' <<<"$OUT_B1_REAB")" "amostra_insuficiente"

cat >"$TMP/b1-pos-parcial.json" <<'EOF'
{
  "registros": [
    {"onda_id": 452, "us": "orq/301", "ciclo": 1, "complexidade": "alta", "fluxo": "antecipado", "defeitos_pos_aprovacao": 0},
    {"onda_id": 452, "us": "orq/302", "ciclo": 1, "complexidade": "alta", "fluxo": "antecipado", "defeitos_pos_aprovacao": 0},
    {"onda_id": 452, "us": "orq/303", "ciclo": 1, "complexidade": "alta", "fluxo": "antecipado"},
    {"onda_id": 452, "us": "orq/304", "ciclo": 1, "complexidade": "alta", "fluxo": "antecipado"},
    {"onda_id": 452, "us": "orq/305", "ciclo": 1, "complexidade": "alta", "fluxo": "antecipado"},
    {"onda_id": 436, "us": "orq/310", "ciclo": 1, "complexidade": "alta", "fluxo": "direto", "defeitos_pos_aprovacao": 0}
  ]
}
EOF
OUT_B1_POS=$(python3 "$SCRIPT" --metricas "$TMP/hip-met.json" --complemento "$TMP/b1-pos-parcial.json" --formato json)
assert_eq "B1 pós-aprovação parcial: 2/5 verificadas -> inconclusiva_por_lacuna" "$(jq -r '.avaliacao_hipotese.status' <<<"$OUT_B1_POS")" "inconclusiva_por_lacuna"

# 6c. B2 bloqueio exclusivo de CI não é atribuído a espera humana + S3 intervalo ocioso entre fases
cat >"$TMP/b2s3-met.json" <<'EOF'
{
  "revisoes": [
    {"id": 90, "us": "orq/500", "onda_id": 451, "ciclo": 1, "rodada": 1, "resultado": "aprovada", "achados": {"bloqueante": 0, "serio": 0, "menor": 0}}
  ],
  "ciclos": [
    {"us": "orq/500", "ciclo": 1, "ciclo_completo": true, "execucao_s": 1800, "revisao_s": 1200, "bloqueio_s": 900, "espera_ci_s": 900, "resposta_s": null, "caminho_critico_s": 3900, "ciclo_total_s": 3900}
  ]
}
EOF
cat >"$TMP/b2s3-diario.json" <<'EOF'
[
  {"id": 1, "ts": "2026-12-17T10:00:00Z", "onda_id": 451, "us": "orq/500", "tipo": "us.status", "detalhe": {"de": "wait", "para": "exec", "status": "exec"}},
  {"id": 2, "ts": "2026-12-17T12:20:00Z", "onda_id": 451, "us": "orq/500", "tipo": "us.status", "detalhe": {"de": "rev", "para": "done", "status": "done"}}
]
EOF
OUT_B2S3=$(python3 "$SCRIPT" --metricas "$TMP/b2s3-met.json" --diario "$TMP/b2s3-diario.json" --formato json)
assert_eq "B2: bloqueio exclusivo de CI -> ci_s = 900" "$(jq -r '.ciclos[0].tempos_s.ci_s' <<<"$OUT_B2S3")" "900"
assert_eq "B2: bloqueio exclusivo de CI -> espera_humana_s = null" "$(jq -r '.ciclos[0].tempos_s.espera_humana_s' <<<"$OUT_B2S3")" "null"
assert_eq "S3: tempo_decorrido_s = 8400s (inclui intervalo ocioso)" "$(jq -r '.ciclos[0].tempos_s.tempo_decorrido_s' <<<"$OUT_B2S3")" "8400"
assert_eq "S3: caminho_critico_s = 3900s (separado do decorrido)" "$(jq -r '.ciclos[0].tempos_s.caminho_critico_s' <<<"$OUT_B2S3")" "3900"
assert_eq "S1: 0 devoluções -> cobertura_recorrencia = true e classes = 0" "$(jq -r '.ciclos[0] | "\(.cobertura_recorrencia)|\(.classes_recorrentes)"' <<<"$OUT_B2S3")" "true|0"

# 6d. S2 procedimento combinado: --us inclui US do contrato
cat >"$TMP/s2-met-154.json" <<'EOF'
{
  "revisoes": [
    {"id": 91, "us": "orq/154", "onda_id": 451, "ciclo": 1, "rodada": 1, "resultado": "aprovada", "achados": {"bloqueante": 0, "serio": 0, "menor": 0}}
  ]
}
EOF
OUT_S2_SEM=$(python3 "$SCRIPT" \
  --metricas "$EXEMPLO_DIR/metricas-onda-435.json" \
  --metricas "$EXEMPLO_DIR/metricas-onda-436.json" \
  --metricas "$TMP/s2-met-154.json" \
  --complemento "$EXEMPLO_DIR/complemento-exemplo.json" \
  --contrato-comportamento "$TMP/matriz-154.md" \
  --us orq/143 --us orq/144 --us orq/145 \
  --formato json)
assert_eq "S2 sem --us orq/154: 3 ciclos e em_aberto" "$(jq -r '"\(.resumo.total_us_ciclos)|\(.avaliacao_hipotese.status)"' <<<"$OUT_S2_SEM")" "3|em_aberto"

OUT_S2_COM=$(python3 "$SCRIPT" \
  --metricas "$EXEMPLO_DIR/metricas-onda-435.json" \
  --metricas "$EXEMPLO_DIR/metricas-onda-436.json" \
  --metricas "$TMP/s2-met-154.json" \
  --complemento "$EXEMPLO_DIR/complemento-exemplo.json" \
  --contrato-comportamento "$TMP/matriz-154.md" \
  --us orq/143 --us orq/144 --us orq/145 --us orq/154 \
  --formato json)
assert_eq "S2 com --us orq/154: 4 ciclos e amostra_insuficiente" "$(jq -r '"\(.resumo.total_us_ciclos)|\(.avaliacao_hipotese.status)"' <<<"$OUT_S2_COM")" "4|amostra_insuficiente"

# 6e. M1 aprovação parcial detectada com PR vinda do cabeçalho da matriz
cat >"$TMP/m1-rec.json" <<'EOF'
{
  "prs_aprovadas": [
    {"id": 1, "us": "orq/154", "onda_id": 451, "ciclo": 1, "rodada": 1, "pr_url": "https://github.com/BasisTI/orq/pull/99", "sha": "abc1234", "vigente": true}
  ]
}
EOF
OUT_M1_PARC=$(python3 "$SCRIPT" --metricas "$TMP/s2-met-154.json" --contrato-comportamento "$TMP/matriz-154.md" --recorrencia "$TMP/m1-rec.json" --formato json)
assert_eq "M1: PR do cabeçalho + outra PR aprovada -> aprovacao_parcial=true" "$(jq -r '.ciclos[0].aprovacao_parcial' <<<"$OUT_M1_PARC")" "true"

# 6f. Matriz R3 — cobertura_recorrencia (ausente, parcial, completa, menores em aprovação, exportação defasada)
cat >"$TMP/r3-154-met.json" <<'EOF'
{
  "revisoes": [
    {"us": "orq/154", "onda_id": 451, "ciclo": 1, "rodada": 1, "resultado": "devolvida", "achados": {"bloqueante": 0, "serio": 2, "menor": 2}},
    {"us": "orq/154", "onda_id": 451, "ciclo": 1, "rodada": 2, "resultado": "devolvida", "achados": {"bloqueante": 0, "serio": 1, "menor": 1}}
  ]
}
EOF
cat >"$TMP/r3-154-rec-r1.json" <<'EOF'
{
  "achados": [
    {"us": "orq/154", "ciclo": 1, "rodada": 1, "pr_url": "https://github.com/basisti/skills/pull/103", "classe_causa": "c1", "variante": "v1", "regressao": false, "falso_aceite": false},
    {"us": "orq/154", "ciclo": 1, "rodada": 1, "pr_url": "https://github.com/basisti/skills/pull/103", "classe_causa": "c2", "variante": "v1", "regressao": false, "falso_aceite": false},
    {"us": "orq/154", "ciclo": 1, "rodada": 1, "pr_url": "https://github.com/basisti/skills/pull/103", "classe_causa": "c3", "variante": "v1", "regressao": false, "falso_aceite": false},
    {"us": "orq/154", "ciclo": 1, "rodada": 1, "pr_url": "https://github.com/basisti/skills/pull/103", "classe_causa": "c4", "variante": "v1", "regressao": false, "falso_aceite": false}
  ]
}
EOF
OUT_R3_PARC=$(python3 "$SCRIPT" --metricas "$TMP/r3-154-met.json" --recorrencia "$TMP/r3-154-rec-r1.json" --formato json)
assert_eq "R3 S1 exportação defasada: cobertura=false status=parcial" "$(jq -r '.ciclos[0] | "\(.cobertura_recorrencia)|\(.cobertura_recorrencia_status)"' <<<"$OUT_R3_PARC")" "false|parcial"
assert_eq "R3 S1 exportação defasada: preserva observados=0 com lacuna parcial" "$(jq -r '.ciclos[0] | "\(.classes_recorrentes)|\(.lacunas | index("recorrencia_cobertura_parcial") != null)"' <<<"$OUT_R3_PARC")" "0|true"
assert_eq "R3 S1 resumo: ciclos_recorrencia_parcial=1" "$(jq -r '.resumo.ciclos_recorrencia_parcial' <<<"$OUT_R3_PARC")" "1"

cat >"$TMP/r3-153-met.json" <<'EOF'
{
  "revisoes": [
    {"us": "orq/153", "onda_id": 451, "ciclo": 1, "rodada": 1, "resultado": "aprovada", "achados": {"bloqueante": 0, "serio": 0, "menor": 2}}
  ]
}
EOF
OUT_R3_153=$(python3 "$SCRIPT" --metricas "$TMP/r3-153-met.json" --formato json)
assert_eq "R3 S1 aprovação com 2 menores sem recorrência: ausente e classes=null" "$(jq -r '.ciclos[0] | "\(.cobertura_recorrencia)|\(.cobertura_recorrencia_status)|\(.classes_recorrentes)"' <<<"$OUT_R3_153")" "false|ausente|null"

# 6g. Matriz R3 — tempo_decorrido em reabertura (recorte nova onda, combinado, falta de âncora e sem vazamento)
cat >"$TMP/r3-reab-c2.json" <<'EOF'
[
  {"id": 10, "ts": "2026-12-17T09:59:00Z", "onda_id": 451, "us": "orq/200", "tipo": "us.status", "detalhe": {"de": "done", "para": "wait", "status": "wait", "ciclo": 2}},
  {"id": 11, "ts": "2026-12-17T10:00:00Z", "onda_id": 451, "us": "orq/200", "tipo": "us.status", "detalhe": {"de": "wait", "para": "exec", "status": "exec"}},
  {"id": 12, "ts": "2026-12-17T12:20:00Z", "onda_id": 451, "us": "orq/200", "tipo": "us.status", "detalhe": {"de": "rev", "para": "done", "status": "done"}}
]
EOF
OUT_R3_REC=$(python3 "$SCRIPT" --metricas "$TMP/reabertura.json" --diario "$TMP/r3-reab-c2.json" --formato json)
assert_eq "R3 S3 diário só do ciclo 2 em métricas c1+c2: [null, 8400]" "$(jq -r '[.ciclos[] | .tempos_s.tempo_decorrido_s] | @json' <<<"$OUT_R3_REC")" "[null,8400]"

cat >"$TMP/r3-reab-comb.json" <<'EOF'
[
  {"id": 1, "ts": "2026-12-16T08:00:00Z", "onda_id": 450, "us": "orq/200", "tipo": "us.status", "detalhe": {"de": "wait", "para": "exec", "status": "exec"}},
  {"id": 2, "ts": "2026-12-16T09:00:00Z", "onda_id": 450, "us": "orq/200", "tipo": "us.status", "detalhe": {"de": "rev", "para": "done", "status": "done"}},
  {"id": 10, "ts": "2026-12-17T10:00:00Z", "onda_id": 451, "us": "orq/200", "tipo": "us.status", "detalhe": {"de": "done", "para": "exec", "status": "exec", "ciclo": 2, "forcado": true}},
  {"id": 12, "ts": "2026-12-17T12:20:00Z", "onda_id": 451, "us": "orq/200", "tipo": "us.status", "detalhe": {"de": "rev", "para": "done", "status": "done"}}
]
EOF
OUT_R3_COMB=$(python3 "$SCRIPT" --metricas "$TMP/reabertura.json" --diario "$TMP/r3-reab-comb.json" --formato json)
assert_eq "R3 S3 diário combinado c1+c2 (reabertura forçada): [3600, 8400]" "$(jq -r '[.ciclos[] | .tempos_s.tempo_decorrido_s] | @json' <<<"$OUT_R3_COMB")" "[3600,8400]"

cat >"$TMP/r3-sem-ancora.json" <<'EOF'
[
  {"id": 20, "ts": "2026-12-17T10:00:00Z", "onda_id": 451, "us": "orq/200", "tipo": "us.status", "detalhe": {"de": "exec", "para": "rev", "status": "rev"}},
  {"id": 21, "ts": "2026-12-17T11:00:00Z", "onda_id": 451, "us": "orq/200", "tipo": "us.status", "detalhe": {"de": "rev", "para": "done", "status": "done"}}
]
EOF
OUT_R3_SEMANC=$(python3 "$SCRIPT" --metricas "$TMP/reabertura.json" --diario "$TMP/r3-sem-ancora.json" --formato json)
assert_eq "R3 S3 diário recortado sem âncora: [null, null]" "$(jq -r '[.ciclos[] | .tempos_s.tempo_decorrido_s] | @json' <<<"$OUT_R3_SEMANC")" "[null,null]"

# 6h. R3 Menor — complemento de tempo_decorrido em ciclo incompleto preserva tempo_decorrido_s=null
cat >"$TMP/r3-comp-inc.json" <<'EOF'
{"us": "orq/145", "ciclo": 1, "tempos_s": {"tempo_decorrido": 83491}}
EOF
OUT_R3_INC=$(python3 "$SCRIPT" --metricas "$EXEMPLO_DIR/metricas-onda-436.json" --complemento "$TMP/r3-comp-inc.json" --us orq/145 --formato json)
assert_eq "R3 menor: ciclo incompleto mantém tempo_decorrido_s=null e separa parcial=83491" "$(jq -r '.ciclos[0].tempos_s | "\(.tempo_decorrido_s)|\(.tempo_decorrido_parcial_complemento_s)"' <<<"$OUT_R3_INC")" "null|83491"

# 6i. Redesenho R4 — cobertura_recorrencia invariante única (só recorrência #155, recorte misto, deduplicação parcial+completa, partição de contadores, regressoes_extra=0 + recorrencia_verificada=false, métricas sem achados)
cat >"$TMP/r4-rec-155.json" <<'EOF'
{
  "achados": [
    {"us": "orq/155", "onda_id": 451, "ciclo": 1, "rodada": 1, "pr_url": "https://github.com/basisti/skills/pull/105", "classe_causa": "cobertura_recorrencia", "variante": "v1", "regressao": false, "falso_aceite": false},
    {"us": "orq/155", "onda_id": 451, "ciclo": 1, "rodada": 2, "pr_url": "https://github.com/basisti/skills/pull/105", "classe_causa": "cobertura_recorrencia", "variante": "v2", "regressao": false, "falso_aceite": false},
    {"us": "orq/155", "onda_id": 451, "ciclo": 1, "rodada": 1, "pr_url": "https://github.com/basisti/skills/pull/105", "classe_causa": "tempo_decorrido", "variante": "v1", "regressao": false, "falso_aceite": false},
    {"us": "orq/155", "onda_id": 451, "ciclo": 1, "rodada": 2, "pr_url": "https://github.com/basisti/skills/pull/105", "classe_causa": "tempo_decorrido", "variante": "v2", "regressao": true, "falso_aceite": false}
  ]
}
EOF
OUT_R4_155=$(python3 "$SCRIPT" --recorrencia "$TMP/r4-rec-155.json" --us orq/155 --formato json)
assert_eq "R4 só recorrência #155: parcial com 2 classes e 1 regressão" "$(jq -r '.ciclos[0] | "\(.cobertura_recorrencia_status)|\(.classes_recorrentes)|\(.regressoes)"' <<<"$OUT_R4_155")" "parcial|2|1"
assert_eq "R4 só recorrência #155: resumo preserva 2 classes e partição 0/1/0" "$(jq -r '.resumo | "\(.total_classes_recorrentes)|\(.ciclos_recorrencia_completa)|\(.ciclos_recorrencia_parcial)|\(.ciclos_recorrencia_ausente)|\(.ciclos_sem_cobertura_recorrencia)"' <<<"$OUT_R4_155")" "2|0|1|0|0"
OUT_R4_155_MD=$(python3 "$SCRIPT" --recorrencia "$TMP/r4-rec-155.json" --us orq/155 --formato markdown)
assert_eq "R4 só recorrência #155 Markdown: exibe 2 (parcial)" "$(grep -c '2 (parcial)' <<<"$OUT_R4_155_MD")" "1"

# Recorte misto: métricas 435/436 (ausentes) + matriz #154 + recorrência #154 (sem métricas da #154)
cat >"$TMP/r4-rec-154-3r.json" <<'EOF'
{
  "achados": [
    {"us": "orq/154", "onda_id": 451, "ciclo": 1, "rodada": 1, "pr_url": "https://github.com/basisti/skills/pull/103", "classe_causa": "c1", "variante": "v1", "regressao": false, "falso_aceite": false},
    {"us": "orq/154", "onda_id": 451, "ciclo": 1, "rodada": 2, "pr_url": "https://github.com/basisti/skills/pull/103", "classe_causa": "c1", "variante": "v2", "regressao": false, "falso_aceite": false},
    {"us": "orq/154", "onda_id": 451, "ciclo": 1, "rodada": 3, "pr_url": "https://github.com/basisti/skills/pull/103", "classe_causa": "c1", "variante": "v3", "regressao": false, "falso_aceite": false}
  ]
}
EOF
OUT_R4_MISTO=$(python3 "$SCRIPT" \
  --metricas "$EXEMPLO_DIR/metricas-onda-435.json" \
  --metricas "$EXEMPLO_DIR/metricas-onda-436.json" \
  --complemento "$EXEMPLO_DIR/complemento-exemplo.json" \
  --contrato-comportamento "$TMP/matriz-154.md" \
  --recorrencia "$TMP/r4-rec-154-3r.json" \
  --formato json)
assert_eq "R4 recorte misto: #154 parcial com 1 classe e partição 0/1/3" "$(jq -r '.resumo | "\(.total_classes_recorrentes)|\(.ciclos_recorrencia_completa)|\(.ciclos_recorrencia_parcial)|\(.ciclos_recorrencia_ausente)"' <<<"$OUT_R4_MISTO")" "1|0|1|3"

# Combinar fonte parcial (R1) + fonte completa (R1+R2) sem somar duas vezes
cat >"$TMP/r4-154-rec-full.json" <<'EOF'
{
  "achados": [
    {"us": "orq/154", "ciclo": 1, "rodada": 1, "pr_url": "https://github.com/basisti/skills/pull/103", "classe_causa": "c1", "variante": "v1", "regressao": false, "falso_aceite": false},
    {"us": "orq/154", "ciclo": 1, "rodada": 1, "pr_url": "https://github.com/basisti/skills/pull/103", "classe_causa": "c2", "variante": "v1", "regressao": false, "falso_aceite": false},
    {"us": "orq/154", "ciclo": 1, "rodada": 1, "pr_url": "https://github.com/basisti/skills/pull/103", "classe_causa": "c3", "variante": "v1", "regressao": false, "falso_aceite": false},
    {"us": "orq/154", "ciclo": 1, "rodada": 1, "pr_url": "https://github.com/basisti/skills/pull/103", "classe_causa": "c4", "variante": "v1", "regressao": false, "falso_aceite": false},
    {"us": "orq/154", "ciclo": 1, "rodada": 2, "pr_url": "https://github.com/basisti/skills/pull/103", "classe_causa": "c1", "variante": "v2", "regressao": false, "falso_aceite": false},
    {"us": "orq/154", "ciclo": 1, "rodada": 2, "pr_url": "https://github.com/basisti/skills/pull/103", "classe_causa": "c5", "variante": "v1", "regressao": false, "falso_aceite": false}
  ]
}
EOF
OUT_R4_COMB=$(python3 "$SCRIPT" --metricas "$TMP/r3-154-met.json" --recorrencia "$TMP/r3-154-rec-r1.json" --recorrencia "$TMP/r4-154-rec-full.json" --formato json)
assert_eq "R4 parcial+completa sem duplicar: completa e 1 classe" "$(jq -r '.ciclos[0] | "\(.cobertura_recorrencia_status)|\(.classes_recorrentes)"' <<<"$OUT_R4_COMB")" "completa|1"

# Complemento com regressoes_extra=0 e recorrencia_verificada=false não supera parcial
cat >"$TMP/r4-extra-false.json" <<'EOF'
{"us": "orq/154", "ciclo": 1, "regressoes_extra": 0, "recorrencia_verificada": false}
EOF
OUT_R4_EXTRA=$(python3 "$SCRIPT" --metricas "$TMP/r3-154-met.json" --recorrencia "$TMP/r3-154-rec-r1.json" --complemento "$TMP/r4-extra-false.json" --formato json)
assert_eq "R4 complemento regressoes_extra=0 + recorrencia_verificada=false mantém parcial" "$(jq -r '.ciclos[0] | "\(.cobertura_recorrencia)|\(.cobertura_recorrencia_status)"' <<<"$OUT_R4_EXTRA")" "false|parcial"
assert_eq "R4 partição inequívoca no ciclo parcial: comp=0 parc=1 aus=0 sem=0" "$(jq -r '.resumo | "\(.ciclos_recorrencia_completa)|\(.ciclos_recorrencia_parcial)|\(.ciclos_recorrencia_ausente)|\(.ciclos_sem_cobertura_recorrencia)"' <<<"$OUT_R4_EXTRA")" "0|1|0|0"

# Métricas sem campo achados (achados=null) em revisão aprovada -> ausente (não comprova zero)
cat >"$TMP/r4-sem-achados.json" <<'EOF'
{
  "revisoes": [
    {"us": "orq/600", "onda_id": 451, "ciclo": 1, "rodada": 1, "resultado": "aprovada", "achados": null}
  ]
}
EOF
OUT_R4_NULL=$(python3 "$SCRIPT" --metricas "$TMP/r4-sem-achados.json" --formato json)
assert_eq "R4 métricas com achados=null: ausente e classes=null" "$(jq -r '.ciclos[0] | "\(.cobertura_recorrencia_status)|\(.classes_recorrentes)"' <<<"$OUT_R4_NULL")" "ausente|null"

# 6j. R5 confronto bidirecional de rodadas (revs ⊂ rec, avaliações extras, mesmo tamanho divergente, 0/0/0 sem registro, verificação complementar)
cat >"$TMP/r5-rec-4r.json" <<'EOF'
{
  "achados": [
    {"us": "orq/154", "ciclo": 1, "rodada": 1, "pr_url": "https://github.com/basisti/skills/pull/103", "classe_causa": "c1", "variante": "v1", "regressao": false, "falso_aceite": false},
    {"us": "orq/154", "ciclo": 1, "rodada": 1, "pr_url": "https://github.com/basisti/skills/pull/103", "classe_causa": "c2", "variante": "v1", "regressao": false, "falso_aceite": false},
    {"us": "orq/154", "ciclo": 1, "rodada": 1, "pr_url": "https://github.com/basisti/skills/pull/103", "classe_causa": "c3", "variante": "v1", "regressao": false, "falso_aceite": false},
    {"us": "orq/154", "ciclo": 1, "rodada": 1, "pr_url": "https://github.com/basisti/skills/pull/103", "classe_causa": "c4", "variante": "v1", "regressao": false, "falso_aceite": false},
    {"us": "orq/154", "ciclo": 1, "rodada": 2, "pr_url": "https://github.com/basisti/skills/pull/103", "classe_causa": "c1", "variante": "v2", "regressao": false, "falso_aceite": false},
    {"us": "orq/154", "ciclo": 1, "rodada": 2, "pr_url": "https://github.com/basisti/skills/pull/103", "classe_causa": "c5", "variante": "v1", "regressao": false, "falso_aceite": false},
    {"us": "orq/154", "ciclo": 1, "rodada": 3, "pr_url": "https://github.com/basisti/skills/pull/103", "classe_causa": "c1", "variante": "v3", "regressao": false, "falso_aceite": false},
    {"us": "orq/154", "ciclo": 1, "rodada": 4, "pr_url": "https://github.com/basisti/skills/pull/103", "classe_causa": "c1", "variante": "v4", "regressao": true, "falso_aceite": false}
  ]
}
EOF
OUT_R5_DEF=$(python3 "$SCRIPT" --metricas "$TMP/r3-154-met.json" --recorrencia "$TMP/r5-rec-4r.json" --formato json)
assert_eq "R5 2 métricas + 4 rodadas rec: parcial preservando rodadas=2 e classes=1" "$(jq -r '.ciclos[0] | "\(.cobertura_recorrencia_status)|\(.rodadas_totais)|\(.classes_recorrentes)|\(.regressoes)"' <<<"$OUT_R5_DEF")" "parcial|2|1|1"
assert_eq "R5 2 métricas + 4 rodadas rec: resumo e grupo parciais=1" "$(jq -r '"\(.resumo.ciclos_recorrencia_completa)|\(.resumo.ciclos_recorrencia_parcial)|\(.comparacao_por_complexidade_fluxo[0].ciclos_recorrencia_parcial)"' <<<"$OUT_R5_DEF")" "0|1|1"
OUT_R5_DEF_MD=$(python3 "$SCRIPT" --metricas "$TMP/r3-154-met.json" --recorrencia "$TMP/r5-rec-4r.json" --formato markdown)
assert_eq "R5 Markdown: exibe 1 (parcial) e 1 (0 completos, 1 parciais de 1)" "$(grep -c '1 (0 completos, 1 parciais de 1)' <<<"$OUT_R5_DEF_MD")" "2"

# R5 avaliações indicando rodada 3 sem resumo em métricas R1-R2
cat >"$TMP/r5-av-extra.json" <<'EOF'
{
  "avaliacoes": [
    {"us": "orq/154", "ciclo": 1, "pr_url": "https://github.com/basisti/skills/pull/103", "classe_causa": "c1", "ocorrencias_rodadas": 3, "rodadas": [1, 2, 3]}
  ]
}
EOF
OUT_R5_AV=$(python3 "$SCRIPT" --metricas "$TMP/r3-154-met.json" --recorrencia "$TMP/r5-av-extra.json" --formato json)
assert_eq "R5 avaliacoes com rodada 3 sem resumo: parcial e classes=1" "$(jq -r '.ciclos[0] | "\(.cobertura_recorrencia_status)|\(.classes_recorrentes)"' <<<"$OUT_R5_AV")" "parcial|1"

# R5 recortes de mesmo tamanho com identificadores divergentes: métricas {1, 2} vs recorrência {1, 3}
cat >"$TMP/r5-div-met.json" <<'EOF'
{
  "revisoes": [
    {"us": "orq/601", "onda_id": 451, "ciclo": 1, "rodada": 1, "resultado": "devolvida", "achados": {"bloqueante": 1, "serio": 0, "menor": 0}},
    {"us": "orq/601", "onda_id": 451, "ciclo": 1, "rodada": 2, "resultado": "aprovada", "achados": {"bloqueante": 0, "serio": 0, "menor": 0}}
  ]
}
EOF
cat >"$TMP/r5-div-rec.json" <<'EOF'
{
  "achados": [
    {"us": "orq/601", "ciclo": 1, "rodada": 1, "pr_url": "https://github.com/basisti/skills/pull/106", "classe_causa": "x", "variante": "v1", "regressao": false, "falso_aceite": false},
    {"us": "orq/601", "ciclo": 1, "rodada": 3, "pr_url": "https://github.com/basisti/skills/pull/106", "classe_causa": "x", "variante": "v2", "regressao": false, "falso_aceite": false}
  ]
}
EOF
OUT_R5_DIV=$(python3 "$SCRIPT" --metricas "$TMP/r5-div-met.json" --recorrencia "$TMP/r5-div-rec.json" --formato json)
assert_eq "R5 mesmo tamanho {1,2} vs {1,3}: parcial e classes=1" "$(jq -r '.ciclos[0] | "\(.cobertura_recorrencia_status)|\(.classes_recorrentes)"' <<<"$OUT_R5_DIV")" "parcial|1"

# R5 alinhamento completo sem exigir registro em rodada 0/0/0 (R1 tem 1 achado, R2 tem 0/0/0)
cat >"$TMP/r5-ok-rec.json" <<'EOF'
{
  "achados": [
    {"us": "orq/601", "ciclo": 1, "rodada": 1, "pr_url": "https://github.com/basisti/skills/pull/106", "classe_causa": "x", "variante": "v1", "regressao": false, "falso_aceite": false}
  ]
}
EOF
OUT_R5_OK=$(python3 "$SCRIPT" --metricas "$TMP/r5-div-met.json" --recorrencia "$TMP/r5-ok-rec.json" --formato json)
assert_eq "R5 alinhado sem exigir registro em R2 0/0/0: completa e classes=0" "$(jq -r '.ciclos[0] | "\(.cobertura_recorrencia_status)|\(.classes_recorrentes)"' <<<"$OUT_R5_OK")" "completa|0"

# R5 verificação complementar explícita (recorrencia_verificada=true) sobre defasado -> completa
cat >"$TMP/r5-verif.json" <<'EOF'
{"us": "orq/154", "ciclo": 1, "recorrencia_verificada": true}
EOF
OUT_R5_VERIF=$(python3 "$SCRIPT" --metricas "$TMP/r3-154-met.json" --recorrencia "$TMP/r5-rec-4r.json" --complemento "$TMP/r5-verif.json" --formato json)
assert_eq "R5 verificação complementar explícita: completa e classes=1" "$(jq -r '.ciclos[0] | "\(.cobertura_recorrencia_status)|\(.classes_recorrentes)"' <<<"$OUT_R5_VERIF")" "completa|1"

# 7. Coleta somente leitura via mock de `orq`
cat >"$TMP/orq-mock" <<EOF
#!/bin/bash
printf '%s\n' "\$*" >>"$TMP/orq-calls.log"
case "\$1 \$2" in
  "metricas --onda")
    cat "$EXEMPLO_DIR/metricas-onda-435.json"
    ;;
  "us recorrencia")
    echo '{"achados":[],"avaliacoes":[],"prs_aprovadas":[],"decisoes":[]}'
    ;;
  "diario --onda")
    echo '[]'
    ;;
  *)
    echo "subcomando inesperado: \$*" >&2
    exit 1
    ;;
esac
EOF
chmod +x "$TMP/orq-mock"
OUT_MOCK=$(python3 "$SCRIPT" --coletar-orq --orq-bin "$TMP/orq-mock" --onda 435 --formato json)
assert_eq "coletar-orq: leu orq/143 = 21 rodadas" "$(jq -r '.ciclos[0].rodadas_codigo' <<<"$OUT_MOCK")" "21"
assert_eq "coletar-orq: exatamente 3 chamadas somente leitura" "$(wc -l <"$TMP/orq-calls.log" | tr -d ' ')" "3"

if [ "$falhas" -gt 0 ]; then
  echo "TOTAL FALHAS: $falhas"
  exit 1
fi
echo "Todos os testes de medir-piloto.py passaram."
