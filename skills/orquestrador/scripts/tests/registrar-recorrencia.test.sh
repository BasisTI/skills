#!/bin/bash
# Testes de scripts/registrar-recorrencia.sh (US #145, #158 e #181 R3).
# Doubles fiéis à CLI real do orq (App.finish grava envelope JSON multilinha em stderr;
# RevisaoClasseDecisao usa escalada_rodada; RegistrarRedesenhoTecnico exige conjunto fechado).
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
unset ORQ_COORD HERDR_PANE_ID || true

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
  if [ -f "$TEST_STATE/snapshot_multi_coord" ]; then
    printf '{"versao":1,"coordenadores":[{"nome":"%s","pane_id":"wA:pAH","ondas":[{"id":477,"us":[{"projeto":"orq","ref":181,"ciclo":%s,"pendencias":[]}]}]},{"nome":"outro","pane_id":"wA:pOUTRO","ondas":[{"id":478,"us":[]}]}]}\n' "$coord_nome" "$ciclo_orq"
    exit 0
  fi
  if [ -f "$TEST_STATE/snapshot_sem_us" ]; then
    printf '{"versao":1,"coordenadores":[{"nome":"%s","pane_id":"wA:pAH","ondas":[{"id":477,"us":[]}]}]}\n' "$coord_nome"
    exit 0
  fi
  printf '{"versao":1,"coordenadores":[{"nome":"%s","pane_id":"wA:pAH","ondas":[{"id":477,"us":[{"projeto":"orq","ref":181,"ciclo":%s,"pendencias":[]},{"projeto":"skills","ref":181,"ciclo":1,"pendencias":[]}]}]}]}\n' "$coord_nome" "$ciclo_orq"
  exit 0
fi

if [ "$1" = "us" ] && [ "$2" = "recorrencia" ]; then
  if [ -f "$TEST_STATE/recorrencia_vazia" ]; then
    echo '{"achados":[],"avaliacoes":[],"prs_aprovadas":[],"decisoes":[]}'
    exit 0
  fi
  esc_rod=$(cat "$TEST_STATE/escalada_rodada_escopo_a" 2>/dev/null || echo 3)
  cat <<JSON
{
  "achados": [],
  "avaliacoes": [],
  "prs_aprovadas": [],
  "decisoes": [
    {
      "escalada_codigo": "esc-orq-181-c1-escopo_a-e1",
      "ciclo": 1,
      "primeira_rodada": 1,
      "escalada_rodada": ${esc_rod},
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
      "primeira_rodada": 1,
      "escalada_rodada": 3,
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
  # Espelha recorrencia_tecnica.go:366-564: 7 campos obrigatórios, classes == classes-esperadas,
  # cobertura de todas as classes em redesenho_tecnico, rodada == max_rodada observada e
  # inclusão de todas as classes já no lote anterior em --incorporar-tardia.
  classes=(); esperadas=(); tardia=0
  causa=""; regra=""; mudanca=""; evs=""; cval=""; cinv=""; regr=""; lote_id=""; rodada_req=""
  prev=""
  for a in "$@"; do
    case "$prev" in
      --classe) classes+=("$a") ;;
      --classes-esperadas) esperadas+=("$a") ;;
      --causa) causa="$a" ;;
      --regra) regra="$a" ;;
      --mudanca) mudanca="$a" ;;
      --evidencias) evs="$a" ;;
      --controles-validos) cval="$a" ;;
      --controles-invalidos) cinv="$a" ;;
      --regressoes) regr="$a" ;;
      --lote-id) lote_id="$a" ;;
      --rodada) rodada_req="$a" ;;
    esac
    [ "$a" = "--incorporar-tardia" ] && tardia=1
    prev="$a"
  done
  if [ -z "$causa" ] || [ -z "$regra" ] || [ -z "$mudanca" ] || [ -z "$evs" ] || [ -z "$cval" ] || [ -z "$cinv" ] || [ -z "$regr" ]; then
    emit_err "uso" "os 7 campos do redesenho são obrigatórios" 2
  fi
  cls_norm=$(printf '%s\n' "${classes[@]}" | sort -u | paste -sd, -)
  if [ "${#esperadas[@]}" -gt 0 ]; then
    esp_norm=$(printf '%s\n' "${esperadas[@]}" | sort -u | paste -sd, -)
    if [ "$cls_norm" != "$esp_norm" ]; then
      emit_err "conjunto_triagem_divergente" "classes ($cls_norm) divergem de classes-esperadas ($esp_norm)" 4
    fi
  fi
  # B7: todas as classes atualmente abertas em redesenho_tecnico devem estar cobertas
  for f_est in "$TEST_STATE"/estagio_*; do
    [ -f "$f_est" ] || continue
    if [ "$(cat "$f_est")" = "redesenho_tecnico" ]; then
      cl_ab="${f_est##*estagio_}"
      if ! printf '%s\n' "${classes[@]}" | grep -qxF "$cl_ab"; then
        emit_err "conjunto_redesenho_incompleto" "falta classe aberta em redesenho_tecnico: ${cl_ab}" 4
      fi
    fi
  done
  if [ "$tardia" -eq 1 ]; then
    prev_lote=$(cat "$TEST_STATE/redesenho_lote_id" 2>/dev/null || echo "")
    prev_rod=$(cat "$TEST_STATE/redesenho_rodada" 2>/dev/null || echo "")
    if [ -z "$prev_lote" ] || [ "$prev_rod" != "$rodada_req" ]; then
      emit_err "lote_redesenho_inexistente_na_rodada" "não existe redesenho prévio na rodada ${rodada_req}" 4
    fi
    if [ -n "$lote_id" ] && [ "$lote_id" != "$prev_lote" ]; then
      emit_err "lote_redesenho_divergente" "incorporar-tardia exige preservar o mesmo lote anterior" 4
    fi
    # Exige inclusão de TODAS as classes já gravadas no lote anterior!
    while IFS= read -r cl_ex; do
      [ -n "$cl_ex" ] || continue
      if ! printf '%s\n' "${classes[@]}" | grep -qxF "$cl_ex"; then
        emit_err "conjunto_redesenho_incompleto" "incorporação tardia omitiu classe já no lote: ${cl_ex}" 4
      fi
    done <"$TEST_STATE/redesenho_lote_classes"
    for c in "${classes[@]}"; do
      st=$(cat "$TEST_STATE/estagio_${c}" 2>/dev/null || echo "")
      if [ "$st" != "redesenho_tecnico" ] && [ "$st" != "redesenho_registrado" ]; then
        emit_err "estagio_incompativel" "classe ${c} está em estágio '${st}'" 4
      fi
    done
  else
    for c in "${classes[@]}"; do
      st=$(cat "$TEST_STATE/estagio_${c}" 2>/dev/null || echo "")
      if [ "$st" != "redesenho_tecnico" ]; then
        emit_err "estagio_incompativel" "classe ${c} está em estágio '${st}', esperado redesenho_tecnico" 4
      fi
    done
  fi
  # Valida rodada == max_rodada observada para cada classe
  for c in "${classes[@]}"; do
    mr=$(cat "$TEST_STATE/max_rodada_${c}" 2>/dev/null || echo 0)
    if [ "$mr" -eq 0 ] || [ "$rodada_req" != "$mr" ]; then
      emit_err "rodada_divergente" "classe ${c} declarou rodada ${rodada_req}, mas observada é ${mr}" 4
    fi
  done
  if [ "$tardia" -eq 0 ]; then
    echo "$lote_id" >"$TEST_STATE/redesenho_lote_id"
    echo "$rodada_req" >"$TEST_STATE/redesenho_rodada"
  fi
  printf '%s\n' "${classes[@]}" | sort -u >"$TEST_STATE/redesenho_lote_classes"
  for c in "${classes[@]}"; do
    echo "redesenho_registrado" >"$TEST_STATE/estagio_${c}"
  done
  printf '{"lote_id":"%s","estagio":"redesenho_registrado","classes":"%s"}\n' "${prev_lote:-$lote_id}" "$cls_norm"
  exit 0
fi

if [ "$1" = "us" ] && [ "$2" = "classe-escalar" ]; then
  # Espelha recorrencia_tecnica.go:671-684: exige responsavel, proxima-acao e resultado-analise antes de testar família.
  classes=(); fams_delta=(); rev_fam=""; resp=""; prox=""; res_an=""; modo=""
  prev=""
  for a in "$@"; do
    case "$prev" in
      --classe) classes+=("$a") ;;
      --familia-delta) fams_delta+=("$a") ;;
      --revisor-familia) rev_fam="$a" ;;
      --responsavel) resp="$a" ;;
      --proxima-acao) prox="$a" ;;
      --resultado-analise) res_an="$a" ;;
      --modo) modo="$a" ;;
    esac
    prev="$a"
  done
  if [ -z "$resp" ] || [ -z "$prox" ]; then
    emit_err "uso" "--responsavel e --proxima-acao são obrigatórios" 2
  fi
  if [ "$modo" = "analise_independente" ] && [ -z "$res_an" ]; then
    emit_err "uso" "analise_independente exige --resultado-analise comprovado" 2
  fi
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
  if [ -f "$TEST_STATE/falha_importar_copia_identica" ]; then
    # Achado #542: outro processo substitui atomicamente por cópia de BYTES IDÊNTICOS (novo inode)!
    tmp_sub=$(mktemp "${arq}.ident.XXXXXX")
    cp "$arq" "$tmp_sub"
    mv "$tmp_sub" "$arq"
    emit_err "escopo_divergente" "escopo divergente após substituição de bytes idênticos" 4
  fi
  if [ -f "$TEST_STATE/falha_importar_cria_erro_txt" ]; then
    # Achado #542: outro processo cria .erro.txt concorrentemente durante a chamada!
    echo "diagnostico concorrente de outro processo" >"${arq%.md}.erro.txt"
    printf '{"arquivo":"%s","estado":"erro","erro":"invalida"}\n' "$arq"
    emit_err "pendencia_invalida" "falha simulada com erro.txt concorrente" 2
  fi
  if [ -f "$TEST_STATE/falha_importar_substitui_md" ]; then
    tmp_sub=$(mktemp "${arq}.sub.XXXXXX")
    echo "arquivo substituido por outro processo" >"$tmp_sub"
    mv "$tmp_sub" "$arq"
    emit_err "escopo_divergente" "escopo divergente após substituição" 4
  fi
  if [ -f "$TEST_STATE/falha_importar_real" ]; then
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
  if [ -f "$TEST_STATE/achado_custom_resp" ]; then
    cat "$TEST_STATE/achado_custom_resp"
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
  # Espelha validarNovoAchado: recusa >500 chars em --justificativa ou --evidencia
  if [ "${#just}" -gt 500 ]; then emit_err "uso" "--justificativa com mais de 500 caracteres" 2; fi
  if [ "${#ev}" -gt 500 ]; then emit_err "uso" "--evidencia com mais de 500 caracteres" 2; fi
  printf '%s' "$ev" >"$TEST_STATE/last_evidencia"
  printf '%s' "$just" >"$TEST_STATE/last_justificativa"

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
    prev_mr=$(cat "$TEST_STATE/max_rodada_${classe}" 2>/dev/null || echo 0)
    if [ "$rodada" -gt "$prev_mr" ]; then
      echo "$rodada" >"$TEST_STATE/max_rodada_${classe}"
    fi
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

# 1. Achados #528 / #536 (justificativa_tecnica): ausência recusada, derivação de --evidencia,
#    limites individuais >500 recusados (saída 2), e composição >500 de campos válidos (300+300) usa hash!
rc_sem_just=0
"$SCRIPT" --us orq/181 --rodada 1 --pr https://github.com/BasisTI/orq/pull/110 --classe c_sem_just --severidade serio --variante "v1" >/dev/null || rc_sem_just=$?
o_ev_only=$("$SCRIPT" --us orq/181 --rodada 1 --pr https://github.com/BasisTI/orq/pull/110 --classe c_deriv --severidade serio --variante "v1" --evidencia "falha verificável no parser")
just_deriv=$(cat "$STATE/last_justificativa")
str501=$(printf 'x%.0s' $(seq 1 501))
rc_j501=0
"$SCRIPT" --us orq/181 --rodada 1 --pr https://github.com/BasisTI/orq/pull/110 --classe c_501 --severidade serio --variante "v1" --justificativa "$str501" >/dev/null || rc_j501=$?
rc_e501=0
"$SCRIPT" --us orq/181 --rodada 1 --pr https://github.com/BasisTI/orq/pull/110 --classe c_501 --severidade serio --variante "v1" --justificativa "ok" --evidencia "$str501" >/dev/null || rc_e501=$?
str300=$(printf 'a%.0s' $(seq 1 300))
str299=$(printf 'b%.0s' $(seq 1 299))
"$SCRIPT" --us orq/181 --rodada 1 --pr https://github.com/BasisTI/orq/pull/110 --classe c_comp --severidade serio --variante "vcomp" --justificativa "$str300" --evidencia "${str299}A" >/dev/null
ev_a=$(cat "$STATE/last_evidencia")
rc_comp_b=0
o_comp_b=$("$SCRIPT" --us orq/181 --rodada 1 --pr https://github.com/BasisTI/orq/pull/110 --classe c_comp --severidade serio --variante "vcomp" --justificativa "$str300" --evidencia "${str299}B") || rc_comp_b=$?
ev_b=$(cat "$STATE/last_evidencia")
if [ "$rc_sem_just" -eq 2 ] && [ "$(jq -r '.sinal' <<<"$o_ev_only")" = "corrigir_caso" ] && \
   [ "$just_deriv" = "falha verificável no parser" ] && \
   [ "$rc_j501" -eq 2 ] && [ "$rc_e501" -eq 2 ] && \
   [ "${#ev_a}" -le 500 ] && [ "${#ev_b}" -le 500 ] && [ "$ev_a" != "$ev_b" ] && \
   [ "$rc_comp_b" -eq 1 ] && [ "$(jq -r '.sinal' <<<"$o_comp_b")" = "conflito_classificacao" ]; then
  ok "achados #528/#536: exige motivo, barra >500 em --justificativa/--evidencia (saída 2) e distingue composição >500 via hash"
else
  fail "achados #528/#536: sem=$rc_sem_just j501=$rc_j501 e501=$rc_e501 lenA=${#ev_a} rc_b=$rc_comp_b"
fi

# 2. Achados #529 / #537 / #541 (triagem_estagio): cenários isolados — controle R4 sem redesenho em
#    classe própria; redesenho R3 com ordem real, rodada_divergente, conjunto_redesenho_incompleto
#    (omitindo aberta ou omitindo classe do lote anterior em --incorporar-tardia) e união completa.
touch "$STATE/aviso_stderr"
# 2a. Controle isolado: R4 sem redesenho em classe própria c_sem_red continua exigindo redesenhar_tecnico
"$SCRIPT" --us orq/181 --rodada 1 --pr https://github.com/BasisTI/orq/pull/112 --classe c_sem_red --severidade bloqueante --variante "s1" --justificativa "d1" >/dev/null
"$SCRIPT" --us orq/181 --rodada 2 --pr https://github.com/BasisTI/orq/pull/112 --classe c_sem_red --severidade bloqueante --variante "s2" --justificativa "d2" >/dev/null
"$SCRIPT" --us orq/181 --rodada 3 --pr https://github.com/BasisTI/orq/pull/112 --classe c_sem_red --severidade bloqueante --variante "s3" --justificativa "d3" >/dev/null
o4_sem_red=$("$SCRIPT" --us orq/181 --rodada 4 --pr https://github.com/BasisTI/orq/pull/112 --classe c_sem_red --severidade bloqueante --variante "s4" --justificativa "sem redesenho")
rm -f "$STATE/estagio_c_sem_red"

# 2b. Sequência limpa de c_tec em R1->R2->R3 (max_rodada=3)
o1=$("$SCRIPT" --us orq/181 --rodada 1 --pr https://github.com/BasisTI/orq/pull/110 --classe c_tec --severidade bloqueante --variante "v1" --justificativa "defeito 1")
o2=$("$SCRIPT" --us orq/181 --rodada 2 --pr https://github.com/BasisTI/orq/pull/110 --classe c_tec --severidade bloqueante --variante "v2" --justificativa "defeito 2")
o3=$("$SCRIPT" --us orq/181 --rodada 3 --pr https://github.com/BasisTI/orq/pull/110 --classe c_tec --severidade bloqueante --variante "v3" --justificativa "defeito 3")
RED_CAMPOS=(--causa "c" --regra "r" --mudanca "m" --evidencias "e" --controles-validos "cv" --controles-invalidos "ci" --regressoes "rg" --executor-modelo gemini-4-neon-medium --executor-familia gemini --revisor-modelo gpt-6.3-astra --revisor-familia gpt)
# Negativa 1: conjunto divergente (classes != classes-esperadas) -> rc 4
rc_conj_div=0
orq us classe-redesenho orq/181 --rodada 3 --pr https://github.com/basisti/orq/pull/110 --lote-id lote-r3 --classe c_tec --classes-esperadas c_tec --classes-esperadas c_tardia "${RED_CAMPOS[@]}" >/dev/null 2>&1 || rc_conj_div=$?
# Negativa 2: rodada divergente (--rodada 2 quando max_rodada=3) -> rc 4
rc_rod_div=0
orq us classe-redesenho orq/181 --rodada 2 --pr https://github.com/basisti/orq/pull/110 --lote-id lote-r3 --classe c_tec --classes-esperadas c_tec "${RED_CAMPOS[@]}" >/dev/null 2>&1 || rc_rod_div=$?
# Negativa 3: misturar classe em outro estágio (analise_pendente) -> rc 4
echo "analise_pendente" >"$STATE/estagio_c_outro"
echo 3 >"$STATE/max_rodada_c_outro"
rc_est_inc=0
orq us classe-redesenho orq/181 --rodada 3 --pr https://github.com/basisti/orq/pull/110 --lote-id lote-r3 --classe c_tec --classe c_outro --classes-esperadas c_tec --classes-esperadas c_outro "${RED_CAMPOS[@]}" >/dev/null 2>&1 || rc_est_inc=$?
# Positiva 1: fecha redesenho R3 com a única classe aberta (c_tec)
orq us classe-redesenho orq/181 --rodada 3 --pr https://github.com/basisti/orq/pull/110 --lote-id lote-r3 --classe c_tec --classes-esperadas c_tec "${RED_CAMPOS[@]}" >/dev/null
# Só DEPOIS da 1ª gravação chega c_tardia em redesenho_tecnico (max_rodada=3)
echo "redesenho_tecnico" >"$STATE/estagio_c_tardia"
echo 3 >"$STATE/max_rodada_c_tardia"
# Negativa 4 (#541): --incorporar-tardia omitindo c_tec (mesmo com classes == classes-esperadas == [c_tardia]) -> conjunto_redesenho_incompleto rc 4!
rc_tard_omitiu=0
orq us classe-redesenho orq/181 --rodada 3 --pr https://github.com/basisti/orq/pull/110 --lote-id lote-r3 --classe c_tardia --classes-esperadas c_tardia --incorporar-tardia "${RED_CAMPOS[@]}" >/dev/null 2>&1 || rc_tard_omitiu=$?
# Positiva 2: --incorporar-tardia com união completa (c_tec + c_tardia) e mesmo lote-id -> sucesso!
orq us classe-redesenho orq/181 --rodada 3 --pr https://github.com/basisti/orq/pull/110 --lote-id lote-r3 --classe c_tec --classe c_tardia --classes-esperadas c_tec --classes-esperadas c_tardia --incorporar-tardia "${RED_CAMPOS[@]}" >/dev/null
o4_com_red=$("$SCRIPT" --us orq/181 --rodada 5 --pr https://github.com/BasisTI/orq/pull/110 --classe c_tec --severidade bloqueante --variante "v4b" --justificativa "apos redesenho")
# classe-escalar sem --responsavel/--proxima-acao/--resultado-analise falha (rc 2); com eles testa veto e família
rc_esc_uso=0
orq us classe-escalar orq/181 --rodada 5 --pr https://github.com/basisti/orq/pull/110 --classe c_tec --modo analise_independente --familia-delta gemini --revisor-familia gpt >/dev/null 2>&1 || rc_esc_uso=$?
ESC_CAMPOS=(--responsavel coordenador --proxima-acao "aplicar analise" --resultado-analise "causa isolada no parser")
touch "$STATE/veto_ativo"
rc_veto=0
orq us classe-escalar orq/181 --rodada 5 --pr https://github.com/basisti/orq/pull/110 --classe c_tec --modo analise_independente --familia-delta gemini --revisor-familia gpt "${ESC_CAMPOS[@]}" >/dev/null 2>&1 || rc_veto=$?
rm -f "$STATE/veto_ativo"
rc_fam=0
orq us classe-escalar orq/181 --rodada 5 --pr https://github.com/basisti/orq/pull/110 --classe c_tec --modo analise_independente --familia-delta gemini --familia-delta gpt --revisor-familia gpt "${ESC_CAMPOS[@]}" >/dev/null 2>&1 || rc_fam=$?
orq us classe-escalar orq/181 --rodada 5 --pr https://github.com/basisti/orq/pull/110 --classe c_tec --modo analise_independente --familia-delta gemini --revisor-familia gpt "${ESC_CAMPOS[@]}" >/dev/null
o5_imp=$("$SCRIPT" --us orq/181 --rodada 6 --pr https://github.com/BasisTI/orq/pull/110 --classe c_tec --severidade bloqueante --variante "v5" --justificativa "apos intervencao")
rm -f "$STATE/aviso_stderr"
if [ "$(jq -r '.sinal' <<<"$o1")" = "corrigir_caso" ] && \
   [ "$(jq -r '.sinal' <<<"$o2")" = "corrigir_classe_com_matriz" ] && \
   [ "$(jq -r '.sinal' <<<"$o3")" = "redesenhar_tecnico" ] && \
   [ "$(jq -r '.sinal' <<<"$o4_sem_red")" = "redesenhar_tecnico" ] && \
   [ "$rc_conj_div" -eq 4 ] && [ "$rc_rod_div" -eq 4 ] && [ "$rc_est_inc" -eq 4 ] && [ "$rc_tard_omitiu" -eq 4 ] && \
   [ "$(jq -r '.sinal' <<<"$o4_com_red")" = "escalar_tecnico" ] && \
   [ "$rc_esc_uso" -eq 2 ] && [ "$rc_veto" -eq 4 ] && [ "$rc_fam" -eq 4 ] && \
   [ "$(jq -r '.sinal' <<<"$o5_imp")" = "bloquear_impedimento" ] && \
   [ "$(ls -A "$PEND_DIR" | wc -l)" -eq 0 ]; then
  ok "achados #529/#537/#541: R4 isolado, ordem real, rodada_divergente, conjunto_redesenho_incompleto na tardia e classe-escalar"
else
  fail "achados #529/#537/#541: conj=$rc_conj_div rod=$rc_rod_div est=$rc_est_inc tard_om=$rc_tard_omitiu esc_uso=$rc_esc_uso veto=$rc_veto fam=$rc_fam o5=$o5_imp"
fi

# 3. Achado #525 (canal_erro_cli): stderr multilinha + aviso antes de JSON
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
  ok "achado #525: extrai envelope JSON multilinha em stderr com aviso (saída 3 SHA e saída 1 conflito)"
else
  fail "achado #525: rc_pr=$rc_pr_ap rc_conf=$rc_conf"
fi

# 4. Achados #530 / #535 (resposta_achado): matriz completa de natureza/ação/estágio nos dois sentidos!
# 4a. {} vazio -> saída 1 resposta_invalida
echo '{}' >"$STATE/achado_custom_resp"
rc_4a=0; o_4a=$("$SCRIPT" --us orq/181 --rodada 1 --pr https://github.com/BasisTI/orq/pull/110 --classe c_m --severidade serio --variante "v1" --justificativa "t") || rc_4a=$?
# 4b. ação desconhecida -> saída 1 resposta_invalida
echo '{"avaliacao":{"natureza":"tecnica","acao":"inventada"}}' >"$STATE/achado_custom_resp"
rc_4b=0; o_4b=$("$SCRIPT" --us orq/181 --rodada 1 --pr https://github.com/BasisTI/orq/pull/110 --classe c_m --severidade serio --variante "v1" --justificativa "t") || rc_4b=$?
# 4c. técnica pedida + interromper_e_decidir + natureza=tecnica (incoerente!) -> saída 1 resposta_invalida
echo '{"avaliacao":{"natureza":"tecnica","acao":"interromper_e_decidir","estagio":"aguardando_decisao","decisao_unica":{"escalada_codigo":"e1"}}}' >"$STATE/achado_custom_resp"
rc_4c=0; o_4c=$("$SCRIPT" --us orq/181 --rodada 3 --pr https://github.com/BasisTI/orq/pull/110 --classe c_m --severidade serio --variante "v1" --justificativa "t") || rc_4c=$?
# 4d. técnica pedida + interromper_e_decidir + natureza=inventada -> saída 1 resposta_invalida
echo '{"avaliacao":{"natureza":"inventada","acao":"interromper_e_decidir","estagio":"aguardando_decisao"}}' >"$STATE/achado_custom_resp"
rc_4d=0; o_4d=$("$SCRIPT" --us orq/181 --rodada 3 --pr https://github.com/BasisTI/orq/pull/110 --classe c_m --severidade serio --variante "v1" --justificativa "t") || rc_4d=$?
# 4e. técnica pedida + interromper_e_decidir sem natureza (servidor pré-v16) -> saída 4 orq_desatualizado
echo '{"avaliacao":{"acao":"interromper_e_decidir"}}' >"$STATE/achado_custom_resp"
rc_4e=0; o_4e=$("$SCRIPT" --us orq/181 --rodada 3 --pr https://github.com/BasisTI/orq/pull/110 --classe c_m --severidade serio --variante "v1" --justificativa "t") || rc_4e=$?
# 4f. técnica pedida + episódio humano aberto prevalecendo -> saída 0 preservando decisao_humana
echo '{"avaliacao":{"natureza":"decisao_humana","estagio":"aguardando_decisao","acao":"interromper_e_decidir","decisao_unica":{"escalada_codigo":"esc-orq-180-c1-legada-e1"}}}' >"$STATE/achado_custom_resp"
o_4f=$("$SCRIPT" --us orq/181 --rodada 3 --pr https://github.com/BasisTI/orq/pull/110 --classe c_m --severidade serio --variante "v1" --justificativa "t")
# 4g. humana imediata pedida + episódio técnico aberto (redesenho_tecnico) prevalecendo -> saída 0 preservando redesenhar_tecnico
echo '{"criado":false,"avaliacao":{"natureza":"tecnica","estagio":"redesenho_tecnico","acao":"redesenhar_tecnico","exige_redesenho":true,"decisao_unica":{"escalada_codigo":"esc-orq-181-c1-b3edc8-escopo_a-e1"}}}' >"$STATE/achado_custom_resp"
o_4g=$("$SCRIPT" --us orq/181 --rodada 4 --pr https://github.com/BasisTI/orq/pull/110 --classe escopo_a --severidade serio --variante "v4" --natureza decisao_humana --decisao-humana --justificativa "tentativa humana")
# 4h. humana pedida + corrigir_caso técnica SEM episódio aberto -> saída 1 resposta_invalida
echo '{"avaliacao":{"natureza":"tecnica","acao":"corrigir_caso"}}' >"$STATE/achado_custom_resp"
rc_4h=0; o_4h=$("$SCRIPT" --us orq/181 --rodada 1 --pr https://github.com/BasisTI/orq/pull/110 --classe c_m --severidade serio --variante "v1" --natureza decisao_humana --justificativa "humana") || rc_4h=$?
# 4i/4j/4k (#540): 3 replays na mesma rodada com episódio técnico aberto (redesenho_registrado, analise_independente, troca_executor)
#                  devolvendo corrigir_classe_com_matriz + exige_matriz=true sob pedido humano imediato -> saída 0 preservando matriz!
echo '{"criado":false,"avaliacao":{"natureza":"tecnica","estagio":"redesenho_registrado","acao":"corrigir_classe_com_matriz","exige_matriz":true,"decisao_unica":{"escalada_codigo":"esc-orq-181-c1-b3edc8-escopo_a-e1"}}}' >"$STATE/achado_custom_resp"
o_4i=$("$SCRIPT" --us orq/181 --rodada 3 --pr https://github.com/BasisTI/orq/pull/110 --classe escopo_a --severidade serio --variante "v1" --natureza decisao_humana --decisao-humana --justificativa "escolha de escopo")
echo '{"criado":false,"avaliacao":{"natureza":"tecnica","estagio":"analise_independente","acao":"corrigir_classe_com_matriz","exige_matriz":true,"decisao_unica":{"escalada_codigo":"esc-orq-181-c1-b3edc8-escopo_a-e1"}}}' >"$STATE/achado_custom_resp"
o_4j=$("$SCRIPT" --us orq/181 --rodada 3 --pr https://github.com/BasisTI/orq/pull/110 --classe escopo_a --severidade serio --variante "v1" --natureza decisao_humana --decisao-humana --justificativa "escolha de escopo")
echo '{"criado":false,"avaliacao":{"natureza":"tecnica","estagio":"troca_executor","acao":"corrigir_classe_com_matriz","exige_matriz":true,"decisao_unica":{"escalada_codigo":"esc-orq-181-c1-b3edc8-escopo_a-e1"}}}' >"$STATE/achado_custom_resp"
o_4k=$("$SCRIPT" --us orq/181 --rodada 3 --pr https://github.com/BasisTI/orq/pull/110 --classe escopo_a --severidade serio --variante "v1" --natureza decisao_humana --decisao-humana --justificativa "escolha de escopo")
# 4l (#540 controle negativo): corrigir_classe_com_matriz sem estagio sob divergência de natureza -> saída 1 resposta_invalida
echo '{"avaliacao":{"natureza":"tecnica","acao":"corrigir_classe_com_matriz","exige_matriz":true}}' >"$STATE/achado_custom_resp"
rc_4l=0; o_4l=$("$SCRIPT" --us orq/181 --rodada 2 --pr https://github.com/BasisTI/orq/pull/110 --classe escopo_a --severidade serio --variante "v2" --natureza decisao_humana --justificativa "escolha de escopo") || rc_4l=$?
# 4m (#540 controle negativo): corrigir_classe_com_matriz com estagio incompatível (redesenho_tecnico) -> saída 1 resposta_invalida
echo '{"avaliacao":{"natureza":"tecnica","estagio":"redesenho_tecnico","acao":"corrigir_classe_com_matriz","decisao_unica":{"escalada_codigo":"esc-1"}}}' >"$STATE/achado_custom_resp"
rc_4m=0; o_4m=$("$SCRIPT" --us orq/181 --rodada 3 --pr https://github.com/BasisTI/orq/pull/110 --classe escopo_a --severidade serio --variante "v3" --justificativa "t") || rc_4m=$?
rm -f "$STATE/achado_custom_resp"

if [ "$rc_4a" -eq 1 ] && [ "$(jq -r '.sinal' <<<"$o_4a")" = "resposta_invalida" ] && \
   [ "$rc_4b" -eq 1 ] && [ "$(jq -r '.sinal' <<<"$o_4b")" = "resposta_invalida" ] && \
   [ "$rc_4c" -eq 1 ] && [ "$(jq -r '.sinal' <<<"$o_4c")" = "resposta_invalida" ] && \
   [ "$rc_4d" -eq 1 ] && [ "$(jq -r '.sinal' <<<"$o_4d")" = "resposta_invalida" ] && \
   [ "$rc_4e" -eq 4 ] && [ "$(jq -r '.sinal' <<<"$o_4e")" = "orq_desatualizado" ] && \
   [ "$(jq -r '.sinal' <<<"$o_4f")" = "interromper_e_decidir" ] && [ "$(jq -r '.episodio_previo_preservado' <<<"$o_4f")" = "true" ] && [ "$(jq -r '.divergencia_natureza' <<<"$o_4f")" = "true" ] && \
   [ "$(jq -r '.sinal' <<<"$o_4g")" = "redesenhar_tecnico" ] && [ "$(jq -r '.natureza' <<<"$o_4g")" = "tecnica" ] && [ "$(jq -r '.episodio_previo_preservado' <<<"$o_4g")" = "true" ] && \
   [ "$rc_4h" -eq 1 ] && [ "$(jq -r '.sinal' <<<"$o_4h")" = "resposta_invalida" ] && \
   [ "$(jq -r '.sinal' <<<"$o_4i")" = "corrigir_classe_com_matriz" ] && [ "$(jq -r '.estagio' <<<"$o_4i")" = "redesenho_registrado" ] && [ "$(jq -r '.episodio_previo_preservado' <<<"$o_4i")" = "true" ] && [ "$(jq -r '.divergencia_natureza' <<<"$o_4i")" = "true" ] && \
   [ "$(jq -r '.sinal' <<<"$o_4j")" = "corrigir_classe_com_matriz" ] && [ "$(jq -r '.estagio' <<<"$o_4j")" = "analise_independente" ] && [ "$(jq -r '.episodio_previo_preservado' <<<"$o_4j")" = "true" ] && \
   [ "$(jq -r '.sinal' <<<"$o_4k")" = "corrigir_classe_com_matriz" ] && [ "$(jq -r '.estagio' <<<"$o_4k")" = "troca_executor" ] && [ "$(jq -r '.episodio_previo_preservado' <<<"$o_4k")" = "true" ] && \
   [ "$rc_4l" -eq 1 ] && [ "$(jq -r '.sinal' <<<"$o_4l")" = "resposta_invalida" ] && \
   [ "$rc_4m" -eq 1 ] && [ "$(jq -r '.sinal' <<<"$o_4m")" = "resposta_invalida" ]; then
  ok "achados #530/#535/#540: matriz completa (natureza, estágio, ação) preserva os 3 replays de matriz e rejeita incoerências"
else
  fail "achados #530/#535/#540: 4i=$o_4i 4j=$o_4j 4k=$o_4k 4l=$rc_4l 4m=$rc_4m"
fi

# 5. Achado #532 (identidade_pr): rejeita segmento interno vazio (//) antes de registrar ou aprovar
rc_slash_ach=0
"$SCRIPT" --us orq/181 --rodada 1 --pr "https://github.com/BasisTI//skills/pull/110" --classe c_sl --severidade serio --variante "v1" --justificativa "teste" >/dev/null || rc_slash_ach=$?
rc_slash_ap=0
"$SCRIPT" --aprovar-pr --us orq/181 --rodada 1 --pr "https://github.com/BasisTI//skills/pull/110" --sha aaaaaaa1111111 >/dev/null || rc_slash_ap=$?
if [ "$rc_slash_ach" -eq 2 ] && [ "$rc_slash_ap" -eq 2 ]; then
  ok "achado #532: URL com segmento interno vazio (//) recusada antes de registrar ou aprovar"
else
  fail "achado #532: rc_ach=$rc_slash_ach rc_ap=$rc_slash_ap"
fi

# 6. Fixtures de lote canônicas (#527 opcoes_episodio)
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

rc_opt=0
"$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 3 --pr https://github.com/BasisTI/orq/pull/110 --itens-json "$ITENS_OPT_RUIM" --pendencias-dir "$PEND_DIR" >/dev/null || rc_opt=$?
if [ "$rc_opt" -eq 2 ] && [ "$(ls -A "$PEND_DIR" | wc -l)" -eq 0 ]; then
  ok "achado #527: opção resolver_episodio fora do catálogo em item vinculado recusada (saída 2, 0 arquivos)"
else
  fail "achado #527: rc_opt=$rc_opt"
fi

# 7. Achados #526 / #534 (destino_lote): matriz completa — escalada_rodada < rodada (2 vs 3),
#    escalada_rodada > rodada (4 vs 3), ciclo antigo, ORQ_COORD divergente, --coord divergente,
#    HERDR_PANE_ID divergente, múltiplos coords sem identificação e escalada ausente!
rm -f "$STATE/importar.args"
echo 2 >"$STATE/escalada_rodada_escopo_a"
rc_r_ant=0; out_r_ant=$("$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 3 --pr https://github.com/BasisTI/orq/pull/110 --itens-json "$ITENS" --pendencias-dir "$PEND_DIR") || rc_r_ant=$?
echo 4 >"$STATE/escalada_rodada_escopo_a"
rc_r_pos=0; out_r_pos=$("$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 3 --pr https://github.com/BasisTI/orq/pull/110 --itens-json "$ITENS" --pendencias-dir "$PEND_DIR") || rc_r_pos=$?
echo 3 >"$STATE/escalada_rodada_escopo_a"

echo 2 >"$STATE/snapshot_ciclo_orq"
rc_ciclo=0; "$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 3 --pr https://github.com/BasisTI/orq/pull/110 --itens-json "$ITENS" --pendencias-dir "$PEND_DIR" >/dev/null || rc_ciclo=$?
echo 1 >"$STATE/snapshot_ciclo_orq"

rc_env_coord=0; ORQ_COORD=outro "$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 3 --pr https://github.com/BasisTI/orq/pull/110 --itens-json "$ITENS" --pendencias-dir "$PEND_DIR" >/dev/null || rc_env_coord=$?
rc_flag_coord=0; ORQ_COORD=orq-historico "$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 3 --pr https://github.com/BasisTI/orq/pull/110 --coord outro --itens-json "$ITENS" --pendencias-dir "$PEND_DIR" >/dev/null || rc_flag_coord=$?
rc_pane_coord=0; HERDR_PANE_ID=wA:pOUTRO "$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 3 --pr https://github.com/BasisTI/orq/pull/110 --itens-json "$ITENS" --pendencias-dir "$PEND_DIR" >/dev/null || rc_pane_coord=$?

touch "$STATE/snapshot_multi_coord"
rc_multi_amb=0; "$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 3 --pr https://github.com/BasisTI/orq/pull/110 --itens-json "$ITENS" --pendencias-dir "$PEND_DIR" >/dev/null || rc_multi_amb=$?
rm -f "$STATE/snapshot_multi_coord"

touch "$STATE/recorrencia_vazia"
rc_esc=0; "$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 3 --pr https://github.com/BasisTI/orq/pull/110 --itens-json "$ITENS" --pendencias-dir "$PEND_DIR" >/dev/null || rc_esc=$?
rm -f "$STATE/recorrencia_vazia"

rc_proj=0; "$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 3 --pr https://github.com/BasisTI/orq/pull/110 --itens-json "$ITENS" --pendencias-dir "$PEND_OUTRO" >/dev/null || rc_proj=$?

if [ "$rc_r_ant" -eq 2 ] && [ "$(jq -r '.sinal' <<<"$out_r_ant")" = "destino_incompativel" ] && \
   [ "$rc_r_pos" -eq 2 ] && [ "$(jq -r '.sinal' <<<"$out_r_pos")" = "destino_incompativel" ] && \
   [ "$rc_ciclo" -eq 2 ] && [ "$rc_env_coord" -eq 2 ] && [ "$rc_flag_coord" -eq 2 ] && \
   [ "$rc_pane_coord" -eq 2 ] && [ "$rc_multi_amb" -eq 2 ] && [ "$rc_esc" -eq 2 ] && [ "$rc_proj" -eq 2 ] && \
   [ "$(ls -A "$PEND_DIR" | wc -l)" -eq 0 ] && [ ! -e "$STATE/importar.args" ]; then
  ok "achados #526/#534: escalada_rodada (antes/depois), ciclo, ORQ_COORD, --coord, HERDR_PANE_ID, ambiguidade e vínculo ausente barrados sem arquivo/importar"
else
  fail "achados #526/#534: ant=$rc_r_ant pos=$rc_r_pos cic=$rc_ciclo env=$rc_env_coord flag=$rc_flag_coord pane=$rc_pane_coord multi=$rc_multi_amb esc=$rc_esc proj=$rc_proj"
fi

# 8. Controles positivos de lote: ORQ_COORD válido, canonização, item livre, GitLab subgrupos, replay e divergente
lote1=$(ORQ_COORD=orq-historico "$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 3 --pr "https://github.com/BasisTI/orq/pull/0110/files?w=1" --itens-json "$ITENS" --pendencias-dir "$PEND_DIR")
lote2=$(ORQ_COORD=orq-historico "$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 3 --pr "http://github.com:80/basisti/orq/pull/110/" --itens-json "$ITENS" --pendencias-dir "$PEND_DIR")
lote_livre=$(ORQ_COORD=orq-historico "$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 4 --pr "https://github.com/BasisTI/orq/pull/110" --itens-json "$ITENS_LIVRE" --pendencias-dir "$PEND_DIR")
lote_skills=$(ORQ_COORD=orq-historico "$SCRIPT" --fechar-lote-decisao --us skills/181 --ciclo 1 --rodada 3 --pr "https://gitlab.exemplo.com/Basis/SubGrupo/App/-/merge_requests/0042/diffs" --itens-json "$ITENS_SKILLS" --pendencias-dir "$PEND_OUTRO")
rc_div=0
lote_div=$(ORQ_COORD=orq-historico "$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 3 --pr "https://github.com/basisti/orq/pull/110" --itens-json "$ITENS_DIV" --pendencias-dir "$PEND_DIR") || rc_div=$?
if [ "$(jq -r '.sinal' <<<"$lote1")" = "lote_decisao_publicado" ] && \
   [ "$(jq -r '.replay' <<<"$lote1")" = "false" ] && \
   [ "$(jq -r '.replay' <<<"$lote2")" = "true" ] && \
   [ "$(jq -r '.pendencia_arquivo' <<<"$lote1")" = "$(jq -r '.pendencia_arquivo' <<<"$lote2")" ] && \
   [ "$(jq -r '.sinal' <<<"$lote_livre")" = "lote_decisao_publicado" ] && \
   [ "$(jq -r '.chave' <<<"$lote_skills")" = "skills/181#P1" ] && \
   [ "$rc_div" -eq 1 ] && [ "$(jq -r '.sinal' <<<"$lote_div")" = "lote_divergente" ]; then
  ok "lote canônico vinculado, item livre, GitLab com subgrupos, replay e divergência aprovados"
else
  fail "lotes: l1=$lote1 l2=$lote2 livre=$lote_livre skills=$lote_skills div=$rc_div/$lote_div"
fi

# 9. Achados #539 / #542 (limpeza_lote) + #525 (importar): preserva .erro.txt preexistente,
#    preserva .erro.txt criado concorrentemente e preserva .md substituído (inclusive com bytes idênticos / novo inode)!
PEND_R5="$TRABALHO/orq/TG-181/revisao/r5/pendencias"
mkdir -p "$PEND_R5"
h5=$(printf 'https://github.com/basisti/orq/pull/110|1|5' | sha256sum | cut -c1-6)
err_pre="${PEND_R5}/lote-orq-pr110-c1-r5-${h5}.erro.txt"
echo "diagnostico preexistente alheio" >"$err_pre"
touch "$STATE/falha_importar_real"
rc_imp=0
out_imp=$("$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 5 --pr https://github.com/BasisTI/orq/pull/110 --itens-json "$ITENS_LIVRE" --pendencias-dir "$PEND_R5") || rc_imp=$?
rm -f "$STATE/falha_importar_real"
md_r5="${PEND_R5}/lote-orq-pr110-c1-r5-${h5}.md"

# 9b. Outro processo substitui por conteúdo diferente -> preservado
h5b=$(printf 'https://github.com/basisti/orq/pull/110|1|6' | sha256sum | cut -c1-6)
md_r6="${PEND_R5}/lote-orq-pr110-c1-r6-${h5b}.md"
touch "$STATE/falha_importar_substitui_md"
rc_sub=0
out_sub=$("$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 6 --pr https://github.com/BasisTI/orq/pull/110 --itens-json "$ITENS_LIVRE" --pendencias-dir "$PEND_R5") || rc_sub=$?
rm -f "$STATE/falha_importar_substitui_md"

# 9c (#542): Outro processo substitui por cópia de BYTES IDÊNTICOS (novo inode!) -> preservado via -ef!
h5c=$(printf 'https://github.com/basisti/orq/pull/110|1|12' | sha256sum | cut -c1-6)
md_r12="${PEND_R5}/lote-orq-pr110-c1-r12-${h5c}.md"
touch "$STATE/falha_importar_copia_identica"
rc_ident=0
out_ident=$("$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 12 --pr https://github.com/BasisTI/orq/pull/110 --itens-json "$ITENS_LIVRE" --pendencias-dir "$PEND_R5") || rc_ident=$?
rm -f "$STATE/falha_importar_copia_identica"

# 9d (#542): Outro processo cria .erro.txt concorrentemente durante a chamada -> .md próprio removido, .erro.txt preservado!
h5d=$(printf 'https://github.com/basisti/orq/pull/110|1|13' | sha256sum | cut -c1-6)
md_r13="${PEND_R5}/lote-orq-pr110-c1-r13-${h5d}.md"
err_r13="${PEND_R5}/lote-orq-pr110-c1-r13-${h5d}.erro.txt"
touch "$STATE/falha_importar_cria_erro_txt"
rc_cerr=0
out_cerr=$("$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 13 --pr https://github.com/BasisTI/orq/pull/110 --itens-json "$ITENS_LIVRE" --pendencias-dir "$PEND_R5") || rc_cerr=$?
rm -f "$STATE/falha_importar_cria_erro_txt"

# Confirma também que nenhum hardlink .tmp oculto vazou no diretório!
vazou_tmp=$(find "$PEND_R5" -maxdepth 1 -name '.*.tmp' | wc -l)

if [ "$rc_imp" -eq 1 ] && [ "$(jq -r '.sinal' <<<"$out_imp")" = "erro_importacao_lote" ] && \
   [ ! -e "$md_r5" ] && [ -f "$err_pre" ] && grep -q "diagnostico preexistente alheio" "$err_pre" && \
   [ "$rc_sub" -eq 1 ] && [ -f "$md_r6" ] && grep -q "arquivo substituido por outro processo" "$md_r6" && \
   [ "$rc_ident" -eq 1 ] && [ "$(jq -r '.sinal' <<<"$out_ident")" = "erro_importacao_lote" ] && [ -f "$md_r12" ] && \
   [ "$rc_cerr" -eq 1 ] && [ "$(jq -r '.sinal' <<<"$out_cerr")" = "erro_importacao_lote" ] && [ ! -e "$md_r13" ] && [ -f "$err_r13" ] && grep -q "diagnostico concorrente" "$err_r13" && \
   [ "$vazou_tmp" -eq 0 ]; then
  ok "achados #539/#542: limpeza por vínculo físico (-ef) preserva substituição de bytes idênticos e diagnósticos concorrentes/preexistentes sem vazar .tmp"
else
  fail "achados #539/#542: imp=$rc_imp sub=$rc_sub ident=$rc_ident/$(test -f "$md_r12" && echo sim || echo nao) cerr=$rc_cerr/$(test -f "$err_r13" && echo sim || echo nao) tmp=$vazou_tmp"
fi

# 10. Timeout preserva arquivo e replay idêntico posterior reimporta e confirma vínculo; JSON vazio/chave errada/divergência/sonda
touch "$STATE/perda_retorno_importar"
rc_inc=0; out_inc=$("$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 7 --pr https://github.com/BasisTI/orq/pull/110 --itens-json "$ITENS_LIVRE" --pendencias-dir "$PEND_R5") || rc_inc=$?
rm -f "$STATE/perda_retorno_importar"
out_rep_ok=$("$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 7 --pr https://github.com/BasisTI/orq/pull/110 --itens-json "$ITENS_LIVRE" --pendencias-dir "$PEND_R5")
touch "$STATE/importar_vazio"
rc_vaz=0; out_vaz=$("$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 8 --pr https://github.com/BasisTI/orq/pull/110 --itens-json "$ITENS_LIVRE" --pendencias-dir "$PEND_R5") || rc_vaz=$?
rm -f "$STATE/importar_vazio"
touch "$STATE/importar_chave_errada"
rc_ch=0; out_ch=$("$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 9 --pr https://github.com/BasisTI/orq/pull/110 --itens-json "$ITENS_LIVRE" --pendencias-dir "$PEND_R5") || rc_ch=$?
rm -f "$STATE/importar_chave_errada"
touch "$STATE/importar_divergente_repetido"
rc_drep=0; out_drep=$("$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 10 --pr https://github.com/BasisTI/orq/pull/110 --itens-json "$ITENS_LIVRE" --pendencias-dir "$PEND_R5") || rc_drep=$?
rm -f "$STATE/importar_divergente_repetido"

PEND_ISO="$TRABALHO/orq/TG-181/revisao/r11/pendencias"
mkdir -p "$PEND_ISO"
touch "$STATE/orq_v15"
rc_v15=0; out_v15=$("$SCRIPT" --us orq/181 --rodada 1 --pr https://github.com/BasisTI/orq/pull/110 --classe c_v15 --severidade bloqueante --variante "v1" --justificativa "v1") || rc_v15=$?
rm -f "$STATE/orq_v15"
touch "$STATE/servidor_v15"
rc_srv15=0; out_srv15=$("$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 11 --pr https://github.com/BasisTI/orq/pull/110 --itens-json "$ITENS_LIVRE" --pendencias-dir "$PEND_ISO") || rc_srv15=$?
rm -f "$STATE/servidor_v15"
touch "$STATE/cliente_desatualizado"
rc_cli=0; out_cli=$("$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 11 --pr https://github.com/BasisTI/orq/pull/110 --itens-json "$ITENS_LIVRE" --pendencias-dir "$PEND_ISO") || rc_cli=$?
rm -f "$STATE/cliente_desatualizado"
touch "$STATE/central_indisponivel"
rc_ind=0; out_ind=$("$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 11 --pr https://github.com/BasisTI/orq/pull/110 --itens-json "$ITENS_LIVRE" --pendencias-dir "$PEND_ISO") || rc_ind=$?
rm -f "$STATE/central_indisponivel"

if [ "$rc_inc" -eq 1 ] && [ "$(jq -r '.sinal' <<<"$out_inc")" = "importacao_incerta" ] && \
   [ "$(jq -r '.sinal' <<<"$out_rep_ok")" = "lote_decisao_publicado" ] && \
   [ "$rc_vaz" -eq 1 ] && [ "$(jq -r '.sinal' <<<"$out_vaz")" = "importacao_incerta" ] && \
   [ "$rc_ch" -eq 1 ] && [ "$(jq -r '.sinal' <<<"$out_ch")" = "importacao_incerta" ] && \
   [ "$rc_drep" -eq 1 ] && [ "$(jq -r '.sinal' <<<"$out_drep")" = "lote_divergente" ] && \
   [ "$rc_v15" -eq 4 ] && [ "$(jq -r '.sinal' <<<"$out_v15")" = "orq_desatualizado" ] && \
   [ "$rc_srv15" -eq 4 ] && [ "$(jq -r '.sinal' <<<"$out_srv15")" = "orq_desatualizado" ] && \
   [ "$rc_cli" -eq 4 ] && [ "$(jq -r '.sinal' <<<"$out_cli")" = "orq_desatualizado" ] && \
   [ "$rc_ind" -eq 1 ] && [ "$(jq -r '.sinal' <<<"$out_ind")" = "central_indisponivel" ] && \
   [ "$(ls -A "$PEND_ISO" | wc -l)" -eq 0 ]; then
  ok "timeout+replay, validação estruturada de importar e sonda fail-closed (v15, servidor_v15, cliente_desatualizado, indisponível)"
else
  fail "importar/sonda: inc=$rc_inc vaz=$rc_vaz ch=$rc_ch drep=$rc_drep v15=$rc_v15 srv15=$rc_srv15 cli=$rc_cli ind=$rc_ind"
fi

# 11. Regressões #145 preservadas: --aprovar-pr com --ciclo explícito, replay_ignorado (false/true)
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
