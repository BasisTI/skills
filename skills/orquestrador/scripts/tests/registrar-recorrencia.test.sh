#!/bin/bash
# Testes de scripts/registrar-recorrencia.sh (US #145, #158 e #181).
# Tudo isolado com doubles no PATH e TMPDIR descartável; nenhuma mutação real.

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
    echo '{"error":{"code":"servidor_desatualizado","cause":"o cliente fala a API 25; este servidor fala a API 15"}}'
    exit 1
  fi
  if [ -f "$TEST_STATE/cliente_desatualizado" ]; then
    echo '{"error":{"code":"cliente_desatualizado","cause":"este servidor aceita API 18..25; cliente fala API 16"}}'
    exit 1
  fi
  if [ -f "$TEST_STATE/central_indisponivel" ]; then
    echo 'dial tcp 127.0.0.1:1: connect: connection refused' >&2
    exit 1
  fi
  echo '[]'
  exit 0
fi

if [ "$1" = "us" ] && [ "$2" = "recorrencia" ]; then
  if [ -f "$TEST_STATE/coord_divergente" ]; then
    echo '{"error":{"code":"coordenador_divergente","cause":"US pertence a outro coordenador"}}'
    exit 1
  fi
  if [ -f "$TEST_STATE/decisoes_recorrencia.json" ]; then
    cat "$TEST_STATE/decisoes_recorrencia.json"
    exit 0
  fi
  echo '{"achados":[],"avaliacoes":[],"prs_aprovadas":[],"decisoes":[]}'
  exit 0
fi

if [ "$1" = "pend" ] && [ "$2" = "importar" ]; then
  arq="$3"
  if [ -f "$TEST_STATE/falha_importar" ]; then
    echo '{"error":{"code":"pendencia_invalida","cause":"falha simulada no importador"}}'
    exit 1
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
  # Deriva projeto/ref do caminho como o importador real faz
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
  if [ -f "$TEST_STATE/pr_aprovada" ]; then
    echo '{"error":{"code":"pr_ja_aprovada_mesmo_sha","cause":"PR já aprovada"}}'
    exit 1
  fi
  pr_raw=""; nat=""; classe=""; rodada=1; variante=""; ev=""; imediata=0
  prev=""
  for a in "$@"; do
    case "$prev" in
      --pr) pr_raw="$a" ;;
      --natureza) nat="$a" ;;
      --classe) classe="$a" ;;
      --rodada) rodada="$a" ;;
      --variante) variante="$a" ;;
      --evidencia) ev="$a" ;;
    esac
    [ "$a" = "--decisao-humana" ] && imediata=1
    prev="$a"
  done

  if [ -f "$TEST_STATE/episodio_humano_aberto" ]; then
    printf '{"achado":{"rodada":%d,"ciclo":1,"pr_url":"%s","classe_causa":"%s"},"avaliacao":{"natureza":"decisao_humana","estagio":"aguardando_decisao","pr_url":"%s","ocorrencias_rodadas":3,"acao":"interromper_e_decidir","decisao_unica":{"sequencia":1,"escalada_codigo":"esc-orq-180-c1-legada-e1"}}}\n' \
      "$rodada" "$pr_raw" "$classe" "$pr_raw"
    exit 0
  fi

  # Simula verificação de replay por (rodada, classe, variante) com comparação de evidencia
  rep_key=$(printf '%s|%s|%s|%s' "$pr_raw" "$rodada" "$classe" "$variante" | sha256sum | cut -c1-12)
  if [ -f "$TEST_STATE/rep_${rep_key}" ]; then
    prev_ev=$(cat "$TEST_STATE/rep_${rep_key}")
    if [ "$prev_ev" != "$ev" ]; then
      echo '{"error":{"code":"chave_idempotente_divergente","cause":"achado já registrado com conteúdo diferente"}}'
      exit 1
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
  if [ "$imediata" -eq 1 ] && [ "$nat" = "decisao_humana" ]; then
    acao="interromper_e_decidir"
    estagio="aguardando_decisao"
  elif [ "$n" -eq 2 ]; then
    acao="corrigir_classe_com_matriz"
  elif [ "$n" -ge 3 ]; then
    if [ "$nat" = "tecnica" ]; then
      if [ -f "$TEST_STATE/intervencao_${classe}" ]; then
        acao="bloquear_impedimento"
        estagio="impedido"
      elif [ -f "$TEST_STATE/redesenho_${classe}" ]; then
        acao="escalar_tecnico"
        estagio="analise_pendente"
      else
        acao="redesenhar_tecnico"
        estagio="redesenho_tecnico"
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

# 1. Recorrência técnica 1ª/2ª/3ª + R4 sem redesenho + pós-redesenho + pós-intervenção (com aviso stderr)
touch "$STATE/aviso_stderr"
o1=$("$SCRIPT" --us orq/181 --rodada 1 --pr https://github.com/BasisTI/orq/pull/110 --classe c_tec --severidade bloqueante --variante "v1" --justificativa "defeito de parser")
o2=$("$SCRIPT" --us orq/181 --rodada 2 --pr https://github.com/BasisTI/orq/pull/110 --classe c_tec --severidade bloqueante --variante "v2" --justificativa "variante 2")
o3=$("$SCRIPT" --us orq/181 --rodada 3 --pr https://github.com/BasisTI/orq/pull/110 --classe c_tec --severidade bloqueante --variante "v3" --justificativa "variante 3")
o4_sem_red=$("$SCRIPT" --us orq/181 --rodada 4 --pr https://github.com/BasisTI/orq/pull/110 --classe c_tec --severidade bloqueante --variante "v4a" --justificativa "sem redesenho ainda")
touch "$STATE/redesenho_c_tec"
o4_com_red=$("$SCRIPT" --us orq/181 --rodada 5 --pr https://github.com/BasisTI/orq/pull/110 --classe c_tec --severidade bloqueante --variante "v4b" --justificativa "apos redesenho")
touch "$STATE/intervencao_c_tec"
o5_imp=$("$SCRIPT" --us orq/181 --rodada 6 --pr https://github.com/BasisTI/orq/pull/110 --classe c_tec --severidade bloqueante --variante "v5" --justificativa "apos intervencao")
rm -f "$STATE/aviso_stderr"
if [ "$(jq -r '.sinal' <<<"$o1")" = "corrigir_caso" ] && \
   [ "$(jq -r '.sinal' <<<"$o2")" = "corrigir_classe_com_matriz" ] && \
   [ "$(jq -r '.sinal' <<<"$o3")" = "redesenhar_tecnico" ] && \
   [ "$(jq -r '.sinal' <<<"$o4_sem_red")" = "redesenhar_tecnico" ] && \
   [ "$(jq -r '.sinal' <<<"$o4_com_red")" = "escalar_tecnico" ] && \
   [ "$(jq -r '.sinal' <<<"$o5_imp")" = "bloquear_impedimento" ] && \
   [ "$(ls -A "$PEND_DIR" | wc -l)" -eq 0 ]; then
  ok "recorrência técnica 1ª→3ª, R4 sem redesenho, pós-redesenho e impedimento com 0 pendências e stderr separado"
else
  fail "fluxo técnico: $o1 | $o2 | $o3 | $o4_sem_red | $o4_com_red | $o5_imp"
fi

# 2. Decisão humana imediata exige --natureza decisao_humana + --justificativa juntos
rc_dh1=0
"$SCRIPT" --us orq/181 --rodada 1 --pr https://github.com/BasisTI/orq/pull/110 --classe escopo_x --severidade serio --variante "v1" --decisao-humana >/dev/null || rc_dh1=$?
rc_dh2=0
"$SCRIPT" --us orq/181 --rodada 1 --pr https://github.com/BasisTI/orq/pull/110 --classe escopo_x --severidade serio --variante "v1" --natureza decisao_humana --decisao-humana >/dev/null || rc_dh2=$?
o_dh3=$("$SCRIPT" --us orq/181 --rodada 1 --pr https://github.com/BasisTI/orq/pull/110 --classe escopo_x --severidade serio --variante "v1" --natureza decisao_humana --decisao-humana --justificativa "escolha de contrato público")
if [ "$rc_dh1" -eq 2 ] && [ "$rc_dh2" -eq 2 ] && [ "$(jq -r '.sinal' <<<"$o_dh3")" = "interromper_e_decidir" ]; then
  ok "decisão humana imediata exige --natureza decisao_humana + --justificativa (recusa saída 2 quando ausentes)"
else
  fail "decisão humana imediata: rc1=$rc_dh1 rc2=$rc_dh2 o3=$o_dh3"
fi

# 3. Replay conflitante da mesma variante (R1 técnica reenviada como humana imediata) falha sem abrir episódio
o_r1_tec=$("$SCRIPT" --us orq/181 --rodada 1 --pr https://github.com/BasisTI/orq/pull/110 --classe c_replay --severidade serio --variante "mesma_var" --justificativa "bug tecnico")
o_r1_id=$("$SCRIPT" --us orq/181 --rodada 1 --pr https://github.com/BasisTI/orq/pull/110 --classe c_replay --severidade serio --variante "mesma_var" --justificativa "bug tecnico")
rc_conf=0
o_conf=$("$SCRIPT" --us orq/181 --rodada 1 --pr https://github.com/BasisTI/orq/pull/110 --classe c_replay --severidade serio --variante "mesma_var" --natureza decisao_humana --decisao-humana --justificativa "tentativa de reclassificar") || rc_conf=$?
if [ "$(jq -r '.sinal' <<<"$o_r1_tec")" = "corrigir_caso" ] && \
   [ "$(jq -r '.sinal' <<<"$o_r1_id")" = "corrigir_caso" ] && \
   [ "$rc_conf" -eq 1 ] && [ "$(jq -r '.sinal' <<<"$o_conf")" = "conflito_classificacao" ]; then
  ok "replay idêntico aceito e repetição com classificação conflitante falha com conflito_classificacao (saída 1)"
else
  fail "replay/conflito: id=$o_r1_id rc_conf=$rc_conf conf=$o_conf"
fi

# 4. Episódio humano/legado já aberto prevalecendo sobre entrada técnica NÃO rotula CLI antiga
touch "$STATE/episodio_humano_aberto"
o_prev=$("$SCRIPT" --us orq/181 --rodada 3 --pr https://github.com/BasisTI/orq/pull/110 --classe identidade_destino --severidade serio --variante "recorrencia" --justificativa "tecnica")
rm -f "$STATE/episodio_humano_aberto"
if [ "$(jq -r '.sinal' <<<"$o_prev")" = "interromper_e_decidir" ] && \
   [ "$(jq -r '.natureza' <<<"$o_prev")" = "decisao_humana" ] && \
   [ "$(jq -r '.episodio_previo_preservado' <<<"$o_prev")" = "true" ] && \
   [ "$(ls -A "$PEND_DIR" | wc -l)" -eq 0 ]; then
  ok "episódio humano/legado já aberto prevalecendo é preservado (episodio_previo_preservado=true, sem saída 4 nem arquivo novo)"
else
  fail "episódio humano prévio: $o_prev"
fi

# 5. Recorrência intercalada A/B/A/B/A + rodada mista (técnica + humana)
oa1=$("$SCRIPT" --us orq/181 --rodada 1 --pr https://github.com/BasisTI/orq/pull/111 --classe cl_a --severidade bloqueante --variante "a1" --modelo gemini-4-neon-medium --familia gemini)
ob1=$("$SCRIPT" --us orq/181 --rodada 2 --pr https://github.com/BasisTI/orq/pull/111 --classe cl_b --severidade serio --variante "b1" --modelo gpt-6.3-astra --familia gpt)
oa2=$("$SCRIPT" --us orq/181 --rodada 3 --pr https://github.com/BasisTI/orq/pull/111 --classe cl_a --severidade bloqueante --variante "a2" --modelo claude-opus-5-5 --familia claude --regressao)
ob2=$("$SCRIPT" --us orq/181 --rodada 4 --pr https://github.com/BasisTI/orq/pull/111 --classe cl_b --severidade serio --variante "b2" --modelo gemini-4-neon-medium --familia gemini)
oa3=$("$SCRIPT" --us orq/181 --rodada 5 --pr https://github.com/BasisTI/orq/pull/111 --classe cl_a --severidade bloqueante --variante "a3" --modelo gpt-6.3-astra --familia gpt)
oh1=$("$SCRIPT" --us orq/181 --rodada 5 --pr https://github.com/BasisTI/orq/pull/111 --classe escopo_rodada5 --severidade serio --variante "h1" --natureza decisao_humana --decisao-humana --justificativa "decisao de produto na mesma rodada")
if [ "$(jq -r '.sinal' <<<"$oa1")" = "corrigir_caso" ] && \
   [ "$(jq -r '.sinal' <<<"$ob1")" = "corrigir_caso" ] && \
   [ "$(jq -r '.sinal' <<<"$oa2")" = "corrigir_classe_com_matriz" ] && \
   [ "$(jq -r '.sinal' <<<"$ob2")" = "corrigir_classe_com_matriz" ] && \
   [ "$(jq -r '.sinal' <<<"$oa3")" = "redesenhar_tecnico" ] && \
   [ "$(jq -r '.sinal' <<<"$oh1")" = "interromper_e_decidir" ]; then
  ok "recorrência intercalada A/B/A/B/A + rodada mista técnica/humana segue decisões da Central"
else
  fail "intercalada/mista: $oa1 | $ob1 | $oa2 | $ob2 | $oa3 | $oh1"
fi

# Prepara itens válidos e divergentes para testes de lote consolidado
ITENS="$TMP/itens.json"
ITENS_DIV="$TMP/itens_div.json"
cat >"$ITENS" <<'EOF'
[
  {
    "codigo": "escopo_a",
    "titulo": "Decidir escopo A",
    "classe_causa": "escopo_a",
    "escalada_codigo": "esc-orq-181-c1-escopo_a-e1",
    "efeito": "Altera contrato público da CLI",
    "recomendacao": "Manter compatibilidade na v25",
    "opcoes": [
      {"id": 1, "titulo": "Manter compatibilidade", "descricao": "Preserva compatibilidade.", "recomendada": true, "acao": "resolver_episodio"},
      {"id": 2, "titulo": "Quebrar contrato", "descricao": "Atualiza contrato.", "recomendada": false, "acao": "resolver_episodio"}
    ]
  }
]
EOF
sed 's/Altera contrato público da CLI/EFEITO DIVERGENTE/' "$ITENS" >"$ITENS_DIV"

# 6. Validação de destino ANTES de publicar (outro projeto, fora de ORQ_TRABALHO_DIR, titular divergente, vínculo órfão)
rc_proj=0
out_proj=$("$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 3 --pr https://github.com/BasisTI/orq/pull/110 --itens-json "$ITENS" --pendencias-dir "$PEND_OUTRO") || rc_proj=$?
FORA_RAIZ="$TMP/outra_raiz/orq/TG-181/pendencias"
mkdir -p "$FORA_RAIZ"
rc_fora=0
out_fora=$("$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 3 --pr https://github.com/BasisTI/orq/pull/110 --itens-json "$ITENS" --pendencias-dir "$FORA_RAIZ") || rc_fora=$?
touch "$STATE/coord_divergente"
rc_coord=0
out_coord=$("$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 3 --pr https://github.com/BasisTI/orq/pull/110 --itens-json "$ITENS" --pendencias-dir "$PEND_DIR" --coord outro-coord) || rc_coord=$?
rm -f "$STATE/coord_divergente"
ITENS_SEM_CLASSE="$TMP/itens_sem_classe.json"
jq 'map(del(.classe_causa))' "$ITENS" >"$ITENS_SEM_CLASSE"
rc_b1=0
"$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 3 --pr https://github.com/BasisTI/orq/pull/110 --itens-json "$ITENS_SEM_CLASSE" --pendencias-dir "$PEND_DIR" >/dev/null || rc_b1=$?
if [ "$rc_proj" -eq 2 ] && [ "$(jq -r '.sinal' <<<"$out_proj")" = "destino_incompativel" ] && \
   [ "$rc_fora" -eq 2 ] && [ "$(jq -r '.sinal' <<<"$out_fora")" = "destino_incompativel" ] && \
   [ "$rc_coord" -eq 2 ] && [ "$(jq -r '.sinal' <<<"$out_coord")" = "destino_incompativel" ] && \
   [ "$rc_b1" -eq 2 ] && \
   [ "$(ls -A "$PEND_DIR" | wc -l)" -eq 0 ] && [ "$(ls -A "$PEND_OUTRO" | wc -l)" -eq 0 ] && [ "$(ls -A "$FORA_RAIZ" | wc -l)" -eq 0 ]; then
  ok "destino incompatível (projeto/raiz/titular/vínculo órfão) recusado ANTES de expor qualquer arquivo"
else
  fail "validação destino: proj=$rc_proj fora=$rc_fora coord=$rc_coord b1=$rc_b1"
fi

# 7. Canonização de slug E conteúdo: BasisTI/orq/pull/0110/files e http://github.com:80/basisti/orq/pull/110/ são o MESMO lote
lote1=$("$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 3 --pr "https://github.com/BasisTI/orq/pull/0110/files?w=1" --itens-json "$ITENS" --pendencias-dir "$PEND_DIR")
lote2=$("$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 3 --pr "http://github.com:80/basisti/orq/pull/110/" --itens-json "$ITENS" --pendencias-dir "$PEND_DIR")
arq1=$(jq -r '.pendencia_arquivo' <<<"$lote1")
arq2=$(jq -r '.pendencia_arquivo' <<<"$lote2")
if [ "$(jq -r '.sinal' <<<"$lote1")" = "lote_decisao_publicado" ] && \
   [ "$(jq -r '.chave' <<<"$lote1")" = "orq/181#P1" ] && \
   [ "$(jq -r '.replay' <<<"$lote1")" = "false" ] && \
   [ "$(jq -r '.replay' <<<"$lote2")" = "true" ] && \
   [ "$arq1" = "$arq2" ] && \
   grep -q "pr_url: https://github.com/basisti/orq/pull/110$" "$arq1"; then
  ok "canonização de slug e conteúdo unifica BasisTI/orq/pull/0110/files e http://github.com:80/basisti/orq/pull/110/"
else
  fail "canonização lote: lote1=$lote1 lote2=$lote2"
fi

# 8. Mesma ref TG-181 em outro projeto (skills/181) e GitLab com subgrupos geram lotes isolados
lote_skills=$("$SCRIPT" --fechar-lote-decisao --us skills/181 --ciclo 1 --rodada 3 --pr "https://gitlab.exemplo.com/Basis/SubGrupo/App/-/merge_requests/0042/diffs" --itens-json "$ITENS" --pendencias-dir "$PEND_OUTRO")
arq_skills=$(jq -r '.pendencia_arquivo' <<<"$lote_skills")
if [ "$(jq -r '.chave' <<<"$lote_skills")" = "skills/181#P1" ] && \
   [ "$arq_skills" != "$arq1" ] && \
   grep -q "pr_url: https://gitlab.exemplo.com/basis/subgrupo/app/-/merge_requests/42$" "$arq_skills"; then
  ok "mesma ref TG-181 em outro projeto + GitLab com subgrupos canonizado e isolado"
else
  fail "skills/gitlab lote: $lote_skills"
fi

# 9. Republicação divergente falha com lote_divergente (saída 1)
rc_div=0
lote_div=$("$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 3 --pr "https://github.com/basisti/orq/pull/110" --itens-json "$ITENS_DIV" --pendencias-dir "$PEND_DIR") || rc_div=$?
if [ "$rc_div" -eq 1 ] && [ "$(jq -r '.sinal' <<<"$lote_div")" = "lote_divergente" ]; then
  ok "republicação divergente falha com lote_divergente (saída 1)"
else
  fail "republicação divergente: rc=$rc_div out=$lote_div"
fi

# 10. Importação: recusa determinística limpa arquivo novo; timeout preserva e replay confirma vínculo; JSON vazio/chave errada falha como importacao_incerta
PEND_R4="$TRABALHO/orq/TG-181/revisao/r4/pendencias"
mkdir -p "$PEND_R4"
touch "$STATE/falha_importar"
rc_imp=0
out_imp=$("$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 4 --pr https://github.com/BasisTI/orq/pull/110 --itens-json "$ITENS" --pendencias-dir "$PEND_R4") || rc_imp=$?
rm -f "$STATE/falha_importar"
if [ "$rc_imp" -eq 1 ] && [ "$(jq -r '.sinal' <<<"$out_imp")" = "erro_importacao_lote" ] && [ "$(ls -A "$PEND_R4" | wc -l)" -eq 0 ]; then
  ok "recusa determinística da importação remove arquivo novo e retorna erro_importacao_lote"
else
  fail "falha determinística importar: rc=$rc_imp out=$out_imp arquivos=$(ls -A "$PEND_R4" | wc -l)"
fi

touch "$STATE/perda_retorno_importar"
rc_inc=0
out_inc=$("$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 5 --pr https://github.com/BasisTI/orq/pull/110 --itens-json "$ITENS" --pendencias-dir "$PEND_R4") || rc_inc=$?
rm -f "$STATE/perda_retorno_importar"
out_rep_ok=$("$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 5 --pr https://github.com/BasisTI/orq/pull/110 --itens-json "$ITENS" --pendencias-dir "$PEND_R4")
if [ "$rc_inc" -eq 1 ] && [ "$(jq -r '.sinal' <<<"$out_inc")" = "importacao_incerta" ] && \
   [ "$(jq -r '.sinal' <<<"$out_rep_ok")" = "lote_decisao_publicado" ] && \
   [ "$(jq -r '.chave' <<<"$out_rep_ok")" = "orq/181#P1" ]; then
  ok "timeout preserva arquivo (importacao_incerta) e replay idêntico posterior reimporta e confirma vínculo"
else
  fail "timeout+replay: rc_inc=$rc_inc out_inc=$out_inc out_rep_ok=$out_rep_ok"
fi

touch "$STATE/importar_vazio"
rc_vaz=0
out_vaz=$("$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 6 --pr https://github.com/BasisTI/orq/pull/110 --itens-json "$ITENS" --pendencias-dir "$PEND_R4") || rc_vaz=$?
rm -f "$STATE/importar_vazio"
touch "$STATE/importar_chave_errada"
rc_ch=0
out_ch=$("$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 7 --pr https://github.com/BasisTI/orq/pull/110 --itens-json "$ITENS" --pendencias-dir "$PEND_R4") || rc_ch=$?
rm -f "$STATE/importar_chave_errada"
if [ "$rc_vaz" -eq 1 ] && [ "$(jq -r '.sinal' <<<"$out_vaz")" = "importacao_incerta" ] && \
   [ "$rc_ch" -eq 1 ] && [ "$(jq -r '.sinal' <<<"$out_ch")" = "importacao_incerta" ]; then
  ok "saída 0 com JSON vazio ou chave divergente falha como importacao_incerta (preservando arquivos)"
else
  fail "importacao sem confirmacao estruturada: vaz=$rc_vaz/$out_vaz ch=$rc_ch/$out_ch"
fi

touch "$STATE/importar_alterado"
rc_alt=0
out_alt=$("$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 8 --pr https://github.com/BasisTI/orq/pull/110 --itens-json "$ITENS_DIV" --pendencias-dir "$PEND_R4") || rc_alt=$?
rm -f "$STATE/importar_alterado"
touch "$STATE/importar_divergente_repetido"
rc_drep=0
out_drep=$("$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 9 --pr https://github.com/BasisTI/orq/pull/110 --itens-json "$ITENS_DIV" --pendencias-dir "$PEND_R4") || rc_drep=$?
rm -f "$STATE/importar_divergente_repetido"
if [ "$rc_alt" -eq 1 ] && [ "$(jq -r '.sinal' <<<"$out_alt")" = "lote_divergente" ] && \
   [ "$rc_drep" -eq 1 ] && [ "$(jq -r '.sinal' <<<"$out_drep")" = "lote_divergente" ]; then
  ok "Central sinalizando alterado ou conteudo_divergente (inclusive repetido) falha com lote_divergente"
else
  fail "divergencia na Central: alt=$rc_alt/$out_alt drep=$rc_drep/$out_drep"
fi

# 11. Sonda positiva fail-closed: CLI v15, servidor v15, cliente_desatualizado (saída 4) e Central indisponível (saída 1)
PEND_ISO="$TRABALHO/orq/TG-181/revisao/r10/pendencias"
mkdir -p "$PEND_ISO"
touch "$STATE/orq_v15"
rc_v15=0; out_v15=$("$SCRIPT" --us orq/181 --rodada 1 --pr https://github.com/BasisTI/orq/pull/110 --classe c_v15 --severidade bloqueante --variante "v1") || rc_v15=$?
rm -f "$STATE/orq_v15"

touch "$STATE/servidor_v15"
rc_srv15=0; out_srv15=$("$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 10 --pr https://github.com/BasisTI/orq/pull/110 --itens-json "$ITENS" --pendencias-dir "$PEND_ISO") || rc_srv15=$?
rm -f "$STATE/servidor_v15"

touch "$STATE/cliente_desatualizado"
rc_cli=0; out_cli=$("$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 10 --pr https://github.com/BasisTI/orq/pull/110 --itens-json "$ITENS" --pendencias-dir "$PEND_ISO") || rc_cli=$?
rm -f "$STATE/cliente_desatualizado"

touch "$STATE/central_indisponivel"
rc_ind=0; out_ind=$("$SCRIPT" --fechar-lote-decisao --us orq/181 --ciclo 1 --rodada 10 --pr https://github.com/BasisTI/orq/pull/110 --itens-json "$ITENS" --pendencias-dir "$PEND_ISO") || rc_ind=$?
rm -f "$STATE/central_indisponivel"

if [ "$rc_v15" -eq 4 ] && [ "$(jq -r '.sinal' <<<"$out_v15")" = "orq_desatualizado" ] && \
   [ "$rc_srv15" -eq 4 ] && [ "$(jq -r '.sinal' <<<"$out_srv15")" = "orq_desatualizado" ] && \
   [ "$rc_cli" -eq 4 ] && [ "$(jq -r '.sinal' <<<"$out_cli")" = "orq_desatualizado" ] && \
   [ "$rc_ind" -eq 1 ] && [ "$(jq -r '.sinal' <<<"$out_ind")" = "central_indisponivel" ] && \
   [ "$(ls -A "$PEND_ISO" | wc -l)" -eq 0 ]; then
  ok "sonda fail-closed barra CLI v15, servidor v15, cliente_desatualizado (saída 4) e Central fora do ar (saída 1) com 0 arquivos"
else
  fail "sonda fail-closed: v15=$rc_v15 srv15=$rc_srv15 cli=$rc_cli ind=$rc_ind arqs=$(ls -A "$PEND_ISO" | wc -l)"
fi

# 12. Regressões #145 preservadas: --aprovar-pr com --ciclo explícito, replay_ignorado (false e true) e pr_ja_aprovada_mesmo_sha (saída 3)
out_ap=$("$SCRIPT" --aprovar-pr --us orq/181 --ciclo 2 --rodada 9 --pr https://github.com/BasisTI/skills/pull/100 --sha aaaaaaa1111111 --modelo gpt-6.3-astra)
touch "$STATE/replay_ignorado"
out_rep_f=$("$SCRIPT" --aprovar-pr --us orq/181 --ciclo 2 --rodada 1 --pr https://github.com/BasisTI/skills/pull/100 --sha aaaaaaa1111111)
rm -f "$STATE/replay_ignorado"
touch "$STATE/replay_ignorado_vigente"
out_rep_t=$("$SCRIPT" --aprovar-pr --us orq/181 --ciclo 2 --rodada 1 --pr https://github.com/BasisTI/skills/pull/100 --sha aaaaaaa1111111)
rm -f "$STATE/replay_ignorado_vigente"
touch "$STATE/pr_aprovada"
rc_re=0
out_re=$("$SCRIPT" --us orq/181 --ciclo 2 --rodada 10 --pr https://github.com/BasisTI/skills/pull/100 --classe qualquer --severidade serio --variante "reabrir" --sha aaaaaaa1111111) || rc_re=$?
rm -f "$STATE/pr_aprovada"

if [ "$(jq -r '.sinal' <<<"$out_ap")" = "pr_aprovada" ] && \
   [ "$(jq -r '.resultado.ciclo' <<<"$out_ap")" = "2" ] && \
   [ "$(jq -r '.sinal' <<<"$out_rep_f")" = "replay_ignorado" ] && [ "$(jq -r '.vigente' <<<"$out_rep_f")" = "false" ] && \
   [ "$(jq -r '.sinal' <<<"$out_rep_t")" = "replay_ignorado" ] && [ "$(jq -r '.vigente' <<<"$out_rep_t")" = "true" ] && \
   [ "$rc_re" -eq 3 ] && [ "$(jq -r '.sinal' <<<"$out_re")" = "pr_ja_aprovada_mesmo_sha" ]; then
  ok "regressões #145 preservadas: --aprovar-pr com --ciclo, replay_ignorado (false/true) e pr_ja_aprovada_mesmo_sha (saída 3)"
else
  fail "regressões #145: ap=$out_ap rep_f=$out_rep_f rep_t=$out_rep_t re=$rc_re/$out_re"
fi

if [ "$falhas" -gt 0 ]; then
  echo "FALHOU: $falhas caso(s)"
  exit 1
fi
echo "OK: todos os casos de registrar-recorrencia.sh passaram"
