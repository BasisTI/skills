#!/bin/bash
# Testes de scripts/registrar-recorrencia.sh (US #145, #158 e #181 R2).
# Doubles fiéis à CLI real do orq (App.finish grava envelope JSON multilinha em stderr).
# Tudo isolado em TMPDIR descartável; nenhuma mutação real.

set -euo pipefail

AQUI=$(cd "${BASH_SOURCE[0]%/*}" && pwd)
SCRIPT="$AQUI/../registrar-recorrencia.sh"
TMP=$(mktemp -d "${TMPDIR:-/tmp}/registrar-recorrencia-test.XXXXXX")
trap 'rm -rf "$TMP"' EXIT

FAKEBIN="$TMP/bin"
TRABALHO="$TMP/trabalho"
PEND_DIR="$TRABALHO/orq/TG-181/pendencias"
PEND_OUTRO="$TRABALHO/skills/TG-181/pendencias"
STATE="$TMP/state"
mkdir -p "$FAKEBIN" "$PEND_DIR" "$PEND_OUTRO" "$STATE"
export PATH="$FAKEBIN:$PATH"
export TEST_STATE="$STATE"
export ORQ_TRABALHO_DIR="$TRABALHO"

cat >"$FAKEBIN/orq" <<'EOF'
#!/bin/bash
set -euo pipefail
echo "$*" >>"$TEST_STATE/orq.args"

emit_err() {
  local code="$1" cause="$2" rc="${3:-1}"
  cat >&2 <<JSON
{
  "error": {
    "code": "${code}",
    "cause": "${cause}"
  }
}
JSON
  exit "$rc"
}

if [ -f "$TEST_STATE/aviso_stderr" ]; then
  echo "aviso: este orq fala a API v20 e o servidor fala a v25 (aceita v18–v25) — rode orq upgrade" >&2
fi

if [ "$1" = "version" ]; then
  if [ -f "$TEST_STATE/orq_v15" ]; then
    echo '{"versao":"2026.12.10","api":15}'
    exit 0
  fi
  echo '{"versao":"2026.12.26","api":25,"api_min":18}'
  exit 0
fi

if [ "$1" = "pend" ] && [ "$2" = "avisos-entrega" ]; then
  if [ -f "$TEST_STATE/servidor_v15" ]; then
    emit_err "servidor_desatualizado" "o cliente fala a API 25; este servidor fala a API 15" 4
  fi
  if [ -f "$TEST_STATE/cliente_desatualizado" ]; then
    emit_err "cliente_desatualizado" "este servidor aceita API 18..25; cliente fala API 16" 4
  fi
  if [ -f "$TEST_STATE/central_indisponivel" ]; then
    echo 'dial tcp 127.0.0.1:1: connect: connection refused' >&2
    exit 1
  fi
  echo '[]'
  exit 0
fi

if [ "$1" = "snapshot" ]; then
  ciclo_orq=$(cat "$TEST_STATE/snapshot_ciclo_orq" 2>/dev/null || echo 1)
  coord_nome=$(cat "$TEST_STATE/snapshot_coord" 2>/dev/null || echo "orq-historico")
  if [ -f "$TEST_STATE/snapshot_sem_us" ]; then
    printf '{"versao":1,"coordenadores":[{"nome":"%s","ondas":[{"id":477,"us":[]}]}]}\n' "$coord_nome"
    exit 0
  fi
  printf '{"versao":1,"coordenadores":[{"nome":"%s","ondas":[{"id":477,"us":[{"projeto":"orq","ref":181,"ciclo":%s,"pendencias":[]},{"projeto":"skills","ref":181,"ciclo":1,"pendencias":[]}]}]}]}\n' "$coord_nome" "$ciclo_orq"
  exit 0
fi

if [ "$1" = "us" ] && [ "$2" = "recorrencia" ]; then
  if [ -f "$TEST_STATE/recorrencia_vazia" ]; then
    echo '{"achados":[],"avaliacoes":[],"prs_aprovadas":[],"decisoes":[]}'
    exit 0
  fi
  if [ -f "$TEST_STATE/decisoes_recorrencia.json" ]; then
    cat "$TEST_STATE/decisoes_recorrencia.json"
    exit 0
  fi
  cat <<'JSON'
{
  "achados": [],
  "avaliacoes": [],
  "prs_aprovadas": [],
  "decisoes": [
    {
      "escalada_codigo": "esc-orq-181-c1-escopo_a-e1",
      "ciclo": 1,
      "rodada": 3,
      "pr_url": "https://github.com/basisti/orq/pull/110",
      "classe_causa": "escopo_a",
      "natureza": "decisao_humana",
      "status": "aberta",
      "estagio": "aguardando_decisao",
      "pendencia_chave": ""
    },
    {
      "escalada_codigo": "esc-skills-181-c1-escopo_gl-e1",
      "ciclo": 1,
      "rodada": 3,
      "pr_url": "https://gitlab.exemplo.com/basis/subgrupo/app/-/merge_requests/42",
      "classe_causa": "escopo_gl",
      "natureza": "decisao_humana",
      "status": "aberta",
      "estagio": "aguardando_decisao",
      "pendencia_chave": ""
    }
  ]
}
JSON
  exit 0
fi

if [ "$1" = "us" ] && [ "$2" = "classe-redesenho" ]; then
  # Simula validação de estágio compatível e --classes-esperadas / --incorporar-tardia
  classes=()
  esperadas=()
  tardia=0
  prev=""
  for a in "$@"; do
    case "$prev" in
      --classe) classes+=("$a") ;;
      --classes-esperadas) esperadas+=("$a") ;;
    esac
    [ "$a" = "--incorporar-tardia" ] && tardia=1
    prev="$a"
  done
  for c in "${classes[@]}"; do
    st=$(cat "$TEST_STATE/estagio_${c}" 2>/dev/null || echo "")
    if [ "$st" != "redesenho_tecnico" ]; then
      emit_err "estagio_incompativel" "classe ${c} está em estágio '${st}', esperado redesenho_tecnico" 4
    fi
  done
  if [ "$tardia" -eq 1 ]; then
    if [ -f "$TEST_STATE/redesenho_conjunto_completo" ]; then
      emit_err "conjunto_ja_completo" "conjunto anterior de redesenho já estava completo" 4
    fi
  fi
  for c in "${classes[@]}"; do
    echo "redesenho_registrado" >"$TEST_STATE/estagio_${c}"
    echo "$c" >>"$TEST_STATE/redesenho_classes_acum"
  done
  if [ "${#esperadas[@]}" -gt 0 ]; then
    qtd_acum=$(sort -u "$TEST_STATE/redesenho_classes_acum" | wc -l)
    if [ "$qtd_acum" -ge "${#esperadas[@]}" ]; then
      touch "$TEST_STATE/redesenho_conjunto_completo"
    fi
  fi
  echo '{"ok":true,"estagio":"redesenho_registrado"}'
  exit 0
fi

if [ "$1" = "us" ] && [ "$2" = "classe-escalar" ]; then
  classes=()
  fams_delta=()
  rev_fam=""
  prev=""
  for a in "$@"; do
    case "$prev" in
      --classe) classes+=("$a") ;;
      --familia-delta) fams_delta+=("$a") ;;
      --revisor-familia) rev_fam="$a" ;;
    esac
    prev="$a"
  done
  if [ -f "$TEST_STATE/veto_ativo" ]; then
    emit_err "veto_ativo" "veto humano ativo bloqueia escalada automática" 4
  fi
  for f in "${fams_delta[@]}"; do
    if [ -n "$rev_fam" ] && [ "$f" = "$rev_fam" ]; then
      emit_err "familia_igual" "revisor da mesma família do executor do delta ($f)" 4
    fi
  done
  for c in "${classes[@]}"; do
    echo "intervencao_registrada" >"$TEST_STATE/estagio_${c}"
  done
  echo '{"ok":true,"estagio":"analise_independente"}'
  exit 0
fi

if [ "$1" = "pend" ] && [ "$2" = "importar" ]; then
  echo "$*" >>"$TEST_STATE/importar.args"
  arq="$3"
  if [ -f "$TEST_STATE/falha_importar_real" ]; then
    # Espelha internal/cli/pend.go:282-297: emite estado=erro em stdout E envelope em stderr rc 2!
    printf '{"arquivo":"%s","estado":"erro","erro":"invalida"}\n' "$arq"
    emit_err "pendencia_invalida" "falha simulada no importador" 2
  fi
  if [ -f "$TEST_STATE/perda_retorno_importar" ]; then
    echo 'connection reset by peer' >&2
    exit 1
  fi
  if [ -f "$TEST_STATE/importar_vazio" ]; then
    exit 0
  fi
  if [ -f "$TEST_STATE/importar_chave_errada" ]; then
    echo '{"id":"TG-999#P1","chave":"outro/999#P1","estado":"registrada","alterado":false}'
    exit 0
  fi
  if [ -f "$TEST_STATE/importar_alterado" ]; then
    echo '{"id":"TG-181#P1","chave":"orq/181#P1","estado":"ja_registrada","alterado":true,"conteudo_divergente":true}'
    exit 0
  fi
  if [ -f "$TEST_STATE/importar_divergente_repetido" ]; then
    echo '{"id":"TG-181#P1","chave":"orq/181#P1","estado":"ja_registrada","alterado":false,"conteudo_divergente":true}'
    exit 0
  fi
  proj=$(printf '%s' "$arq" | sed -E 's#^.*/([^/]+)/TG-([0-9]+)(/[^/]+/[^/]+)?/pendencias/[^/]+\.md$#\1#')
  ref=$(printf '%s' "$arq" | sed -E 's#^.*/([^/]+)/TG-([0-9]+)(/[^/]+/[^/]+)?/pendencias/[^/]+\.md$#\2#')
  slug=$(basename "$arq" .md)
  hash=$(sha256sum "$arq" | cut -d' ' -f1)
  reg_file="$TEST_STATE/imp_${proj}_${ref}_${slug}"
  if [ -f "$reg_file" ]; then
    prev_hash=$(cat "$reg_file")
    if [ "$prev_hash" != "$hash" ]; then
      printf '{"id":"TG-%s#P1","chave":"%s/%s#P1","estado":"ja_registrada","alterado":true,"conteudo_divergente":true}\n' "$ref" "$proj" "$ref"
      exit 0
    fi
    printf '{"id":"TG-%s#P1","chave":"%s/%s#P1","estado":"ja_registrada","alterado":false,"conteudo_divergente":false}\n' "$ref" "$proj" "$ref"
    exit 0
  fi
  echo "$hash" >"$reg_file"
  printf '{"id":"TG-%s#P1","chave":"%s/%s#P1","estado":"registrada","alterado":false,"conteudo_divergente":false}\n' "$ref" "$proj" "$ref"
  exit 0
fi

if [ "$1" = "us" ] && [ "$2" = "pr-aprovar" ]; then
  if [ -f "$TEST_STATE/replay_ignorado_vigente" ]; then
    echo '{"pr_url":"https://github.com/basisti/skills/pull/100","sha":"aaaaaaa1111111","rodada":2,"ciclo":2,"versao":1,"vigente":true,"replay_ignorado":true}'
    exit 0
  fi
  if [ -f "$TEST_STATE/replay_ignorado" ]; then
    echo '{"pr_url":"https://github.com/basisti/skills/pull/100","sha":"aaaaaaa1111111","rodada":1,"ciclo":2,"versao":1,"vigente":false,"replay_ignorado":true}'
    exit 0
  fi
  ciclo=1
  prev=""
  for a in "$@"; do
    [ "$prev" = "--ciclo" ] && ciclo="$a"
    prev="$a"
  done
  printf '{"pr_url":"https://github.com/basisti/skills/pull/100","sha":"aaaaaaa1111111","rodada":9,"ciclo":%s,"versao":1,"vigente":true}\n' "$ciclo"
  exit 0
fi

if [ "$1" = "us" ] && [ "$2" = "achado" ]; then
  if [ -f "$TEST_STATE/achado_vazio" ]; then
    echo '{}'
    exit 0
  fi
  if [ -f "$TEST_STATE/achado_acao_desconhecida" ]; then
    echo '{"avaliacao":{"natureza":"tecnica","acao":"inventada"}}'
    exit 0
  fi
  if [ -f "$TEST_STATE/pr_aprovada" ]; then
    emit_err "pr_ja_aprovada_mesmo_sha" "PR já aprovada no mesmo SHA" 4
  fi
  pr_raw=""; nat=""; classe=""; rodada=1; variante=""; ev=""; just=""; imediata=0
  prev=""
  for a in "$@"; do
    case "$prev" in
      --pr) pr_raw="$a" ;;
      --natureza) nat="$a" ;;
      --classe) classe="$a" ;;
      --rodada) rodada="$a" ;;
      --variante) variante="$a" ;;
      --evidencia) ev="$a" ;;
      --justificativa) just="$a" ;;
    esac
    [ "$a" = "--decisao-humana" ] && imediata=1
    prev="$a"
  done
  printf '%s' "$ev" >"$TEST_STATE/last_evidencia"
  printf '%s' "$just" >"$TEST_STATE/last_justificativa"

  if [ -f "$TEST_STATE/episodio_humano_aberto" ]; then
    printf '{"achado":{"rodada":%d,"ciclo":1,"pr_url":"%s","classe_causa":"%s"},"avaliacao":{"natureza":"decisao_humana","estagio":"aguardando_decisao","pr_url":"%s","ocorrencias_rodadas":3,"acao":"interromper_e_decidir","decisao_unica":{"sequencia":1,"escalada_codigo":"esc-orq-180-c1-legada-e1"}}}\n' \
      "$rodada" "$pr_raw" "$classe" "$pr_raw"
    exit 0
  fi

  rep_key=$(printf '%s|%s|%s|%s' "$pr_raw" "$rodada" "$classe" "$variante" | sha256sum | cut -c1-12)
  if [ -f "$TEST_STATE/rep_${rep_key}" ]; then
    prev_ev=$(cat "$TEST_STATE/rep_${rep_key}")
    if [ "$prev_ev" != "$ev" ]; then
      emit_err "chave_idempotente_divergente" "achado já registrado com conteúdo diferente" 4
    fi
    n=$(cat "$TEST_STATE/count_${classe}" 2>/dev/null || echo 1)
  else
    echo "$ev" >"$TEST_STATE/rep_${rep_key}"
    n=$(cat "$TEST_STATE/count_${classe}" 2>/dev/null || echo 0)
    n=$((n + 1))
    echo "$n" >"$TEST_STATE/count_${classe}"
  fi

  acao="corrigir_caso"
  estagio=""
  est_atual=$(cat "$TEST_STATE/estagio_${classe}" 2>/dev/null || echo "")
  if [ "$imediata" -eq 1 ] && [ "$nat" = "decisao_humana" ]; then
    acao="interromper_e_decidir"
    estagio="aguardando_decisao"
  elif [ "$n" -eq 2 ]; then
    acao="corrigir_classe_com_matriz"
  elif [ "$n" -ge 3 ]; then
    if [ "$nat" = "tecnica" ]; then
      if [ "$est_atual" = "intervencao_registrada" ]; then
        acao="bloquear_impedimento"
        estagio="impedido"
      elif [ "$est_atual" = "redesenho_registrado" ]; then
        acao="escalar_tecnico"
        estagio="analise_pendente"
      else
        acao="redesenhar_tecnico"
        estagio="redesenho_tecnico"
        echo "redesenho_tecnico" >"$TEST_STATE/estagio_${classe}"
      fi
    else
      acao="interromper_e_decidir"
      estagio="aguardando_decisao"
    fi
  fi
  printf '{"achado":{"rodada":%d,"ciclo":1,"pr_url":"%s","classe_causa":"%s"},"avaliacao":{"natureza":"%s","estagio":"%s","pr_url":"%s","ocorrencias_rodadas":%d,"acao":"%s","variantes_anteriores":["r1: v1"],"modelos_envolvidos":["gemini-4-neon-medium","gpt-6.3-astra"],"decisao_unica":{"sequencia":1,"escalada_codigo":"esc-orq-181-c1-%s-e1","responsavel":"coordenador","proxima_acao":"revisar impedimento"}}}\n' \
    "$rodada" "$pr_raw" "$classe" "$nat" "$estagio" "$pr_raw" "$n" "$acao" "$classe"
  exit 0
fi

exit 1
EOF
chmod +x "$FAKEBIN/orq"

falhas=0
ok() { echo "ok   $1"; }
fail() { echo "FAIL $1"; falhas=$((falhas + 1)); }

# 1. Achado 4 (#528): exige --justificativa (ou --evidencia), deriva justificativa e evita colisão > 500 chars
rc_sem_just=0
"$SCRIPT" --us orq/181 --rodada 1 --pr https://github.com/BasisTI/orq/pull/110 --classe c_sem_just --severidade serio --variante "v1" >/dev/null || rc_sem_just=$?
o_ev_only=$("$SCRIPT" --us orq/181 --rodada 1 --pr https://github.com/BasisTI/orq/pull/110 --classe c_deriv --severidade serio --variante "v1" --evidencia "falha verificável no parser")
just_deriv=$(cat "$STATE/last_justificativa")
long_prefix=$(printf 'x%.0s' $(seq 1 510))
"$SCRIPT" --us orq/181 --rodada 1 --pr https://github.com/BasisTI/orq/pull/110 --classe c_long --severidade serio --variante "vlong" --justificativa "${long_prefix}A" >/dev/null
ev_a=$(cat "$STATE/last_evidencia")
rc_long_b=0
o_long_b=$("$SCRIPT" --us orq/181 --rodada 1 --pr https://github.com/BasisTI/orq/pull/110 --classe c_long --severidade serio --variante "vlong" --justificativa "${long_prefix}B") || rc_long_b=$?
ev_b=$(cat "$STATE/last_evidencia")
if [ "$rc_sem_just" -eq 2 ] && [ "$(jq -r '.sinal' <<<"$o_ev_only")" = "corrigir_caso" ] && \
   [ "$just_deriv" = "falha verificável no parser" ] && \
   [ "${#ev_a}" -le 500 ] && [ "${#ev_b}" -le 500 ] && [ "$ev_a" != "$ev_b" ] && \
   [ "$rc_long_b" -eq 1 ] && [ "$(jq -r '.sinal' <<<"$o_long_b")" = "conflito_classificacao" ]; then
  ok "achado #528: recusa ausência de justificativa/evidência (saída 2), deriva de --evidencia e distingue >500 chars via hash"
else
  fail "achado #528: rc_sem=$rc_sem_just deriv=$just_deriv lenA=${#ev_a} rc_b=$rc_long_b out_b=$o_long_b"
fi

# 2. Achado 5 (#529): recorrência técnica 1ª→3ª, R4 sem redesenho, simulação real de classe-redesenho
#    (estagio_incompativel, classe tardia com conjunto incompleto vs completo) e classe-escalar (famílias delta + veto)
touch "$STATE/aviso_stderr"
o1=$("$SCRIPT" --us orq/181 --rodada 1 --pr https://github.com/BasisTI/orq/pull/110 --classe c_tec --severidade bloqueante --variante "v1" --justificativa "defeito 1")
o2=$("$SCRIPT" --us orq/181 --rodada 2 --pr https://github.com/BasisTI/orq/pull/110 --classe c_tec --severidade bloqueante --variante "v2" --justificativa "defeito 2")
o3=$("$SCRIPT" --us orq/181 --rodada 3 --pr https://github.com/BasisTI/orq/pull/110 --classe c_tec --severidade bloqueante --variante "v3" --justificativa "defeito 3")
o4_sem_red=$("$SCRIPT" --us orq/181 --rodada 4 --pr https://github.com/BasisTI/orq/pull/110 --classe c_tec --severidade bloqueante --variante "v4a" --justificativa "sem redesenho")
# Misturar classe em outro estágio em classe-redesenho falha com estagio_incompativel
echo "analise_pendente" >"$STATE/estagio_c_outro"
rc_est_inc=0
orq us classe-redesenho orq/181 --rodada 3 --pr https://github.com/basisti/orq/pull/110 --classe c_tec --classe c_outro >/dev/null 2>&1 || rc_est_inc=$?
# Redesenho com conjunto incompleto aceita classe tardia depois; completo recusa nova tardia
echo "redesenho_tecnico" >"$STATE/estagio_c_tardia"
orq us classe-redesenho orq/181 --rodada 3 --pr https://github.com/basisti/orq/pull/110 --classe c_tec --classes-esperadas c_tec --classes-esperadas c_tardia >/dev/null
orq us classe-redesenho orq/181 --rodada 3 --pr https://github.com/basisti/orq/pull/110 --classe c_tardia --classes-esperadas c_tec --classes-esperadas c_tardia --incorporar-tardia >/dev/null
echo "redesenho_tecnico" >"$STATE/estagio_c_tardia2"
rc_tard_comp=0
orq us classe-redesenho orq/181 --rodada 3 --pr https://github.com/basisti/orq/pull/110 --classe c_tardia2 --incorporar-tardia >/dev/null 2>&1 || rc_tard_comp=$?
o4_com_red=$("$SCRIPT" --us orq/181 --rodada 5 --pr https://github.com/BasisTI/orq/pull/110 --classe c_tec --severidade bloqueante --variante "v4b" --justificativa "apos redesenho")
# Escalada técnica respeita veto ativo e separação de famílias do delta
touch "$STATE/veto_ativo"
rc_veto=0
orq us classe-escalar orq/181 --rodada 5 --pr https://github.com/basisti/orq/pull/110 --classe c_tec --modo analise_independente --familia-delta gemini --revisor-familia gpt >/dev/null 2>&1 || rc_veto=$?
rm -f "$STATE/veto_ativo"
rc_fam=0
orq us classe-escalar orq/181 --rodada 5 --pr https://github.com/basisti/orq/pull/110 --classe c_tec --modo analise_independente --familia-delta gemini --familia-delta gpt --revisor-familia gpt >/dev/null 2>&1 || rc_fam=$?
orq us classe-escalar orq/181 --rodada 5 --pr https://github.com/basisti/orq/pull/110 --classe c_tec --modo analise_independente --familia-delta gemini --revisor-familia gpt >/dev/null
o5_imp=$("$SCRIPT" --us orq/181 --rodada 6 --pr https://github.com/BasisTI/orq/pull/110 --classe c_tec --severidade bloqueante --variante "v5" --justificativa "apos intervencao")
rm -f "$STATE/aviso_stderr"

if [ "$(jq -r '.sinal' <<<"$o1")" = "corrigir_caso" ] && \
   [ "$(jq -r '.sinal' <<<"$o2")" = "corrigir_classe_com_matriz" ] && \
   [ "$(jq -r '.sinal' <<<"$o3")" = "redesenhar_tecnico" ] && \
   [ "$(jq -r '.sinal' <<<"$o4_sem_red")" = "redesenhar_tecnico" ] && \
   [ "$rc_est_inc" -eq 4 ] && [ "$rc_tard_comp" -eq 4 ] && \
   [ "$(jq -r '.sinal' <<<"$o4_com_red")" = "escalar_tecnico" ] && \
   [ "$rc_veto" -eq 4 ] && [ "$rc_fam" -eq 4 ] && \
   [ "$(jq -r '.sinal' <<<"$o5_imp")" = "bloquear_impedimento" ] && \
   [ "$(ls -A "$PEND_DIR" | wc -l)" -eq 0 ]; then
  ok "achado #529: fluxo técnico completo com classe-redesenho (estágio/tardia), classe-escalar (veto/família delta) e impedimento"
else
  fail "achado #529: o3=$o3 rc_est=$rc_est_inc rc_tard=$rc_tard_comp o4=$o4_com_red rc_veto=$rc_veto rc_fam=$rc_fam o5=$o5_imp"
fi

# 3. Achado 1 (#525): canal_erro_cli — stderr multilinha + aviso antes de JSON (pr_ja_aprovada_mesmo_sha e chave_idempotente_divergente)
touch "$STATE/aviso_stderr" "$STATE/pr_aprovada"
rc_pr_ap=0
out_pr_ap=$("$SCRIPT" --us orq/181 --rodada 3 --pr https://github.com/BasisTI/orq/pull/110 --classe c_tec --severidade serio --variante "v1" --sha aaaaaaa --justificativa "teste") || rc_pr_ap=$?
rm -f "$STATE/pr_aprovada"
o_r1_tec=$("$SCRIPT" --us orq/181 --rodada 1 --pr https://github.com/BasisTI/orq/pull/110 --classe c_replay --severidade serio --variante "mesma_var" --justificativa "bug tecnico")
rc_conf=0
o_conf=$("$SCRIPT" --us orq/181 --rodada 1 --pr https://github.com/BasisTI/orq/pull/110 --classe c_replay --severidade serio --variante "mesma_var" --natureza decisao_humana --decisao-humana --justificativa "reclassificar") || rc_conf=$?
rm -f "$STATE/aviso_stderr"
if [ "$rc_pr_ap" -eq 3 ] && [ "$(jq -r '.sinal' <<<"$out_pr_ap")" = "pr_ja_aprovada_mesmo_sha" ] && \
   [ "$(jq -r '.sinal' <<<"$o_r1_tec")" = "corrigir_caso" ] && \
   [ "$rc_conf" -eq 1 ] && [ "$(jq -r '.sinal' <<<"$o_conf")" = "conflito_classificacao" ]; then
  ok "achado #525: extrai envelope JSON multilinha em stderr com aviso (pr_ja_aprovada_mesmo_sha saída 3 e conflito_classificacao saída 1)"
else
  fail "achado #525 stderr: rc_pr=$rc_pr_ap out_pr=$out_pr_ap rc_conf=$rc_conf out_conf=$o_conf"
fi

# 4. Achado 6 (#530): resposta_achado — {} ou ação desconhecida com rc 0 falha com resposta_invalida
touch "$STATE/achado_vazio"
rc_vaz_ach=0
out_vaz_ach=$("$SCRIPT" --us orq/181 --rodada 1 --pr https://github.com/BasisTI/orq/pull/110 --classe c_vaz --severidade serio --variante "v1" --justificativa "teste") || rc_vaz_ach=$?
rm -f "$STATE/achado_vazio"
touch "$STATE/achado_acao_desconhecida"
rc_desc_ach=0
out_desc_ach=$("$SCRIPT" --us orq/181 --rodada 1 --pr https://github.com/BasisTI/orq/pull/110 --classe c_desc --severidade serio --variante "v1" --justificativa "teste") || rc_desc_ach=$?
rm -f "$STATE/achado_acao_desconhecida"
if [ "$rc_vaz_ach" -eq 1 ] && [ "$(jq -r '.sinal' <<<"$out_vaz_ach")" = "resposta_invalida" ] && \
   [ "$rc_desc_ach" -eq 1 ] && [ "$(jq -r '.sinal' <<<"$out_desc_ach")" = "resposta_invalida" ]; then
  ok "achado #530: rejeita {} e ação desconhecida de us achado com resposta_invalida (saída 1)"
else
  fail "achado #530: vaz=$rc_vaz_ach/$out_vaz_ach desc=$rc_desc_ach/$out_desc_ach"
fi

# 5. Achado 8 (#532): identidade_pr — rejeita segmento interno vazio (//) antes de registrar ou aprovar
rc_slash_ach=0
"$SCRIPT" --us orq/181 --rodada 1 --pr "https://github.com/BasisTI//skills/pull/110" --classe c_sl --severidade serio --variante "v1" --justificativa "teste" >/dev/null || rc_slash_ach=$?
rc_slash_ap=0
"$SCRIPT" --aprovar-pr --us orq/181 --rodada 1 --pr "https://github.com/BasisTI//skills/pull/110" --sha aaaaaaa1111111 >/dev/null || rc_slash_ap=$?
if [ "$rc_slash_ach" -eq 2 ] && [ "$rc_slash_ap" -eq 2 ]; then
  ok "achado #532: URL com segmento interno vazio (//) recusada antes de registrar ou aprovar (paridade IdentidadePR)"
else
  fail "achado #532: rc_ach=$rc_slash_ach rc_ap=$rc_slash_ap"
fi

# 6. Episódio humano/legado já aberto prevalecendo sobre entrada técnica NÃO rotula CLI antiga
touch "$STATE/episodio_humano_aberto"
o_prev=$("$SCRIPT" --us orq/181 --rodada 3 --pr https://github.com/BasisTI/orq/pull/110 --classe identidade_destino --severidade serio --variante "recorrencia" --justificativa "tecnica")
rm -f "$STATE/episodio_humano_aberto"
if [ "$(jq -r '.sinal' <<<"$o_prev")" = "interromper_e_decidir" ] && \
   [ "$(jq -r '.natureza' <<<"$o_prev")" = "decisao_humana" ] && \
   [ "$(jq -r '.episodio_previo_preservado' <<<"$o_prev")" = "true" ]; then
  ok "episódio humano/legado já aberto prevalecendo é preservado (episodio_previo_preservado=true)"
else
  fail "episódio humano prévio: $o_prev"
fi

# 7. Fixtures de lote com opções canônicas do catálogo (opcoesEpisodio) — Achado 3 (#527)
ITENS="$TMP/itens.json"
ITENS_DIV="$TMP/itens_div.json"
ITENS_OPT_RUIM="$TMP/itens_opt_ruim.json"
ITENS_SKILLS="$TMP/itens_skills.json"
ITENS_LIVRE="$TMP/itens_livre.json"

cat >"$ITENS" <<'EOF'
[
  {
    "codigo": "escopo_a",
    "titulo": "Decidir escopo A",
    "classe_causa": "escopo_a",
    "escalada_codigo": "esc-orq-181-c1-escopo_a-e1",
    "efeito": "Altera contrato público da CLI",
    "recomendacao": "Redesenhar a invariante antes de nova rodada",
    "opcoes": [
      {"id": 1, "titulo": "Redesenhar a invariante da classe escopo_a antes de nova rodada", "descricao": "Unifica a fonte de verdade da classe.", "recomendada": true, "acao": "resolver_episodio"},
      {"id": 2, "titulo": "Aceitar limite documentado e isolar a variante residual", "descricao": "Encerrar o episódio e registrar o limite e a variante residual.", "recomendada": false, "acao": "resolver_episodio"},
      {"id": 3, "titulo": "Adiar a decisão", "descricao": "Avaliar em outro momento.", "recomendada": false, "acao": "adiar"}
    ]
  }
]
EOF
sed 's/Altera contrato público da CLI/EFEITO DIVERGENTE/' "$ITENS" >"$ITENS_DIV"
sed 's/Redesenhar a invariante da classe escopo_a antes de nova rodada/Manter compatibilidade/' "$ITENS" >"$ITENS_OPT_RUIM"

cat >"$ITENS_SKILLS" <<'EOF'
[
  {
    "codigo": "escopo_gl",
    "titulo": "Decidir escopo GitLab",
    "classe_causa": "escopo_gl",
    "escalada_codigo": "esc-skills-181-c1-escopo_gl-e1",
    "efeito": "Escopo no subgrupo GitLab",
    "recomendacao": "Redesenhar a invariante",
    "opcoes": [
      {"id": 1, "titulo": "Redesenhar a invariante da classe escopo_gl antes de nova rodada", "descricao": "Unifica a fonte de verdade da classe.", "recomendada": true, "acao": "resolver_episodio"},
      {"id": 2, "titulo": "Aceitar limite documentado e isolar a variante residual", "descricao": "Encerrar o episódio e registrar o limite e a variante residual.", "recomendada": false, "acao": "resolver_episodio"}
    ]
  }
]
EOF

cat >"$ITENS_LIVRE" <<'EOF'
[
  {
    "codigo": "produto_livre",
    "titulo": "Escolha de produto sem vínculo a episódio",
    "efeito": "Define nomenclatura exibida",
    "recomendacao": "Usar opção 1",
    "opcoes": [
      {"id": 1, "titulo": "Manter nome atual", "descricao": "Sem mudança de UI.", "recomendada": true, "acao": ""},
      {"id": 2, "titulo": "Adotar nome novo", "descricao": "Atualiza rótulo.", "recomendada": false, "acao": ""}
    ]
  }
]
EOF

# Achado 3 (#527): recusa opção resolver_episodio fora do catálogo em item vinculado (saída 2, 0 arquivos)
rc_opt=0
"$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 3 --pr https://github.com/BasisTI/orq/pull/110 --itens-json "$ITENS_OPT_RUIM" --pendencias-dir "$PEND_DIR" >/dev/null || rc_opt=$?
if [ "$rc_opt" -eq 2 ] && [ "$(ls -A "$PEND_DIR" | wc -l)" -eq 0 ]; then
  ok "achado #527: opção resolver_episodio fora do catálogo em item vinculado recusada (saída 2, 0 arquivos)"
else
  fail "achado #527: rc_opt=$rc_opt arqs=$(ls -A "$PEND_DIR" | wc -l)"
fi

# 8. Achado 2 (#526): destino_lote — ciclo antigo (vigente=2, pedido=1), coordenador divergente, US ausente,
#    escalada ausente em recorrencia vazia: TODOS recusados ANTES de criar arquivo ou chamar pend importar!
rm -f "$STATE/importar.args"
echo 2 >"$STATE/snapshot_ciclo_orq"
rc_ciclo=0
out_ciclo=$("$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 3 --pr https://github.com/BasisTI/orq/pull/110 --itens-json "$ITENS" --pendencias-dir "$PEND_DIR") || rc_ciclo=$?
echo 1 >"$STATE/snapshot_ciclo_orq"

rc_coord=0
out_coord=$("$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 3 --pr https://github.com/BasisTI/orq/pull/110 --coord outro --itens-json "$ITENS" --pendencias-dir "$PEND_DIR") || rc_coord=$?

touch "$STATE/recorrencia_vazia"
rc_esc=0
out_esc=$("$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 3 --pr https://github.com/BasisTI/orq/pull/110 --itens-json "$ITENS" --pendencias-dir "$PEND_DIR") || rc_esc=$?
rm -f "$STATE/recorrencia_vazia"

rc_proj=0
out_proj=$("$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 3 --pr https://github.com/BasisTI/orq/pull/110 --itens-json "$ITENS" --pendencias-dir "$PEND_OUTRO") || rc_proj=$?

if [ "$rc_ciclo" -eq 2 ] && [ "$(jq -r '.sinal' <<<"$out_ciclo")" = "destino_incompativel" ] && \
   [ "$rc_coord" -eq 2 ] && [ "$(jq -r '.sinal' <<<"$out_coord")" = "destino_incompativel" ] && \
   [ "$rc_esc" -eq 2 ] && [ "$(jq -r '.sinal' <<<"$out_esc")" = "destino_incompativel" ] && \
   [ "$rc_proj" -eq 2 ] && [ "$(jq -r '.sinal' <<<"$out_proj")" = "destino_incompativel" ] && \
   [ "$(ls -A "$PEND_DIR" | wc -l)" -eq 0 ] && [ ! -e "$STATE/importar.args" ]; then
  ok "achado #526: ciclo antigo, coord divergente, escalada ausente e outro projeto recusados ANTES de criar arquivo ou chamar importar"
else
  fail "achado #526: ciclo=$rc_ciclo coord=$rc_coord esc=$rc_esc proj=$rc_proj arqs=$(ls -A "$PEND_DIR" | wc -l)"
fi

# 9. Canonização + lote vinculado canônico + item livre sem vínculo + replay idêntico + divergente
lote1=$("$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 3 --pr "https://github.com/BasisTI/orq/pull/0110/files?w=1" --coord orq-historico --itens-json "$ITENS" --pendencias-dir "$PEND_DIR")
lote2=$("$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 3 --pr "http://github.com:80/basisti/orq/pull/110/" --coord orq-historico --itens-json "$ITENS" --pendencias-dir "$PEND_DIR")
lote_livre=$("$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 4 --pr "https://github.com/BasisTI/orq/pull/110" --coord orq-historico --itens-json "$ITENS_LIVRE" --pendencias-dir "$PEND_DIR")
lote_skills=$("$SCRIPT" --fechar-lote-decisao --us skills/181 --ciclo 1 --rodada 3 --pr "https://gitlab.exemplo.com/Basis/SubGrupo/App/-/merge_requests/0042/diffs" --coord orq-historico --itens-json "$ITENS_SKILLS" --pendencias-dir "$PEND_OUTRO")
rc_div=0
lote_div=$("$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 3 --pr "https://github.com/basisti/orq/pull/110" --coord orq-historico --itens-json "$ITENS_DIV" --pendencias-dir "$PEND_DIR") || rc_div=$?
if [ "$(jq -r '.sinal' <<<"$lote1")" = "lote_decisao_publicado" ] && \
   [ "$(jq -r '.replay' <<<"$lote1")" = "false" ] && \
   [ "$(jq -r '.replay' <<<"$lote2")" = "true" ] && \
   [ "$(jq -r '.pendencia_arquivo' <<<"$lote1")" = "$(jq -r '.pendencia_arquivo' <<<"$lote2")" ] && \
   [ "$(jq -r '.sinal' <<<"$lote_livre")" = "lote_decisao_publicado" ] && \
   [ "$(jq -r '.chave' <<<"$lote_skills")" = "skills/181#P1" ] && \
   [ "$rc_div" -eq 1 ] && [ "$(jq -r '.sinal' <<<"$lote_div")" = "lote_divergente" ]; then
  ok "lote canônico vinculado, item livre sem vínculo, GitLab com subgrupos, replay e divergência aprovados"
else
  fail "lotes: l1=$lote1 l2=$lote2 livre=$lote_livre skills=$lote_skills div=$rc_div/$lote_div"
fi

# 10. Achado 1 (#525) em pend importar: stdout estado=erro + stderr pendencia_invalida rc 2 -> erro_importacao_lote + limpa arquivo!
PEND_R5="$TRABALHO/orq/TG-181/revisao/r5/pendencias"
mkdir -p "$PEND_R5"
touch "$STATE/falha_importar_real"
rc_imp=0
out_imp=$("$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 5 --pr https://github.com/BasisTI/orq/pull/110 --itens-json "$ITENS_LIVRE" --pendencias-dir "$PEND_R5") || rc_imp=$?
rm -f "$STATE/falha_importar_real"
# Timeout preserva arquivo e replay idêntico posterior reimporta e confirma vínculo
touch "$STATE/perda_retorno_importar"
rc_inc=0
out_inc=$("$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 5 --pr https://github.com/BasisTI/orq/pull/110 --itens-json "$ITENS_LIVRE" --pendencias-dir "$PEND_R5") || rc_inc=$?
rm -f "$STATE/perda_retorno_importar"
out_rep_ok=$("$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 5 --pr https://github.com/BasisTI/orq/pull/110 --itens-json "$ITENS_LIVRE" --pendencias-dir "$PEND_R5")
if [ "$rc_imp" -eq 1 ] && [ "$(jq -r '.sinal' <<<"$out_imp")" = "erro_importacao_lote" ] && \
   [ "$rc_inc" -eq 1 ] && [ "$(jq -r '.sinal' <<<"$out_inc")" = "importacao_incerta" ] && \
   [ "$(jq -r '.sinal' <<<"$out_rep_ok")" = "lote_decisao_publicado" ] && \
   [ "$(jq -r '.chave' <<<"$out_rep_ok")" = "orq/181#P1" ]; then
  ok "achado #525 importar: recusa stderr rc 2 limpa arquivo (erro_importacao_lote); timeout preserva e replay confirma vínculo"
else
  fail "importar: imp=$rc_imp/$out_imp inc=$rc_inc/$out_inc rep=$out_rep_ok"
fi

# 11. JSON vazio, chave errada, alterado/conteudo_divergente e sonda fail-closed (CLI v15, servidor v15, cliente_desatualizado, indisponível)
touch "$STATE/importar_vazio"
rc_vaz=0; out_vaz=$("$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 6 --pr https://github.com/BasisTI/orq/pull/110 --itens-json "$ITENS_LIVRE" --pendencias-dir "$PEND_R5") || rc_vaz=$?
rm -f "$STATE/importar_vazio"
touch "$STATE/importar_chave_errada"
rc_ch=0; out_ch=$("$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 7 --pr https://github.com/BasisTI/orq/pull/110 --itens-json "$ITENS_LIVRE" --pendencias-dir "$PEND_R5") || rc_ch=$?
rm -f "$STATE/importar_chave_errada"
touch "$STATE/importar_divergente_repetido"
rc_drep=0; out_drep=$("$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 8 --pr https://github.com/BasisTI/orq/pull/110 --itens-json "$ITENS_LIVRE" --pendencias-dir "$PEND_R5") || rc_drep=$?
rm -f "$STATE/importar_divergente_repetido"

PEND_ISO="$TRABALHO/orq/TG-181/revisao/r10/pendencias"
mkdir -p "$PEND_ISO"
touch "$STATE/orq_v15"
rc_v15=0; out_v15=$("$SCRIPT" --us orq/181 --rodada 1 --pr https://github.com/BasisTI/orq/pull/110 --classe c_v15 --severidade bloqueante --variante "v1" --justificativa "v1") || rc_v15=$?
rm -f "$STATE/orq_v15"
touch "$STATE/servidor_v15"
rc_srv15=0; out_srv15=$("$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 10 --pr https://github.com/BasisTI/orq/pull/110 --itens-json "$ITENS_LIVRE" --pendencias-dir "$PEND_ISO") || rc_srv15=$?
rm -f "$STATE/servidor_v15"
touch "$STATE/cliente_desatualizado"
rc_cli=0; out_cli=$("$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 10 --pr https://github.com/BasisTI/orq/pull/110 --itens-json "$ITENS_LIVRE" --pendencias-dir "$PEND_ISO") || rc_cli=$?
rm -f "$STATE/cliente_desatualizado"
touch "$STATE/central_indisponivel"
rc_ind=0; out_ind=$("$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 10 --pr https://github.com/BasisTI/orq/pull/110 --itens-json "$ITENS_LIVRE" --pendencias-dir "$PEND_ISO") || rc_ind=$?
rm -f "$STATE/central_indisponivel"

if [ "$rc_vaz" -eq 1 ] && [ "$(jq -r '.sinal' <<<"$out_vaz")" = "importacao_incerta" ] && \
   [ "$rc_ch" -eq 1 ] && [ "$(jq -r '.sinal' <<<"$out_ch")" = "importacao_incerta" ] && \
   [ "$rc_drep" -eq 1 ] && [ "$(jq -r '.sinal' <<<"$out_drep")" = "lote_divergente" ] && \
   [ "$rc_v15" -eq 4 ] && [ "$(jq -r '.sinal' <<<"$out_v15")" = "orq_desatualizado" ] && \
   [ "$rc_srv15" -eq 4 ] && [ "$(jq -r '.sinal' <<<"$out_srv15")" = "orq_desatualizado" ] && \
   [ "$rc_cli" -eq 4 ] && [ "$(jq -r '.sinal' <<<"$out_cli")" = "orq_desatualizado" ] && \
   [ "$rc_ind" -eq 1 ] && [ "$(jq -r '.sinal' <<<"$out_ind")" = "central_indisponivel" ] && \
   [ "$(ls -A "$PEND_ISO" | wc -l)" -eq 0 ]; then
  ok "validação estruturada de importar e sonda fail-closed (v15, servidor_v15, cliente_desatualizado, indisponível) com 0 arquivos"
else
  fail "importar/sonda: vaz=$rc_vaz ch=$rc_ch drep=$rc_drep v15=$rc_v15 srv15=$rc_srv15 cli=$rc_cli ind=$rc_ind"
fi

# 12. Regressões #145 preservadas: --aprovar-pr com --ciclo explícito, replay_ignorado (false/true)
out_ap=$("$SCRIPT" --aprovar-pr --us orq/181 --ciclo 2 --rodada 9 --pr https://github.com/BasisTI/skills/pull/100 --sha aaaaaaa1111111 --modelo gpt-6.3-astra)
touch "$STATE/replay_ignorado"
out_rep_f=$("$SCRIPT" --aprovar-pr --us orq/181 --ciclo 2 --rodada 1 --pr https://github.com/BasisTI/skills/pull/100 --sha aaaaaaa1111111)
rm -f "$STATE/replay_ignorado"
touch "$STATE/replay_ignorado_vigente"
out_rep_t=$("$SCRIPT" --aprovar-pr --us orq/181 --ciclo 2 --rodada 1 --pr https://github.com/BasisTI/skills/pull/100 --sha aaaaaaa1111111)
rm -f "$STATE/replay_ignorado_vigente"
if [ "$(jq -r '.sinal' <<<"$out_ap")" = "pr_aprovada" ] && \
   [ "$(jq -r '.resultado.ciclo' <<<"$out_ap")" = "2" ] && \
   [ "$(jq -r '.sinal' <<<"$out_rep_f")" = "replay_ignorado" ] && [ "$(jq -r '.vigente' <<<"$out_rep_f")" = "false" ] && \
   [ "$(jq -r '.sinal' <<<"$out_rep_t")" = "replay_ignorado" ] && [ "$(jq -r '.vigente' <<<"$out_rep_t")" = "true" ]; then
  ok "regressões #145 preservadas: --aprovar-pr com --ciclo e replay_ignorado (false/true)"
else
  fail "regressões #145: ap=$out_ap rep_f=$out_rep_f rep_t=$out_rep_t"
fi

if [ "$falhas" -gt 0 ]; then
  echo "FALHOU: $falhas caso(s)"
  exit 1
fi
echo "OK: todos os casos de registrar-recorrencia.sh passaram"
