#!/usr/bin/env bash
# Espera a pipeline do HEAD de uma MR terminar e diz se ela serve de aceite
# (references/ciclo-da-mr.md, passo 2), emitindo sinal antecipado consumível
# quando um job obrigatório falha durante a execução.
#
# SOMENTE LEITURA no GitLab. Rode de dentro do repositório (o `:id` do glab vem
# do remote). Só grava no arquivo informado por `--sinais` / `ARQUIVO_SINAIS`.
#
# Uso:
#   esperar-pipeline-mr.sh [opções] <mr_iid> [limite_em_segundos]   (padrão: 3600)
#
# Opções:
#   --sinais <arquivo>             grava cada sinal antecipado como linha JSON (NDJSON)
#   --jobs-obrigatorios <lista>    CSV de nomes de jobs obrigatórios (padrão: todo job
#                                  com allow_failure=false)
#
# Variáveis opcionais:
#   ARQUIVO_SINAIS      mesmo efeito de --sinais
#   JOBS_OBRIGATORIOS   mesmo efeito de --jobs-obrigatorios
#   INTERVALO           segundos entre leituras (padrão: 20, inteiro >= 1)
#   MAX_FALHAS_LEITURA  falhas consecutivas de API/evidência até sair 5 (padrão: 5)
#
# Separação entre diagnóstico antecipado e aceite:
#   - Enquanto a pipeline do head (origem `merge_request_event`) está rodando,
#     este script lê os jobs paginados (com retries) e emite um sinal consumível
#     (`SINAL_FALHA_OBRIGATORIA <json>` no stdout e, se configurado, no arquivo
#     NDJSON) uma única vez por (projeto, pipeline, job, tentativa, SHA) quando
#     um job obrigatório falha de forma não transitória na tentativa ativa.
#   - Continua observando os demais resultados até a pipeline terminar (ou o
#     head mudar com um novo push). Falha transitória, job opcional
#     (`allow_failure=true`) e tentativa substituída por retry não geram sinal
#     de bloqueio definitivo.
#   - Sinal antecipado nunca é aceite e nunca vira saída 0. O aceite (saída 0)
#     só acontece após a pipeline inteira do head terminar `success` com origem
#     `merge_request_event`, tentativa mais recente de `check-quality` =
#     `success`, trace lido com análise efetiva e head/pipeline revalidados.
#   - Falha de API ou leitura de evidência inconclusiva falha fechado (retenta
#     e, se persistir ou for erro permanente HTTP 401/403/404, sai 5).
#
# Imprime uma linha por mudança de estado, linhas `SINAL_FALHA_OBRIGATORIA <json>`
# durante a execução e, no fim, o resumo compatível:
#   pipeline <id> sha <sha> status <status> check-quality <status> <web_url>
#
# Saída:
#   0  pipeline do head terminou (`merge_request_event`, `success`) e
#      `check-quality` mais recente = `success` com análise efetiva (revalidado)
#   1  pipeline do head terminou, mas não serve: falhou, cancelada, skipped,
#      manual, ou `check-quality` ausente, skipped ou failed
#   2  uso / ambiente
#   3  limite de tempo atingido (head ainda sem pipeline final válida)
#   4  verde SEM ANÁLISE: `check-quality` passou dizendo "Nenhuma mudança
#      detectada" -- a MR não tocou caminho de target nenhum. Normal numa story
#      com a tag `config`; em mudança de código, é sinal de que nada foi avaliado.
#   5  inconclusivo: falha permanente ou repetida de API / leitura de evidência

set -euo pipefail

ARQUIVO_SINAIS="${ARQUIVO_SINAIS:-}"
JOBS_OBRIGATORIOS="${JOBS_OBRIGATORIOS:-}"
INTERVALO="${INTERVALO:-20}"
MAX_FALHAS_LEITURA="${MAX_FALHAS_LEITURA:-5}"

uso() {
  echo "uso: $0 [--sinais <arquivo>] [--jobs-obrigatorios <lista>] <mr_iid> [limite_em_segundos]" >&2
  exit 2
}

inteiro() { [[ "$1" =~ ^[0-9]{1,6}$ ]]; }

POS=()
while [ "$#" -gt 0 ]; do
  case "$1" in
    --sinais)
      [ "$#" -ge 2 ] || uso
      ARQUIVO_SINAIS="$2"
      shift 2
      ;;
    --sinais=*)
      ARQUIVO_SINAIS="${1#--sinais=}"
      shift
      ;;
    --jobs-obrigatorios)
      [ "$#" -ge 2 ] || uso
      JOBS_OBRIGATORIOS="$2"
      shift 2
      ;;
    --jobs-obrigatorios=*)
      JOBS_OBRIGATORIOS="${1#--jobs-obrigatorios=}"
      shift
      ;;
    --)
      shift
      while [ "$#" -gt 0 ]; do POS+=("$1"); shift; done
      ;;
    -*)
      uso
      ;;
    *)
      POS+=("$1")
      shift
      ;;
  esac
done

[ "${#POS[@]}" -ge 1 ] && [ "${#POS[@]}" -le 2 ] || uso
MR="${POS[0]}"
LIMITE="${POS[1]:-3600}"

inteiro "$MR" || uso
inteiro "$LIMITE" || uso
inteiro "$INTERVALO" && [ "$INTERVALO" -ge 1 ] || { echo "INTERVALO inválido: $INTERVALO" >&2; exit 2; }
inteiro "$MAX_FALHAS_LEITURA" && [ "$MAX_FALHAS_LEITURA" -ge 1 ] || { echo "MAX_FALHAS_LEITURA inválido: $MAX_FALHAS_LEITURA" >&2; exit 2; }

for cmd in glab jq; do
  command -v "$cmd" >/dev/null 2>&1 || { echo "falta \`$cmd\` no PATH" >&2; exit 2; }
done

if [ -n "$ARQUIVO_SINAIS" ]; then
  if [ -d "$ARQUIVO_SINAIS" ]; then
    echo "ARQUIVO_SINAIS aponta para um diretório: $ARQUIVO_SINAIS" >&2
    exit 2
  fi
  sinais_dir=$(dirname "$ARQUIVO_SINAIS")
  if [ ! -d "$sinais_dir" ] && ! mkdir -p "$sinais_dir" 2>/dev/null; then
    echo "não foi possível criar diretório de sinais: $sinais_dir" >&2
    exit 2
  fi
  if ! : >> "$ARQUIVO_SINAIS" 2>/dev/null; then
    echo "não foi possível escrever em ARQUIVO_SINAIS: $ARQUIVO_SINAIS" >&2
    exit 2
  fi
fi

GLAB=(glab)
if command -v timeout >/dev/null 2>&1; then
  GLAB=(timeout 60 glab)
fi

agora() { date +%s; }
iso_utc() { date -u +%Y-%m-%dT%H:%M:%SZ; }

erro_permanente() {
  case "$1" in
    *"HTTP 401"*|*"HTTP 403"*|*"HTTP 404"*|*"401 Unauthorized"*|*"403 Forbidden"*|*"404 Not Found"*|*"404 Not found"*) return 0 ;;
    *) return 1 ;;
  esac
}

falha_transitoria() {
  case "$1" in
    runner_system_failure|api_failure|stuck_or_timeout_failure|scheduler_failure|data_integrity_failure|job_execution_timeout|runner_unsupported|unmet_prerequisites|stale_schedule|archived_failure|unknown_failure)
      return 0 ;;
    *)
      return 1 ;;
  esac
}

job_na_lista_obrigatoria() {
  local nome="$1"
  [ -z "$JOBS_OBRIGATORIOS" ] && return 0
  local IFS=,
  local item
  for item in $JOBS_OBRIGATORIOS; do
    item="${item#"${item%%[![:space:]]*}"}"
    item="${item%"${item##*[![:space:]]}"}"
    [ -n "$item" ] && [ "$item" = "$nome" ] && return 0
  done
  return 1
}

# Lê a MR e popula MR_JSON / MR_RAW. Retorna 0 se objeto JSON válido com .sha.
ler_mr() {
  MR_RAW=""
  MR_JSON=""
  if MR_RAW=$("${GLAB[@]}" mr view "$MR" --output json 2>&1); then
    MR_JSON=$(printf '%s' "$MR_RAW" | tr -d '\000-\037')
    if [ -n "$MR_JSON" ] && jq -e 'type == "object" and ((.sha // "") | length > 0)' <<<"$MR_JSON" >/dev/null 2>&1; then
      return 0
    fi
  fi
  return 1
}

extrair_mr() {
  local json="$1"
  local pfx="$2"
  local vals
  vals=$(jq -r '[
    (.sha // ""),
    (.head_pipeline.id // "" | tostring),
    (.head_pipeline.sha // ""),
    (.head_pipeline.status // ""),
    (.head_pipeline.source // ""),
    (.head_pipeline.web_url // ""),
    (.project_id // "" | tostring),
    (.references.full // ""),
    (.web_url // "")
  ] | join("\u001f")' <<<"$json")
  local _sha _pid _psha _pstatus _psource _purl _proj_id _ref_full _mr_url
  IFS=$'\x1f' read -r _sha _pid _psha _pstatus _psource _purl _proj_id _ref_full _mr_url <<<"$vals"

  local _proj=""
  if [ -n "$_ref_full" ] && [[ "$_ref_full" == *"!"* ]]; then
    _proj="${_ref_full%%!*}"
  elif [ -n "$_proj_id" ]; then
    _proj="$_proj_id"
  elif [ -n "$_mr_url" ] && [[ "$_mr_url" == *"/-/merge_requests/"* ]]; then
    _proj="${_mr_url%%/-/merge_requests/*}"
    _proj="${_proj#https://}"
    _proj="${_proj#http://}"
    _proj="${_proj#*/}"
  else
    _proj=":id"
  fi

  printf -v "${pfx}head" '%s' "$_sha"
  printf -v "${pfx}pid" '%s' "$_pid"
  printf -v "${pfx}psha" '%s' "$_psha"
  printf -v "${pfx}pstatus" '%s' "$_pstatus"
  printf -v "${pfx}psource" '%s' "$_psource"
  printf -v "${pfx}purl" '%s' "$_purl"
  printf -v "${pfx}proj_id" '%s' "$_proj_id"
  printf -v "${pfx}proj" '%s' "$_proj"
}

# Lê todos os jobs paginados (incluindo retried) da pipeline.
# Popula JOBS_JSON (array JSON consolidado) / JOBS_RAW.
ler_jobs_pipeline() {
  local pid_arg="$1"
  JOBS_RAW=""
  JOBS_JSON=""
  if JOBS_RAW=$("${GLAB[@]}" api --paginate "projects/:id/pipelines/${pid_arg}/jobs?per_page=100&include_retried=true" 2>&1); then
    local limpo
    limpo=$(printf '%s' "$JOBS_RAW" | tr -d '\000-\037')
    if JOBS_JSON=$(jq -sc '
      if length == 0 then []
      elif all(type == "array") then
        add
        | if all(type == "object"
                 and (.id | type == "number")
                 and (.name | type == "string" and length > 0)
                 and (.status | type == "string" and length > 0)
                 and (.allow_failure | type == "boolean"))
             and (length == (unique_by(.id) | length))
          then .
          else error("job-incompleto-ou-duplicado")
          end
      else error("nao-array")
      end
    ' <<<"$limpo" 2>/dev/null); then
      return 0
    fi
  fi
  return 1
}

# Consolida por nome de job ordenando por id: retorna a tentativa mais recente de cada job
# com `tentativa` (1-based) e `total_tentativas`.
resumir_tentativas_ativas() {
  jq -c '
    group_by(.name)
    | map(
        sort_by(.id)
        | (length) as $n
        | .[-1] + {
            tentativa: $n,
            total_tentativas: $n
          }
      )
  ' <<<"$1"
}

# Revalida a MR para garantir que head, pipeline e origem não mudaram durante a leitura.
# $1 = modo ("sinal" | "aceite" | "terminal")
# Retorna:
#   0 = consistente
#   1 = mudou durante a leitura (descartar snapshot e reler)
#   2 = erro de leitura da MR (inconclusivo)
revalidar_mr() {
  local modo="$1"
  if ! ler_mr; then
    return 2
  fi
  extrair_mr "$MR_JSON" "r_"
  if [ "$r_head" != "$head" ] || [ "$r_pid" != "$pid" ] || [ "$r_psha" != "$head" ] || [ "$r_psource" != "merge_request_event" ]; then
    return 1
  fi
  if [ "$modo" = "aceite" ] && [ "$r_pstatus" != "success" ]; then
    return 1
  fi
  if [ "$modo" = "terminal" ] && [ "$r_pstatus" != "$pstatus" ]; then
    return 1
  fi
  if [ "$modo" = "sinal" ] && [ "$r_pstatus" != "$pstatus" ]; then
    return 1
  fi
  return 0
}

registrar_falha_leitura() {
  local contexto="$1"
  local detalhe_raw="$2"
  falhas_leitura=$((falhas_leitura + 1))
  local msg
  msg=$(printf '%s' "$detalhe_raw" | tr -d '\000-\037')
  msg="${msg:0:160}"
  ultimo="inconclusivo: $contexto"
  if erro_permanente "$detalhe_raw" || [ "$falhas_leitura" -ge "$MAX_FALHAS_LEITURA" ]; then
    echo "evidência inconclusiva ($contexto; $falhas_leitura falha(s) ou erro permanente): $msg" >&2
    exit 5
  fi
  printf '%s  evidência inconclusiva (%s): %s; tentando de novo\n' "$(date +%H:%M:%S)" "$contexto" "$msg"
}

emitir_sinal() {
  local jname="$1" jid="$2" jtent="$3" jstatus="$4" jreason="$5" jurl="$6"
  local sinal_json
  sinal_json=$(jq -cn \
    --arg tipo "falha-job-obrigatorio" \
    --arg projeto "$proj" \
    --arg project_id "$proj_id" \
    --argjson mr_iid "$MR" \
    --argjson pipeline_id "$pid" \
    --arg pipeline_status "$pstatus" \
    --arg pipeline_source "$psource" \
    --arg job "$jname" \
    --argjson job_id "$jid" \
    --argjson tentativa "$jtent" \
    --arg sha "$head" \
    --arg status "$jstatus" \
    --arg failure_reason "$jreason" \
    --arg web_url "$jurl" \
    --arg detectado_em "$(iso_utc)" \
    '{
      tipo: $tipo,
      diagnostico_antecipado: true,
      aceite: false,
      projeto: $projeto,
      project_id: (if $project_id == "" then null else ($project_id | tonumber? // $project_id) end),
      mr_iid: $mr_iid,
      pipeline_id: $pipeline_id,
      pipeline_status: $pipeline_status,
      pipeline_source: $pipeline_source,
      job: $job,
      job_id: $job_id,
      tentativa: $tentativa,
      sha: $sha,
      status: $status,
      failure_reason: (if $failure_reason == "" then null else $failure_reason end),
      allow_failure: false,
      web_url: $web_url,
      detectado_em: $detectado_em
    }')
  printf 'SINAL_FALHA_OBRIGATORIA %s\n' "$sinal_json"
  if [ -n "$ARQUIVO_SINAIS" ]; then
    if ! printf '%s\n' "$sinal_json" >> "$ARQUIVO_SINAIS"; then
      echo "aviso: falha ao gravar sinal em $ARQUIVO_SINAIS" >&2
    fi
  fi
}

# Normaliza linhas do trace removendo \r, ANSI e prefixos de log (timestamp GitLab Runner e
# Dagger plain progress), para que comandos ecoados e saídas terminais sejam avaliados ancorados.
# 100% compatível com gawk e mawk (sem quantificadores {n} no awk).
normalizar_linhas_trace() {
  sed -E $'s/\x1b\\[[0-9;?]*[ -\\/]*[@-~]//g; s/\r$//' <<<"$1" | awk '
    {
      l = $0
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", l)
      while (1) {
        antes = l
        sub(/^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9](\.[0-9]+)?(Z|[+-][0-9][0-9]:[0-9][0-9])[[:space:]]+([0-9a-fA-F][0-9a-fA-F][OE][+ ]?[[:space:]]*)?/, "", l)
        sub(/^([0-9]+:[0-9][0-9](\.[0-9]+)?[[:space:]]*\|[[:space:]]*|#[0-9]+[[:space:]]+[0-9.]+[[:space:]]+)/, "", l)
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", l)
        if (l == antes) break
      }
      if (l != "") print l
    }
  '
}

# Verifica linha inteira ancorada de resumo Maven `Tests run: R, Failures: F, Errors: E[, Skipped: S]`
# exigindo >= 1 teste efetivamente executado (R > 0, F == 0, E == 0 e R > S). Compatível com mawk/gawk.
linha_maven_tests_run_positiva() {
  awk '
    function extrair_num(linha, pat,    t) {
      if (!match(linha, pat)) return -1
      t = substr(linha, RSTART, RLENGTH)
      sub(/^[^0-9]*/, "", t)
      return t + 0
    }
    BEGIN { ok = 0 }
    {
      l = tolower($0)
      if (l !~ /^(\[info\][[:space:]]+)?tests[[:space:]]+run:[[:space:]]*[0-9]+,[[:space:]]*failures:[[:space:]]*[0-9]+,[[:space:]]*errors:[[:space:]]*[0-9]+(,[[:space:]]*skipped:[[:space:]]*[0-9]+)?(,.*)?$/) {
        next
      }
      run = extrair_num(l, "tests[[:space:]]+run:[[:space:]]*[0-9]+")
      fail = extrair_num(l, "failures:[[:space:]]*[0-9]+")
      errs = extrair_num(l, "errors:[[:space:]]*[0-9]+")
      skip = extrair_num(l, "skipped:[[:space:]]*[0-9]+")
      if (skip < 0) skip = 0
      if (run > 0 && fail == 0 && errs == 0 && run > skip) { ok = 1; exit 0 }
    }
    END { exit(ok ? 0 : 1) }
  ' <<<"$1"
}

# Verifica linha inteira ancorada de resumo Vitest `Tests  P passed [| S skipped] [| T todo] (TOTAL)`
# exigindo P > 0, nenhum failed e soma exata das parcelas igual a TOTAL (S2). Compatível com mawk/gawk.
linha_vitest_positiva() {
  awk '
    BEGIN { ok = 0 }
    {
      l = tolower($0)
      if (l !~ /^tests?[[:space:]]+[0-9]+[[:space:]]+(passed|skipped|todo)([[:space:]]+\|[[:space:]]+[0-9]+[[:space:]]+(passed|skipped|todo))*[[:space:]]+\([0-9]+\)$/) {
        next
      }
      tot = l
      sub(/^.*\(/, "", tot)
      sub(/\)$/, "", tot)
      tot = tot + 0
      if (tot <= 0) next
      corpo = l
      sub(/^tests?[[:space:]]+/, "", corpo)
      sub(/[[:space:]]+\([0-9]+\)$/, "", corpo)
      k = split(corpo, segs, /\|/)
      passed = 0
      soma = 0
      valido = 1
      for (i = 1; i <= k; i++) {
        s = segs[i]
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
        n = split(s, p, /[[:space:]]+/)
        if (n != 2 || p[1] !~ /^[0-9]+$/) { valido = 0; break }
        v = p[1] + 0
        soma += v
        if (p[2] == "passed") passed += v
        else if (p[2] != "skipped" && p[2] != "todo") { valido = 0; break }
      }
      if (valido && passed > 0 && soma == tot) { ok = 1; exit 0 }
    }
    END { exit(ok ? 0 : 1) }
  ' <<<"$1"
}

# Valida evidência terminal do template Daggerverse orchestrator com máquina de estados monotônica
# por alvo/bloco (B1/B2):
# - Cada linha inteira ancorada `Targets para quality check: [...]` inicia um bloco independente;
#   o bloco anterior precisa estar completo antes de abrir o próximo.
# - Dentro do bloco, um novo `[Quality] Verificando: <alvo>` invalida qualquer `[Quality] OK: <alvo>`
#   anterior e exige uma conclusão `[Quality] OK: <alvo>` posterior.
# - Qualquer inconsistência (ex.: alvo fora da lista anunciada) marca `erro = 1` irreversível,
#   preservado no bloco END tanto em gawk quanto em mawk.
# Retorna: 0 = aceita pelo template Daggerverse; 1 = rejeição definitiva; 2 = não é trace Daggerverse.
avaliar_template_daggerverse() {
  awk '
    function validar_bloco(    i, a, n_ok) {
      if (erro) return 0
      for (a in pend_alvo) {
        return 0
      }
      if (teve_anuncio) {
        if (n_anun == 0) return 0
        for (i = 1; i <= n_anun; i++) {
          if (!(anun[i] in ok_alvo)) return 0
        }
      }
      if (!tem_ok) return 0
      n_ok = 0
      for (a in ok_alvo) n_ok++
      if (n_ok == 0) return 0
      return 1
    }
    function limpar_bloco() {
      teve_anuncio = 0
      n_anun = 0
      tem_ok = 0
      delete anun
      delete anun_set
      delete pend_alvo
      delete ok_alvo
    }
    BEGIN { teve_dagger = 0; erro = 0; limpar_bloco() }
    {
      if ($0 ~ /^(🎯[[:space:]]+)?Targets para quality check:[[:space:]]*\[[^\]]*\]$/) {
        if (teve_dagger) {
          if (!validar_bloco()) { erro = 1; exit 1 }
          limpar_bloco()
        }
        teve_dagger = 1
        teve_anuncio = 1
        seg = $0
        sub(/^.*\[/, "", seg)
        sub(/\].*$/, "", seg)
        k = split(seg, arr, /[[:space:]]+/)
        for (i = 1; i <= k; i++) {
          if (arr[i] != "") {
            anun[++n_anun] = arr[i]
            anun_set[arr[i]] = 1
          }
        }
        next
      }
      if ($0 ~ /^(🔍[[:space:]]+)?\[Quality\][[:space:]]+Verificando:[[:space:]]+[^[:space:]]+$/) {
        teve_dagger = 1
        alvo = $0
        sub(/^.*Verificando:[[:space:]]+/, "", alvo)
        if (teve_anuncio && !(alvo in anun_set)) { erro = 1; exit 1 }
        delete ok_alvo[alvo]
        pend_alvo[alvo] = 1
        next
      }
      if ($0 ~ /^(✅[[:space:]]+)?\[Quality\][[:space:]]+OK:[[:space:]]+[^[:space:]]+$/) {
        teve_dagger = 1
        alvo = $0
        sub(/^.*OK:[[:space:]]+/, "", alvo)
        if (teve_anuncio && !(alvo in anun_set)) { erro = 1; exit 1 }
        delete pend_alvo[alvo]
        ok_alvo[alvo] = 1
        tem_ok = 1
        next
      }
    }
    END {
      if (erro) exit 1
      if (!teve_dagger) exit 2
      if (!validar_bloco()) exit 1
      exit 0
    }
  ' <<<"$1"
}

# Verifica se o trace contém evidência terminal positiva ancorada de templates suportados além do
# rodapé do runner, após normalização estrita de prefixos (timestamp GitLab, ANSI, Dagger e runner).
trace_tem_evidencia_analise() {
  local texto="$1"
  local uteis filtrado rc_dag=0
  uteis=$(
    normalizar_linhas_trace "$texto" \
      | grep -Eiv '^[[:space:]]*($|\$[[:space:]]|\+[[:space:]]|running with gitlab-runner|preparing the .*executor|preparing environment|getting source from git|executing "step_script"|restoring cache|saving cache|uploading artifacts|cleaning up project directory|job succeeded|section_start:|section_end:|using docker executor|pulling docker image|authenticated with image registry|skipping git submodules|checking out [0-9a-f]+|fetching changes)' \
      || true
  )
  [ -n "$uteis" ] || return 1
  if grep -Eiq '(\[quality\][[:space:]]*falhou:|quality[[:space:]]+gate[[:space:]]+failed|\b0[[:space:]]+target(\(s\)|s)?[[:space:]]+analisad|\ban[aá]lise\b.*\b(ignorada|desabilitada|desativada|pulada|skip(ped)?)\b|\b(ignorando|pulando|desabilitando|desativando)\b.*\ban[aá]lise\b|\banalysis\b.*\b(skipped|ignored|disabled)\b|\b(skipping|ignoring)\b.*\b(analysis|sonar|quality|check-quality)\b|\bsonar(qube|scanner)?\b.*\b(desativad[oa]|desabilitad[oa]|ignorad[oa]|skipped|disabled)\b|\bquality[[:space:]]+gate\b.*\b(skipped|disabled|desativad[oa]|desabilitad[oa]|failed|error)\b|\bcheck-quality\b.*\b(ignorad[oa]|desabilitad[oa]|desativad[oa]|skipped|disabled|failed)\b|\bsem[[:space:]]+an[aá]lise\b)' <<<"$uteis"; then
    return 1
  fi
  avaliar_template_daggerverse "$uteis" || rc_dag=$?
  if [ "$rc_dag" -eq 0 ]; then
    return 0
  elif [ "$rc_dag" -eq 1 ]; then
    return 1
  fi
  if linha_maven_tests_run_positiva "$uteis" || linha_vitest_positiva "$uteis"; then
    return 0
  fi
  filtrado=$(
    grep -Eiv '(desativad[oa]|desabilitad[oa]|disabled|ignorad[oa]|puland[oa]|not[[:space:]]+configured|n[aã]o[[:space:]]+configurad[oa]|no[[:space:]]+tests|nenhum[[:space:]]+teste|\b0[[:space:]]+tests?[[:space:]]+run\b|tests[[:space:]]+run:[[:space:]]*0\b|\bskipped\b|\bfailed\b)' <<<"$uteis" \
      || true
  )
  [ -n "$filtrado" ] || return 1
  if grep -Eiq '^((\[info\]|info:)[[:space:]]+)?(analysis[[:space:]]+successful(,.*)?|analysis[[:space:]]+total[[:space:]]+time:[[:space:]]+[0-9].*|quality[[:space:]]+gate([[:space:]]+status)?[[:space:]]*[:=][[:space:]]*(ok|passed|aprovad[oa]))$' <<<"$filtrado"; then
    return 0
  fi
  if grep -Eiq '^((tests?|test[[:space:]]+suites):[[:space:]]+[1-9][0-9]*[[:space:]]+passed(,.*)?|=+[[:space:]]+[1-9][0-9]*[[:space:]]+passed([[:space:]]+in[[:space:]]+[0-9.]+s)?[[:space:]]*=+)$' <<<"$filtrado"; then
    return 0
  fi
  grep -Eq '^(---[[:space:]]*PASS:[[:space:]]+[^[:space:]]+[[:space:]]+\([0-9]+\.[0-9]+s\)|ok[[:space:]]+[^[:space:]]+[[:space:]]+([0-9]+\.[0-9]+s|\(cached\))([[:space:]].*)?)$' <<<"$filtrado"
}

status_job_ativo() {
  case "$1" in
    running|pending|created|waiting_for_resource|preparing|scheduled) return 0 ;;
    *) return 1 ;;
  esac
}

status_job_terminal_aceite() {
  case "$1" in
    success|skipped|manual) return 0 ;;
    *) return 1 ;;
  esac
}

# Registra um job_id no histórico cumulativo ordenado por (proj|pid|head|jname).
registrar_job_id_visto() {
  local chave="$1" jid="$2"
  [ -n "$jid" ] || return 0
  local atual="${JOB_IDS_VISTOS[$chave]:-}"
  if [ -z "$atual" ]; then
    JOB_IDS_VISTOS["$chave"]="$jid"
    return 0
  fi
  case ",${atual}," in
    *",${jid},"*) return 0 ;;
  esac
  local IFS=',' item inserido=0 nova=""
  for item in $atual; do
    if [ "$inserido" -eq 0 ] && [ "$jid" -lt "$item" ]; then
      nova="${nova:+${nova},}${jid}"
      inserido=1
    fi
    nova="${nova:+${nova},}${item}"
  done
  if [ "$inserido" -eq 0 ]; then
    nova="${nova:+${nova},}${jid}"
  fi
  JOB_IDS_VISTOS["$chave"]="$nova"
}

# Devolve o ordinal 1-based estável do job_id no histórico cumulativo do grupo,
# ancorado em qualquer tentativa persistida no NDJSON para não resetar após reinício (S1).
tentativa_do_job() {
  local chave="$1" jid="$2"
  local chave_id="${chave}|${jid}"
  if [ -n "${JOB_TENTATIVA_PERSISTIDA[$chave_id]:-}" ]; then
    printf '%s' "${JOB_TENTATIVA_PERSISTIDA[$chave_id]}"
    return 0
  fi
  local atual="${JOB_IDS_VISTOS[$chave]:-}"
  local IFS=',' item ord=0 pers
  for item in $atual; do
    ord=$((ord + 1))
    pers="${JOB_TENTATIVA_PERSISTIDA[${chave}|${item}]:-}"
    if [ -n "$pers" ] && [ "$pers" -gt "$ord" ]; then
      ord="$pers"
    fi
    if [ "$item" = "$jid" ]; then
      printf '%s' "$ord"
      return 0
    fi
  done
  printf '1'
}

registrar_falha_confirmada_job() {
  local grupo="$1" jid="$2"
  [ -n "$jid" ] || return 0
  local atual="${JOB_FALHA_CONFIRMADA_ID[$grupo]:-0}"
  if [ "$jid" -gt "$atual" ]; then
    JOB_FALHA_CONFIRMADA_ID["$grupo"]="$jid"
  fi
}

# Conta a união de jobs obrigatórios inválidos/falhados no histórico cumulativo com falhas
# confirmadas sem resolução posterior na listagem atual, evitando duplicar o mesmo job na contagem (M1).
contar_jobs_inconsistentes_aceite() {
  local ativas_json="$1"
  local prefixo="${proj}|${pid}|${head}|"
  local -A uniao=()
  local grupo max_id chave_max st allow jname id_falhado id_atual st_atual
  for grupo in "${!JOB_IDS_VISTOS[@]}"; do
    case "$grupo" in
      "${prefixo}"*) ;;
      *) continue ;;
    esac
    max_id=$(ultimo_id_visto "$grupo")
    chave_max="${grupo}|${max_id}"
    allow="${JOB_ALLOW_VISTO[$chave_max]:-true}"
    [ "$allow" = "false" ] || continue
    st="${JOB_STATUS_VISTO[$chave_max]:-}"
    if ! status_job_ativo "$st" && ! status_job_terminal_aceite "$st"; then
      uniao["$grupo"]=1
    fi
  done
  for grupo in "${!JOB_FALHA_CONFIRMADA_ID[@]}"; do
    case "$grupo" in
      "${prefixo}"*) ;;
      *) continue ;;
    esac
    id_falhado="${JOB_FALHA_CONFIRMADA_ID[$grupo]}"
    jname="${grupo#${prefixo}}"
    IFS=$'\x1f' read -r id_atual st_atual < <(jq -r --arg nome "$jname" '
      ([.[] | select(.name == $nome and ((.retried // false) == false))][0]) as $j
      | if $j == null then "\u001f" else [($j.id | tostring), ($j.status // "")] | join("\u001f") end
    ' <<<"$ativas_json")
    if [ -z "$id_atual" ] || [ "$id_atual" -le "$id_falhado" ]; then
      uniao["$grupo"]=1
    elif status_job_ativo "$st_atual"; then
      continue
    elif [ "$st_atual" != "success" ]; then
      uniao["$grupo"]=1
    fi
  done
  printf '%s' "${#uniao[@]}"
}

ultimo_id_visto() {
  local atual="${JOB_IDS_VISTOS[$1]:-}"
  printf '%s' "${atual##*,}"
}

total_ids_vistos() {
  local atual="${JOB_IDS_VISTOS[$1]:-}"
  if [ -z "$atual" ]; then
    printf '0'
    return 0
  fi
  local IFS=',' item n=0
  for item in $atual; do
    n=$((n + 1))
  done
  printf '%s' "$n"
}

# Atualiza o registro cumulativo em TODA listagem válida de jobs (qualquer status de pipeline).
registrar_listagem_jobs() {
  local jobs_json="$1"
  local linha jname jid jstatus jallow jretried grupo chave_id
  while IFS=$'\x1f' read -r jname jid jstatus jallow jretried; do
    [ -n "$jname" ] && [ -n "$jid" ] || continue
    grupo="${proj}|${pid}|${head}|${jname}"
    registrar_job_id_visto "$grupo" "$jid"
    chave_id="${grupo}|${jid}"
    if [ "$jretried" = "true" ]; then
      JOB_STATUS_VISTO["$chave_id"]="retried"
    else
      JOB_STATUS_VISTO["$chave_id"]="$jstatus"
    fi
    JOB_ALLOW_VISTO["$chave_id"]="$jallow"
  done < <(jq -r '.[] | [.name, (.id | tostring), .status, (.allow_failure | tostring), ((.retried // false) | tostring)] | join("\u001f")' <<<"$jobs_json")
}

# Conta jobs obrigatórios do escopo (proj, pid, head) cujo último ID conhecido ainda está ativo
# (em modo "retry", exige que o job tenha > 1 tentativa conhecida, sobrevivendo a perda de histórico).
contar_pendentes_cumulativos() {
  local modo="$1"
  local prefixo="${proj}|${pid}|${head}|"
  local grupo max_id chave_max st allow tot count=0
  for grupo in "${!JOB_IDS_VISTOS[@]}"; do
    case "$grupo" in
      "${prefixo}"*) ;;
      *) continue ;;
    esac
    max_id=$(ultimo_id_visto "$grupo")
    chave_max="${grupo}|${max_id}"
    allow="${JOB_ALLOW_VISTO[$chave_max]:-true}"
    [ "$allow" = "false" ] || continue
    st="${JOB_STATUS_VISTO[$chave_max]:-}"
    if status_job_ativo "$st"; then
      if [ "$modo" = "retry" ]; then
        tot=$(total_ids_vistos "$grupo")
        if [ "$tot" -gt 1 ]; then
          count=$((count + 1))
        fi
      else
        count=$((count + 1))
      fi
    fi
  done
  printf '%s' "$count"
}

# Conta jobs obrigatórios do escopo (proj, pid, head) cujo último ID conhecido está em estado inválido
# para aceite (ex.: resposta parcial omitiu um job obrigatório que estava failed).
contar_invalidos_cumulativos() {
  local prefixo="${proj}|${pid}|${head}|"
  local grupo max_id chave_max st allow count=0
  for grupo in "${!JOB_IDS_VISTOS[@]}"; do
    case "$grupo" in
      "${prefixo}"*) ;;
      *) continue ;;
    esac
    max_id=$(ultimo_id_visto "$grupo")
    chave_max="${grupo}|${max_id}"
    allow="${JOB_ALLOW_VISTO[$chave_max]:-true}"
    [ "$allow" = "false" ] || continue
    st="${JOB_STATUS_VISTO[$chave_max]:-}"
    if ! status_job_ativo "$st" && ! status_job_terminal_aceite "$st"; then
      count=$((count + 1))
    fi
  done
  printf '%s' "$count"
}

# Avalia tentativas ativas de jobs e emite sinais novos de falha obrigatória.
# Usa registro cumulativo de IDs para ordinal estável e deduplicação por job_id (S1/S2).
# Retorna:
#   0 = ok
#   1 = MR mudou durante revalidação ou retry ativo detectado (chamador descarta snapshot)
#   2 = falha ao revalidar MR ou na segunda consulta de jobs (detalhe em ULTIMO_ERRO_CTX / ULTIMO_ERRO_RAW)
avaliar_falhas_obrigatorias() {
  ULTIMO_ERRO_CTX=""
  ULTIMO_ERRO_RAW=""
  local ativas="$1"
  local candidatas=()
  local linha
  while IFS= read -r linha; do
    [ -z "$linha" ] && continue
    local jname jid jstatus jallow jretried jreason jurl
    IFS=$'\x1f' read -r jname jid jstatus jallow jretried jreason jurl <<<"$linha"

    [ "$jstatus" = "failed" ] || continue
    [ "$jallow" = "false" ] || continue
    [ "$jretried" = "false" ] || continue
    [ -n "$jreason" ] || continue
    job_na_lista_obrigatoria "$jname" || continue

    local grupo="${proj}|${pid}|${head}|${jname}"
    local max_id
    max_id=$(ultimo_id_visto "$grupo")
    if [ -n "$max_id" ] && [ "$max_id" != "$jid" ]; then
      continue
    fi
    local jtent
    jtent=$(tentativa_do_job "$grupo" "$jid")
    local chave_id="${grupo}|${jid}"
    if falha_transitoria "$jreason"; then
      if [ -z "${OBS_TRANSITORIAS_ID[$chave_id]+x}" ]; then
        OBS_TRANSITORIAS_ID["$chave_id"]=1
        printf '%s  observação: job %s (tentativa %s, id %s) falhou por motivo transitório (%s); não classificado como bloqueio definitivo\n' \
          "$(date +%H:%M:%S)" "$jname" "$jtent" "$jid" "$jreason"
      fi
      continue
    fi

    if [ -z "${SINAIS_EMITIDOS_ID[$chave_id]+x}" ]; then
      candidatas+=("$chave_id"$'\x1f'"$grupo"$'\x1f'"$jname"$'\x1f'"$jid"$'\x1f'"$jstatus"$'\x1f'"$jreason"$'\x1f'"$jurl")
    fi
  done < <(jq -r '.[] | [
    (.name // ""),
    (.id // 0 | tostring),
    (.status // ""),
    ((.allow_failure // false) | tostring),
    ((.retried // false) | tostring),
    (.failure_reason // ""),
    (.web_url // "")
  ] | join("\u001f")' <<<"$ativas")

  if [ "${#candidatas[@]}" -gt 0 ]; then
    local rc=0
    revalidar_mr "sinal" || rc=$?
    if [ "$rc" -eq 1 ]; then
      printf '%s  head, pipeline ou status mudou durante a leitura dos jobs; descartando sinais da leitura anterior\n' "$(date +%H:%M:%S)"
      return 1
    elif [ "$rc" -eq 2 ]; then
      ULTIMO_ERRO_CTX="revalidação da MR !$MR"
      ULTIMO_ERRO_RAW="$MR_RAW"
      return 2
    fi

    # Confirma que cada job candidato segue sendo a tentativa ativa (sem retry superando o ID).
    # Se esta segunda consulta falhar, conserva o erro HTTP real dela (JOBS_RAW), sem mascarar com MR_RAW.
    if ! ler_jobs_pipeline "$pid"; then
      ULTIMO_ERRO_CTX="confirmação de jobs da pipeline #$pid"
      ULTIMO_ERRO_RAW="$JOBS_RAW"
      return 2
    fi
    registrar_listagem_jobs "$JOBS_JSON"
    local ativas_conf
    ativas_conf=$(resumir_tentativas_ativas "$JOBS_JSON")

    local item chave_id grupo jname jid jtent jstatus jreason jurl jreason_conf retry_ativo=0 max_id st_max
    for item in "${candidatas[@]}"; do
      IFS=$'\x1f' read -r chave_id grupo jname jid jstatus jreason jurl <<<"$item"
      max_id=$(ultimo_id_visto "$grupo")
      if [ -n "$max_id" ] && [ "$max_id" != "$jid" ]; then
        st_max="${JOB_STATUS_VISTO[${grupo}|${max_id}]:-}"
        if status_job_ativo "$st_max"; then
          retry_ativo=1
        fi
        printf '%s  job %s (id %s) substituído por tentativa mais recente (id %s, status %s); descartando sinal obsoleto\n' \
          "$(date +%H:%M:%S)" "$jname" "$jid" "$max_id" "${st_max:-desconhecido}"
        continue
      fi
      jreason_conf=$(jq -r --arg nome "$jname" --argjson id "$jid" '
        [.[] | select(.name == $nome and .id == $id and .status == "failed" and (.allow_failure == false) and ((.retried // false) == false))][0].failure_reason // ""
      ' <<<"$ativas_conf" 2>/dev/null || true)
      if [ -z "$jreason_conf" ] || falha_transitoria "$jreason_conf"; then
        printf '%s  job %s (id %s) substituído, alterado ou reclassificado (%s) antes do envio; descartando sinal obsoleto\n' \
          "$(date +%H:%M:%S)" "$jname" "$jid" "${jreason_conf:-indeterminado}"
        continue
      fi
      jtent=$(tentativa_do_job "$grupo" "$jid")
      SINAIS_EMITIDOS_ID["$chave_id"]=1
      JOB_TENTATIVA_PERSISTIDA["$chave_id"]="$jtent"
      registrar_falha_confirmada_job "$grupo" "$jid"
      emitir_sinal "$jname" "$jid" "$jtent" "$jstatus" "$jreason_conf" "$jurl"
    done
    if [ "$retry_ativo" -eq 1 ]; then
      printf '%s  retry ativo detectado na confirmação; descartando desfecho terminal anterior\n' "$(date +%H:%M:%S)"
      return 1
    fi
  fi
  return 0
}

inicio=$(agora)
ultimo=""
falhas_leitura=0
declare -A JOB_IDS_VISTOS=()
declare -A JOB_STATUS_VISTO=()
declare -A JOB_ALLOW_VISTO=()
declare -A JOB_TENTATIVA_PERSISTIDA=()
declare -A JOB_FALHA_CONFIRMADA_ID=()
declare -A SINAIS_EMITIDOS_ID=()
declare -A OBS_TRANSITORIAS_ID=()

if [ -n "$ARQUIVO_SINAIS" ] && [ -s "$ARQUIVO_SINAIS" ]; then
  while IFS=$'\x1f' read -r s_proj s_pid s_sha s_job s_jid s_tent s_status s_allow; do
    [ -n "$s_job" ] && [ -n "$s_jid" ] || continue
    s_grupo="${s_proj}|${s_pid}|${s_sha}|${s_job}"
    s_chave_id="${s_grupo}|${s_jid}"
    registrar_job_id_visto "$s_grupo" "$s_jid"
    SINAIS_EMITIDOS_ID["$s_chave_id"]=1
    JOB_STATUS_VISTO["$s_chave_id"]="${s_status:-failed}"
    JOB_ALLOW_VISTO["$s_chave_id"]="${s_allow:-false}"
    if [ -n "$s_tent" ] && [ "$s_tent" -gt 0 ] 2>/dev/null; then
      JOB_TENTATIVA_PERSISTIDA["$s_chave_id"]="$s_tent"
    fi
    if [ "${s_allow:-false}" != "true" ]; then
      registrar_falha_confirmada_job "$s_grupo" "$s_jid"
    fi
  done < <(jq -Rr 'fromjson? | select(type == "object" and .tipo == "falha-job-obrigatorio" and (.job_id | type == "number")) | [(.projeto // ""), (.pipeline_id // "" | tostring), (.sha // ""), (.job // ""), (.job_id | tostring), ((.tentativa // 0) | tostring), (.status // "failed"), ((if has("allow_failure") then .allow_failure else false end) | tostring)] | join("\u001f")' "$ARQUIVO_SINAIS" 2>/dev/null || true)
fi

while :; do
  if ler_mr; then
    extrair_mr "$MR_JSON" ""

    if [ -z "$pid" ] || [ "$psha" != "$head" ]; then
      falhas_leitura=0
      estado="aguardando: head ${head:0:8}, head_pipeline ainda ${pid:-nenhuma} (${psha:0:8})"
      if [ "$estado" != "$ultimo" ]; then
        printf '%s  %s\n' "$(date +%H:%M:%S)" "$estado"
        ultimo="$estado"
      fi
    elif [ -z "$psource" ]; then
      registrar_falha_leitura "origem da pipeline #$pid ausente" "$MR_RAW"
    elif [ "$psource" = "external" ] || [ "$psource" = "external_pull_request_event" ]; then
      falhas_leitura=0
      estado="aguardando: pipeline $pid do head ${head:0:8} tem origem externa ($psource)"
      if [ "$estado" != "$ultimo" ]; then
        printf '%s  %s\n' "$(date +%H:%M:%S)" "$estado"
        ultimo="$estado"
      fi
    elif [ "$psource" != "merge_request_event" ]; then
      falhas_leitura=0
      estado="aguardando: pipeline $pid do head ${head:0:8} tem origem $psource (esperado merge_request_event)"
      if [ "$estado" != "$ultimo" ]; then
        printf '%s  %s\n' "$(date +%H:%M:%S)" "$estado"
        ultimo="$estado"
      fi
    else
      estado="pipeline $pid do head ${head:0:8}: $pstatus"
      if [ "$estado" != "$ultimo" ]; then
        printf '%s  %s\n' "$(date +%H:%M:%S)" "$estado"
        ultimo="$estado"
      fi

      if ! ler_jobs_pipeline "$pid"; then
        registrar_falha_leitura "leitura de jobs da pipeline #$pid" "$JOBS_RAW"
      else
        registrar_listagem_jobs "$JOBS_JSON"
        ativas=$(resumir_tentativas_ativas "$JOBS_JSON")

        case "$pstatus" in
          success)
            obrig_pendentes=$(contar_pendentes_cumulativos "todos")
            obrig_inconsistentes=$(contar_jobs_inconsistentes_aceite "$ativas")
            if [ "$obrig_pendentes" -gt 0 ]; then
              falhas_leitura=0
              estado="pipeline $pid do head ${head:0:8}: aguardando $obrig_pendentes job(s) obrigatório(s) finalizar(em)"
              if [ "$estado" != "$ultimo" ]; then
                printf '%s  %s\n' "$(date +%H:%M:%S)" "$estado"
                ultimo="$estado"
              fi
            elif [ "$obrig_inconsistentes" -gt 0 ]; then
              registrar_falha_leitura "inconsistência: pipeline #$pid marcada success com $obrig_inconsistentes job(s) obrigatório(s) falhado(s)/não resolvido(s)" "pipeline success com job obrigatório inválido, falhado ou sem resolução confirmada"
            else
              cq_job=$(jq -c '[.[] | select(.name == "check-quality" and (.retried // false) == false)][0] // {}' <<<"$ativas")
              cq=$(jq -r '.status // "ausente"' <<<"$cq_job")
              cq_id=$(jq -r '.id // ""' <<<"$cq_job")

              if [ "$cq" = "success" ] && [ -n "$cq_id" ]; then
                trace_raw=""
                if ! trace_raw=$("${GLAB[@]}" api "projects/:id/jobs/${cq_id}/trace" 2>&1); then
                  registrar_falha_leitura "leitura do trace de check-quality #$cq_id" "$trace_raw"
                elif [[ ! "$trace_raw" =~ [^[:space:]] ]]; then
                  registrar_falha_leitura "trace de check-quality #$cq_id vazio" "trace vazio"
                elif [[ "$trace_raw" == "{"* ]] && jq -e 'type == "object" and (has("message") or has("error"))' <<<"$trace_raw" >/dev/null 2>&1; then
                  registrar_falha_leitura "erro ao ler trace de check-quality #$cq_id" "$trace_raw"
                elif [[ "$trace_raw" != *"Nenhuma mudança detectada"* ]] && [[ "$trace_raw" != *"Job succeeded"* ]]; then
                  registrar_falha_leitura "trace de check-quality #$cq_id incompleto (sem conclusão Job succeeded)" "$trace_raw"
                elif [[ "$trace_raw" != *"Nenhuma mudança detectada"* ]] && ! trace_tem_evidencia_analise "$trace_raw"; then
                  registrar_falha_leitura "trace de check-quality #$cq_id sem evidência de análise além do rodapé do runner" "$trace_raw"
                else
                  rc_rev=0
                  revalidar_mr "aceite" || rc_rev=$?
                  if [ "$rc_rev" -eq 2 ]; then
                    registrar_falha_leitura "revalidação da MR !$MR antes do aceite" "$MR_RAW"
                  elif [ "$rc_rev" -eq 1 ]; then
                    falhas_leitura=0
                    printf '%s  head ou pipeline mudou durante a leitura; descartando aceite da leitura anterior\n' "$(date +%H:%M:%S)"
                  elif ! ler_jobs_pipeline "$pid"; then
                    registrar_falha_leitura "confirmação de jobs da pipeline #$pid antes do aceite" "$JOBS_RAW"
                  else
                    registrar_listagem_jobs "$JOBS_JSON"
                    ativas_aceite=$(resumir_tentativas_ativas "$JOBS_JSON")
                    obrig_pend_conf=$(contar_pendentes_cumulativos "todos")
                    obrig_incons_conf=$(contar_jobs_inconsistentes_aceite "$ativas_aceite")
                    cq_max_id=$(ultimo_id_visto "${proj}|${pid}|${head}|check-quality")
                    if [ "$obrig_pend_conf" -gt 0 ] || [ "$obrig_incons_conf" -gt 0 ] || [ "$cq_max_id" != "$cq_id" ] || ! jq -e --argjson id "$cq_id" 'any(.[]; .name == "check-quality" and .id == $id and .status == "success" and ((.retried // false) == false))' <<<"$ativas_aceite" >/dev/null 2>&1; then
                      if [ "$obrig_incons_conf" -gt 0 ]; then
                        registrar_falha_leitura "inconsistência na confirmação de aceite da pipeline #$pid: $obrig_incons_conf job(s) obrigatório(s) falhado(s)/não resolvido(s)" "confirmação de aceite omitiu resolução de falha obrigatória"
                      else
                        falhas_leitura=0
                        printf '%s  tentativa ativa de check-quality ou jobs obrigatórios mudaram após leitura do trace; descartando aceite anterior\n' "$(date +%H:%M:%S)"
                      fi
                    else
                      falhas_leitura=0
                      printf 'pipeline %s sha %s status %s check-quality %s %s\n' "$pid" "$head" "$pstatus" "$cq" "$purl"
                      if [[ "$trace_raw" == *"Nenhuma mudança detectada"* ]]; then
                        printf 'check-quality sem análise: "Nenhuma mudança detectada" (nenhum target tocado)\n'
                        exit 4
                      fi
                      exit 0
                    fi
                  fi
                fi
              else
                rc_rev=0
                revalidar_mr "terminal" || rc_rev=$?
                if [ "$rc_rev" -eq 2 ]; then
                  registrar_falha_leitura "revalidação da MR !$MR" "$MR_RAW"
                elif [ "$rc_rev" -eq 1 ]; then
                  falhas_leitura=0
                  printf '%s  head ou pipeline mudou durante a leitura; continuando observação\n' "$(date +%H:%M:%S)"
                else
                  falhas_leitura=0
                  printf 'pipeline %s sha %s status %s check-quality %s %s\n' "$pid" "$head" "$pstatus" "$cq" "$purl"
                  exit 1
                fi
              fi
            fi
            ;;
          failed|canceled|skipped|manual)
            rc_ev=0
            avaliar_falhas_obrigatorias "$ativas" || rc_ev=$?
            if [ "$rc_ev" -eq 2 ]; then
              registrar_falha_leitura "${ULTIMO_ERRO_CTX:-revalidação da MR !$MR}" "${ULTIMO_ERRO_RAW:-$MR_RAW}"
            elif [ "$rc_ev" -eq 1 ]; then
              falhas_leitura=0
            else
              retry_ativo_ini=$(contar_pendentes_cumulativos "retry")
              if [ "$retry_ativo_ini" -gt 0 ]; then
                falhas_leitura=0
                estado="pipeline $pid do head ${head:0:8}: aguardando $retry_ativo_ini retry(s) obrigatório(s) em execução"
                if [ "$estado" != "$ultimo" ]; then
                  printf '%s  %s\n' "$(date +%H:%M:%S)" "$estado"
                  ultimo="$estado"
                fi
              else
                rc_rev=0
                revalidar_mr "terminal" || rc_rev=$?
                if [ "$rc_rev" -eq 2 ]; then
                  registrar_falha_leitura "revalidação da MR !$MR" "$MR_RAW"
                elif [ "$rc_rev" -eq 1 ]; then
                  falhas_leitura=0
                  printf '%s  head ou pipeline mudou durante a leitura; continuando observação\n' "$(date +%H:%M:%S)"
                else
                  falhas_leitura=0
                  cq=$(jq -r '([.[] | select(.name == "check-quality")][0].status) // "ausente"' <<<"$ativas")
                  printf 'pipeline %s sha %s status %s check-quality %s %s\n' "$pid" "$head" "$pstatus" "$cq" "$purl"
                  exit 1
                fi
              fi
            fi
            ;;
          *)
            # Pipeline ainda em execução (running, pending, created, preparing, waiting_for_resource, scheduled)
            rc_ev=0
            avaliar_falhas_obrigatorias "$ativas" || rc_ev=$?
            if [ "$rc_ev" -eq 2 ]; then
              registrar_falha_leitura "${ULTIMO_ERRO_CTX:-revalidação da MR !$MR durante observação}" "${ULTIMO_ERRO_RAW:-$MR_RAW}"
            else
              falhas_leitura=0
            fi
            ;;
        esac
      fi
    fi
  else
    registrar_falha_leitura "leitura da MR !$MR" "$MR_RAW"
  fi

  if [ $(( $(agora) - inicio )) -ge "$LIMITE" ]; then
    printf 'limite de %ss atingido; último estado: %s\n' "$LIMITE" "${ultimo:-nenhum}"
    exit 3
  fi
  sleep "$INTERVALO"
done
