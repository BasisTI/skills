#!/usr/bin/env bash
# Testa esperar-pipeline-mr.sh com um `glab` falso no PATH (nada toca o GitLab).
# Uso: bash tests/esperar-pipeline-mr.test.sh   (também: zsh -c 'bash tests/esperar-pipeline-mr.test.sh')
#
# Fixtures em $FAKE. Para cada tipo de chamada (mr, jobs, trace) o glab falso
# conta as invocações: a n-ésima usa `<tipo>.<n>.json` (ou `.txt` no trace),
# ou `<tipo>.<id>.<n>` / `<tipo>.<id>`, com fallback para `<tipo>.json`/`.txt`.
# Se existir `<tipo>.erro` (ou `<tipo>.<n>.erro`), devolve o conteúdo e sai 1.
set -euo pipefail

AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="$AQUI/../esperar-pipeline-mr.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/esperar-pipeline-mr.XXXXXX")"
trap 'rm -rf "$TMP" 2>/dev/null || true' EXIT
mkdir -p "$TMP/bin" "$TMP/f"

cat > "$TMP/bin/glab" <<'FAKE'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >> "$FAKE/chamadas.txt"

tipo=""
chave=""
case "$*" in
  "mr view "*)
    tipo="mr"
    ;;
  "api "*"/pipelines/"*"/jobs"*)
    tipo="jobs"
    chave=$(sed -E 's#.*pipelines/([0-9]+)/jobs.*#\1#' <<<"$*")
    ;;
  "api "*"/jobs/"*"/trace"*)
    tipo="trace"
    chave=$(sed -E 's#.*jobs/([0-9]+)/trace.*#\1#' <<<"$*")
    ;;
  *)
    echo "glab falso: chamada inesperada: $*" >&2
    exit 99
    ;;
esac

n=$(( $(cat "$FAKE/n.$tipo" 2>/dev/null || echo 0) + 1 ))
echo "$n" > "$FAKE/n.$tipo"

for e in "$FAKE/$tipo.$chave.$n.erro" "$FAKE/$tipo.$n.erro" "$FAKE/$tipo.$chave.erro" "$FAKE/$tipo.erro"; do
  if [ -n "$chave" ] || [[ "$e" != *".$chave."* ]]; then
    if [ -e "$e" ]; then
      cat "$e"
      exit 1
    fi
  fi
done

ext="json"
[ "$tipo" = "trace" ] && ext="txt"

for f in \
  "$FAKE/$tipo.$chave.$n.$ext" \
  "$FAKE/$tipo.$n.$ext" \
  "$FAKE/$tipo.$chave.$ext" \
  "$FAKE/$tipo.$ext"; do
  if [ -n "$chave" ] || [[ "$f" != *".$chave."* ]]; then
    if [ -e "$f" ]; then
      cat "$f"
      exit 0
    fi
  fi
done

echo "glab falso: sem fixture para $tipo (n=$n chave=$chave)" >&2
exit 1
FAKE
chmod +x "$TMP/bin/glab"

falhas=0
limpa() {
  find "$TMP/f" -mindepth 1 -maxdepth 1 -exec rm -rf {} +
  : > "$TMP/f/chamadas.txt"
}

caso() { # nome saida_esperada trecho_saida [args...]
  local nome="$1" esperado="$2" trecho="$3"; shift 3
  local codigo=0
  find "$TMP/f" -name 'n.*' -exec rm -f {} +
  : > "$TMP/f/chamadas.txt"
  PATH="$TMP/bin:$PATH" FAKE="$TMP/f" INTERVALO="${INT:-1}" MAX_FALHAS_LEITURA="${MAXF:-3}" \
    bash "$SCRIPT" "$@" >"$TMP/saida" 2>&1 || codigo=$?
  if [ "$codigo" = "$esperado" ] && grep -qF -- "$trecho" "$TMP/saida"; then
    echo "ok   $nome (saída $codigo)"
  else
    echo "FALHA $nome: saída $codigo (esperado $esperado), faltou \"$trecho\""
    cat "$TMP/saida"
    falhas=$((falhas + 1))
  fi
}

verifica() { # nome condicao_desc
  local nome="$1"; shift
  if "$@"; then
    echo "ok   $nome"
  else
    echo "FALHA $nome"
    cat "$TMP/saida"
    falhas=$((falhas + 1))
  fi
}

# mr_json <sha> <pid> <psha> <pstatus> [psource] [arquivo] [project_id] [ref_full]
mr_json() {
  local sha="$1" pid="$2" psha="$3" pstatus="$4" psource="${5:-merge_request_event}" arq="${6:-mr.json}" proj_id="${7:-42}" ref_full="${8:-grupo/app!10}"
  local pipe="null"
  if [ -n "$pid" ]; then
    local src_json="null"
    [ -n "$psource" ] && [ "$psource" != "NULL" ] && src_json="\"$psource\""
    pipe=$(printf '{"id":%s,"sha":"%s","status":"%s","source":%s,"web_url":"https://gitlab.example/grupo/app/-/pipelines/%s"}' \
      "$pid" "$psha" "$pstatus" "$src_json" "$pid")
  fi
  printf '{"iid":10,"project_id":%s,"references":{"full":"%s"},"sha":"%s","head_pipeline":%s,"web_url":"https://gitlab.example/grupo/app/-/merge_requests/10","description":"ok"}\n' \
    "$proj_id" "$ref_full" "$sha" "$pipe" > "$TMP/f/$arq"
}

# job_obj <id> <name> <status> [allow_failure] [failure_reason] [retried]
job_obj() {
  local id="$1" name="$2" status="$3" allow="${4:-false}" reason="${5:-}" retried="${6:-false}"
  local rjson="null"
  [ -n "$reason" ] && rjson="\"$reason\""
  printf '{"id":%s,"name":"%s","status":"%s","allow_failure":%s,"failure_reason":%s,"retried":%s,"web_url":"https://gitlab.example/grupo/app/-/jobs/%s"}' \
    "$id" "$name" "$status" "$allow" "$rjson" "$retried" "$id"
}

trace_ok() {
  printf 'Running with gitlab-runner\n🎯 Targets para quality check: [app]\n🔍 [Quality] Verificando: app\n✅ [Quality] OK: app\nJob succeeded\n' > "$TMP/f/${1:-trace.txt}"
}

SHA_A="aaaaaaaa11111111aaaaaaaa11111111aaaaaaaa"
SHA_B="bbbbbbbb22222222bbbbbbbb22222222bbbbbbbb"

# 1. Compatibilidade: chamada posicional simples, pipeline verde + check-quality efetivo -> saída 0
limpa
mr_json "$SHA_A" 100 "$SHA_A" success
printf '[%s]\n' "$(job_obj 501 check-quality success)" > "$TMP/f/jobs.json"
trace_ok
caso compat-verde 0 "pipeline 100 sha $SHA_A status success check-quality success https://gitlab.example/grupo/app/-/pipelines/100" 10
verifica compat-sem-sinal bash -c '! grep -q "^SINAL_FALHA_OBRIGATORIA " "'"$TMP/saida"'"'
verifica compat-usa-include-retried grep -q "include_retried=true" "$TMP/f/chamadas.txt"
verifica compat-usa-paginate grep -q -- "--paginate" "$TMP/f/chamadas.txt"

# 2. Sinal antecipado durante execução + deduplicação + continua observando demais resultados + arquivo NDJSON
limpa
SINAIS="$TMP/f/sinais.ndjson"
# Leituras 1..4: pipeline running (revalidações inclusas); leitura 5+: pipeline failed
mr_json "$SHA_A" 200 "$SHA_A" running merge_request_event mr.1.json
mr_json "$SHA_A" 200 "$SHA_A" running merge_request_event mr.2.json
mr_json "$SHA_A" 200 "$SHA_A" running merge_request_event mr.3.json
mr_json "$SHA_A" 200 "$SHA_A" running merge_request_event mr.4.json
mr_json "$SHA_A" 200 "$SHA_A" running merge_request_event mr.5.json
mr_json "$SHA_A" 200 "$SHA_A" failed  merge_request_event mr.json
# Jobs: leituras 1..3 check-quality falhou e build-extra rodando (inclui confirmação); depois build-extra também falha
printf '[%s,%s]\n' "$(job_obj 601 check-quality failed false script_failure)" "$(job_obj 602 build-extra running false)" > "$TMP/f/jobs.1.json"
printf '[%s,%s]\n' "$(job_obj 601 check-quality failed false script_failure)" "$(job_obj 602 build-extra running false)" > "$TMP/f/jobs.2.json"
printf '[%s,%s]\n' "$(job_obj 601 check-quality failed false script_failure)" "$(job_obj 602 build-extra running false)" > "$TMP/f/jobs.3.json"
printf '[%s,%s]\n' "$(job_obj 601 check-quality failed false script_failure)" "$(job_obj 602 build-extra failed false script_failure)" > "$TMP/f/jobs.json"
caso sinal-antecipado-e-dedup 1 "pipeline 200 sha $SHA_A status failed check-quality failed" --sinais "$SINAIS" 10
verifica sinal-antecipado-duas-linhas-ndjson bash -c '[ "$(wc -l < "'"$SINAIS"'")" -eq 2 ]'
verifica sinal-antecipado-primeiro-running bash -c 'jq -e '\''select(.job=="check-quality") | .diagnostico_antecipado == true and .aceite == false and .pipeline_status == "running" and .tentativa == 1 and .sha == "'"$SHA_A"'" and .projeto == "grupo/app"'\'' "'"$SINAIS"'" >/dev/null'
verifica sinal-antecipado-segundo-job bash -c 'jq -e '\''select(.job=="build-extra") | .job_id == 602 and .tentativa == 1'\'' "'"$SINAIS"'" >/dev/null'
verifica sinal-antecipado-stdout-dedup bash -c '[ "$(grep -c "^SINAL_FALHA_OBRIGATORIA " "'"$TMP/saida"'")" -eq 2 ]'

# 3. Fluxo com correção do executor: falha em SHA_A emite sinal durante execução, executor faz push de SHA_B -> aceita SHA_B
limpa
SINAIS="$TMP/f/sinais-correcao.ndjson"
mr_json "$SHA_A" 300 "$SHA_A" running merge_request_event mr.1.json
mr_json "$SHA_A" 300 "$SHA_A" running merge_request_event mr.2.json  # revalidação do sinal em SHA_A
mr_json "$SHA_B" 300 "$SHA_A" running merge_request_event mr.3.json  # push feito; head_pipeline ainda na 300 (SHA_A)
mr_json "$SHA_B" 301 "$SHA_B" running merge_request_event mr.4.json  # nova pipeline 301 rodando
mr_json "$SHA_B" 301 "$SHA_B" success merge_request_event mr.json    # nova pipeline 301 verde + revalidação
printf '[%s,%s]\n' "$(job_obj 701 check-quality failed false script_failure)" "$(job_obj 702 outro running false)" > "$TMP/f/jobs.300.json"
printf '[%s]\n' "$(job_obj 710 check-quality running false)" > "$TMP/f/jobs.301.1.json"
printf '[%s]\n' "$(job_obj 710 check-quality success false)" > "$TMP/f/jobs.301.json"
trace_ok trace.710.txt
caso correcao-novo-sha 0 "pipeline 301 sha $SHA_B status success check-quality success" --sinais "$SINAIS" 10
verifica correcao-sinal-sha-a bash -c 'jq -e '\''.sha == "'"$SHA_A"'" and .pipeline_id == 300 and .job == "check-quality"'\'' "'"$SINAIS"'" >/dev/null'
verifica correcao-apenas-um-sinal bash -c '[ "$(wc -l < "'"$SINAIS"'")" -eq 1 ]'

# 4. Falha transitória e job opcional NÃO geram sinal de falha obrigatória
limpa
SINAIS="$TMP/f/sinais-nao-bloqueio.ndjson"
mr_json "$SHA_A" 400 "$SHA_A" running merge_request_event mr.1.json
mr_json "$SHA_A" 400 "$SHA_A" running merge_request_event mr.2.json
mr_json "$SHA_A" 400 "$SHA_A" success merge_request_event mr.json
printf '[%s,%s,%s]\n' \
  "$(job_obj 801 check-quality failed false runner_system_failure)" \
  "$(job_obj 802 lint-opcional failed true script_failure)" \
  "$(job_obj 803 check-extra failed false stuck_or_timeout_failure)" > "$TMP/f/jobs.1.json"
printf '[%s,%s,%s]\n' \
  "$(job_obj 801 check-quality failed false unknown_failure)" \
  "$(job_obj 802 lint-opcional failed true script_failure)" \
  "$(job_obj 803 check-extra failed false api_failure)" > "$TMP/f/jobs.2.json"
printf '[%s,%s,%s,%s,%s]\n' \
  "$(job_obj 801 check-quality failed false runner_system_failure true)" \
  "$(job_obj 804 check-quality success false)" \
  "$(job_obj 803 check-extra failed false api_failure true)" \
  "$(job_obj 805 check-extra success false)" \
  "$(job_obj 802 lint-opcional failed true script_failure)" > "$TMP/f/jobs.json"
trace_ok trace.804.txt
caso transitoria-e-opcional 0 "pipeline 400 sha $SHA_A status success check-quality success" --sinais "$SINAIS" 10
verifica transitoria-sem-sinal bash -c '[ ! -s "'"$SINAIS"'" ]'
verifica transitoria-log-obs grep -q "motivo transitório (runner_system_failure)" "$TMP/saida"

# 5. Retry: tentativa substituída não emite sinal; nova tentativa falhando emite com tentativa=2
limpa
SINAIS="$TMP/f/sinais-retry.ndjson"
# 5a: tentativa 1 falhou mas tentativa 2 já existe (running -> success): zero sinais, sai 0
mr_json "$SHA_A" 500 "$SHA_A" running merge_request_event mr.1.json
mr_json "$SHA_A" 500 "$SHA_A" success merge_request_event mr.json
printf '[%s,%s]\n' \
  "$(job_obj 901 check-quality failed false script_failure true)" \
  "$(job_obj 902 check-quality running false)" > "$TMP/f/jobs.1.json"
printf '[%s,%s]\n' \
  "$(job_obj 901 check-quality failed false script_failure true)" \
  "$(job_obj 902 check-quality success false)" > "$TMP/f/jobs.json"
trace_ok trace.902.txt
caso retry-substituida-verde 0 "pipeline 500 sha $SHA_A status success check-quality success" --sinais "$SINAIS" 10
verifica retry-substituida-sem-sinal bash -c '[ ! -s "'"$SINAIS"'" ]'

# 5b: tentativa 1 falha -> sinal (tentativa 1); tentativa 2 criada e falha -> sinal (tentativa 2)
limpa
SINAIS="$TMP/f/sinais-retry2.ndjson"
mr_json "$SHA_A" 501 "$SHA_A" running merge_request_event mr.1.json
mr_json "$SHA_A" 501 "$SHA_A" running merge_request_event mr.2.json # revalidação t1
mr_json "$SHA_A" 501 "$SHA_A" running merge_request_event mr.3.json
mr_json "$SHA_A" 501 "$SHA_A" failed  merge_request_event mr.json
printf '[%s]\n' "$(job_obj 911 check-quality failed false script_failure false)" > "$TMP/f/jobs.1.json"
printf '[%s]\n' "$(job_obj 911 check-quality failed false script_failure false)" > "$TMP/f/jobs.2.json"
printf '[%s,%s]\n' \
  "$(job_obj 911 check-quality failed false script_failure true)" \
  "$(job_obj 912 check-quality running false)" > "$TMP/f/jobs.3.json"
printf '[%s,%s]\n' \
  "$(job_obj 911 check-quality failed false script_failure true)" \
  "$(job_obj 912 check-quality failed false script_failure false)" > "$TMP/f/jobs.json"
caso retry-duas-tentativas-falham 1 "pipeline 501 sha $SHA_A status failed check-quality failed" --sinais "$SINAIS" 10
verifica retry-dois-sinais bash -c '[ "$(wc -l < "'"$SINAIS"'")" -eq 2 ]'
verifica retry-tentativa-1 bash -c 'jq -e '\''select(.job_id == 911) | .tentativa == 1'\'' "'"$SINAIS"'" >/dev/null'
verifica retry-tentativa-2 bash -c 'jq -e '\''select(.job_id == 912) | .tentativa == 2'\'' "'"$SINAIS"'" >/dev/null'

# 6. SHA anterior: head_pipeline de SHA antigo (verde ou vermelho) nunca aceita nem emite sinal
limpa
SINAIS="$TMP/f/sinais-sha-antigo.ndjson"
mr_json "$SHA_B" 600 "$SHA_A" success
caso sha-anterior-verde 3 "limite de 2s atingido" --sinais "$SINAIS" 10 2
verifica sha-anterior-sem-sinal bash -c '[ ! -s "'"$SINAIS"'" ]'

limpa
mr_json "$SHA_B" 601 "$SHA_A" failed
caso sha-anterior-vermelho 3 "limite de 2s atingido" 10 2

# 7. Mudança durante a leitura (TOCTOU):
# 7a: MR muda de SHA_A (success) para SHA_B durante a leitura do trace -> descarta aceite de SHA_A!
limpa
mr_json "$SHA_A" 700 "$SHA_A" success merge_request_event mr.1.json # leitura inicial: SHA_A success
mr_json "$SHA_B" 701 "$SHA_B" running merge_request_event mr.2.json # revalidação: já virou SHA_B!
mr_json "$SHA_B" 701 "$SHA_B" success merge_request_event mr.json   # SHA_B termina success
printf '[%s]\n' "$(job_obj 1001 check-quality success)" > "$TMP/f/jobs.700.json"
printf '[%s]\n' "$(job_obj 1002 check-quality success)" > "$TMP/f/jobs.701.json"
trace_ok trace.1001.txt
trace_ok trace.1002.txt
caso mudanca-durante-aceite 0 "pipeline 701 sha $SHA_B status success check-quality success" 10
verifica mudanca-durante-aceite-log grep -q "head ou pipeline mudou durante a leitura; descartando aceite" "$TMP/saida"

# 7b: MR muda de SHA_A (running com falha) para SHA_B antes de emitir sinal -> descarta sinal de SHA_A!
limpa
SINAIS="$TMP/f/sinais-toctou.ndjson"
mr_json "$SHA_A" 710 "$SHA_A" running merge_request_event mr.1.json # leitura inicial SHA_A
mr_json "$SHA_B" 711 "$SHA_B" success merge_request_event mr.2.json # revalidação antes do sinal: virou SHA_B!
mr_json "$SHA_B" 711 "$SHA_B" success merge_request_event mr.json
printf '[%s]\n' "$(job_obj 1011 check-quality failed false script_failure)" > "$TMP/f/jobs.710.json"
printf '[%s]\n' "$(job_obj 1012 check-quality success)" > "$TMP/f/jobs.711.json"
trace_ok trace.1012.txt
caso mudanca-durante-sinal 0 "pipeline 711 sha $SHA_B status success check-quality success" --sinais "$SINAIS" 10
verifica mudanca-durante-sinal-descartado bash -c '[ ! -s "'"$SINAIS"'" ]'

# 8. Paginação: múltiplas páginas JSON concatenadas; check-quality na página 2
limpa
SINAIS="$TMP/f/sinais-pag.ndjson"
mr_json "$SHA_A" 800 "$SHA_A" running merge_request_event mr.1.json
mr_json "$SHA_A" 800 "$SHA_A" running merge_request_event mr.2.json
mr_json "$SHA_A" 800 "$SHA_A" success merge_request_event mr.json
# Página 1 com outro job; página 2 com job obrigatório falhado na 1ª leitura (+ confirmação), depois verde
printf '[%s]\n[%s]\n' "$(job_obj 1101 build-a running)" "$(job_obj 1102 check-quality failed false script_failure)" > "$TMP/f/jobs.1.json"
cp "$TMP/f/jobs.1.json" "$TMP/f/jobs.2.json"
printf '[%s]\n[%s,%s]\n' "$(job_obj 1101 build-a success)" "$(job_obj 1102 check-quality failed false script_failure true)" "$(job_obj 1103 check-quality success)" > "$TMP/f/jobs.json"
trace_ok trace.1103.txt
caso paginacao 0 "pipeline 800 sha $SHA_A status success check-quality success" --sinais "$SINAIS" 10
verifica paginacao-sinal-pagina-2 bash -c 'jq -e '\''.job == "check-quality" and .job_id == 1102 and .tentativa == 1'\'' "'"$SINAIS"'" >/dev/null'

# 9. Pipeline externa (source=external e source=push) nunca aceita; source ausente falha fechado (5)
limpa
mr_json "$SHA_A" 900 "$SHA_A" success external
caso pipeline-externa 3 "origem externa (external)" 10 2
limpa
mr_json "$SHA_A" 901 "$SHA_A" success push
caso pipeline-push 3 "origem push (esperado merge_request_event)" 10 2
limpa
mr_json "$SHA_A" 902 "$SHA_A" success NULL
caso pipeline-sem-origem 5 "origem da pipeline #902 ausente" 10 10

# 10. Falha de API / leitura de evidência inconclusiva (falha fechada -> nunca sai 0!)
# 10a: trace falha -> inconclusivo (saída 5)
limpa
mr_json "$SHA_A" 1000 "$SHA_A" success
printf '[%s]\n' "$(job_obj 1201 check-quality success)" > "$TMP/f/jobs.json"
printf 'HTTP 500 Internal Server Error\n' > "$TMP/f/trace.erro"
caso trace-erro-api 5 "leitura do trace de check-quality #1201" 10 10

# 10b: trace vazio -> inconclusivo (saída 5)
limpa
mr_json "$SHA_A" 1001 "$SHA_A" success
printf '[%s]\n' "$(job_obj 1201 check-quality success)" > "$TMP/f/jobs.json"
: > "$TMP/f/trace.txt"
caso trace-vazio 5 "trace de check-quality #1201 vazio" 10 10

# 10c: erro transitório na API de jobs recupera na 2ª tentativa
limpa
mr_json "$SHA_A" 1002 "$SHA_A" success
printf 'HTTP 502 Bad Gateway\n' > "$TMP/f/jobs.1.erro"
printf '[%s]\n' "$(job_obj 1202 check-quality success)" > "$TMP/f/jobs.json"
trace_ok trace.1202.txt
caso jobs-erro-transitorio-recupera 0 "pipeline 1002 sha $SHA_A status success check-quality success" 10

# 10d: erro permanente HTTP 404 na MR sai 5 na 1ª tentativa
limpa
printf 'glab: 404 Not Found (HTTP 404)\n' > "$TMP/f/mr.erro"
caso mr-erro-permanente 5 "erro permanente" 10 600
verifica mr-erro-permanente-uma-leitura bash -c '[ "$(wc -l < "'"$TMP/f/chamadas.txt"'")" -eq 1 ]'

# 10e: pipeline success com job obrigatório falhado (inconsistência) -> falha fechada (5)
limpa
mr_json "$SHA_A" 1003 "$SHA_A" success
printf '[%s,%s]\n' "$(job_obj 1210 check-quality success)" "$(job_obj 1211 validate-pipeline-config failed false script_failure)" > "$TMP/f/jobs.json"
trace_ok trace.1210.txt
caso inconsistencia-success-com-job-falhado 5 "inconsistência" 10 10

# 10f: jobs retorna objeto JSON de erro com exit 0 -> falha fechada (5)
limpa
mr_json "$SHA_A" 1004 "$SHA_A" success
printf '{"message":"500 Internal Server Error"}\n' > "$TMP/f/jobs.json"
caso jobs-objeto-erro-json 5 "leitura de jobs da pipeline #1004" 10 10

# 10g: trace retorna objeto JSON de erro com exit 0 -> falha fechada (5)
limpa
mr_json "$SHA_A" 1005 "$SHA_A" success
printf '[%s]\n' "$(job_obj 1220 check-quality success)" > "$TMP/f/jobs.json"
printf '{"message":"404 Not found"}\n' > "$TMP/f/trace.1220.txt"
caso trace-objeto-erro-json 5 "erro ao ler trace de check-quality #1220" 10 10

# 10h: tentativa mais recente de check-quality (skipped) prevalece sobre tentativa antiga (success)
limpa
mr_json "$SHA_A" 1006 "$SHA_A" success
printf '[%s,%s]\n' "$(job_obj 1230 check-quality success false "" true)" "$(job_obj 1231 check-quality skipped false)" > "$TMP/f/jobs.json"
caso check-quality-mais-recente-skipped 1 "pipeline 1006 sha $SHA_A status success check-quality skipped" 10

# 10i: consumo concorrente ao vivo durante execução (via espera-arquivo.sh) antes de a pipeline terminar
limpa
SINAIS_VIVO="$TMP/f/sinais-vivo.ndjson"
mr_json "$SHA_A" 1050 "$SHA_A" running
printf '[%s,%s]\n' "$(job_obj 1250 check-quality failed false script_failure)" "$(job_obj 1251 outro running false)" > "$TMP/f/jobs.json"
PATH="$TMP/bin:$PATH" FAKE="$TMP/f" INTERVALO=1 MAX_FALHAS_LEITURA=3 \
  bash "$SCRIPT" --sinais "$SINAIS_VIVO" 10 15 >"$TMP/saida" 2>&1 &
WAIT_PID=$!
if INTERVALO=1 bash "$AQUI/../espera-arquivo.sh" "$SINAIS_VIVO" --padrao '"tipo":"falha-job-obrigatorio"' --limite-s 5 >/dev/null 2>&1; then
  if kill -0 "$WAIT_PID" 2>/dev/null; then
    echo "ok   consumo-ao-vivo-durante-execucao"
  else
    echo "FALHA consumo-ao-vivo-durante-execucao: processo já havia saído antes da entrega"
    falhas=$((falhas + 1))
  fi
else
  echo "FALHA consumo-ao-vivo-durante-execucao: sinal não chegou a tempo"
  cat "$TMP/saida"
  falhas=$((falhas + 1))
fi
mr_json "$SHA_A" 1050 "$SHA_A" failed
rc_vivo=0
wait "$WAIT_PID" || rc_vivo=$?
if [ "$rc_vivo" -eq 1 ]; then
  echo "ok   consumo-ao-vivo-encerra-em-falha (saída 1)"
else
  echo "FALHA consumo-ao-vivo-encerra-em-falha: saída $rc_vivo (esperado 1)"
  cat "$TMP/saida"
  falhas=$((falhas + 1))
fi

# 11. Job verde sem análise ("Nenhuma mudança detectada") -> saída 4 (log curto e cauda longa sem SIGPIPE)
limpa
mr_json "$SHA_A" 1100 "$SHA_A" success
printf '[%s]\n' "$(job_obj 1301 check-quality success)" > "$TMP/f/jobs.json"
printf 'Running check-quality\nNenhuma mudança detectada\nJob succeeded\n' > "$TMP/f/trace.1301.txt"
caso verde-sem-analise 4 "Nenhuma mudança detectada" 10

# 11b. Regressão r1 bloqueante: trace longo (> pipe buffer) com "Nenhuma mudança detectada" -> saída 4 (nunca 0!)
limpa
mr_json "$SHA_A" 1100 "$SHA_A" success
printf '[%s]\n' "$(job_obj 1301 check-quality success)" > "$TMP/f/jobs.json"
{
  printf 'Nenhuma mudança detectada\n'
  printf 'cleanup\n%.0s' {1..20000}
  printf 'Job succeeded\n'
} > "$TMP/f/trace.1301.txt"
caso verde-sem-analise-trace-longo 4 "Nenhuma mudança detectada" 10 0

# 11c. Regressão r1 menor 1a: trace truncado/parcial (sem "Job succeeded") -> inconclusivo (saída 5)
limpa
mr_json "$SHA_A" 1101 "$SHA_A" success
printf '[%s]\n' "$(job_obj 1302 check-quality success)" > "$TMP/f/jobs.json"
printf 'Running with gitlab-runner\n' > "$TMP/f/trace.1302.txt"
MAXF=1 caso trace-parcial-sem-conclusao 5 "incompleto" 10 0

# 11d. Regressão r1 menor 1b: job obrigatório sem campo status ou com status desconhecido -> inconclusivo (saída 5)
limpa
mr_json "$SHA_A" 1102 "$SHA_A" success
printf '[%s,{"id":1304,"name":"build","allow_failure":false}]\n' "$(job_obj 1303 check-quality success)" > "$TMP/f/jobs.json"
trace_ok trace.1303.txt
MAXF=1 caso job-sem-status 5 "leitura de jobs da pipeline #1102" 10 0

limpa
mr_json "$SHA_A" 1103 "$SHA_A" success
printf '[%s,%s]\n' "$(job_obj 1305 check-quality success)" "$(job_obj 1306 build estado_desconhecido false)" > "$TMP/f/jobs.json"
trace_ok trace.1305.txt
MAXF=1 caso job-status-desconhecido 5 "inconsistência" 10 0

# 11e. Regressão r1 menor 2a: revalidação já vê pipeline success após retry -> descarta sinal obsoleto e aceita 1302
limpa
SINAIS_RETRY_OBS="$TMP/f/sinais-retry-obs.ndjson"
mr_json "$SHA_A" 1110 "$SHA_A" running merge_request_event mr.1.json
mr_json "$SHA_A" 1110 "$SHA_A" success merge_request_event mr.json
printf '[%s]\n' "$(job_obj 1311 check-quality failed false script_failure)" > "$TMP/f/jobs.1.json"
printf '[%s,%s]\n' \
  "$(job_obj 1311 check-quality failed false script_failure true)" \
  "$(job_obj 1312 check-quality success false)" > "$TMP/f/jobs.json"
trace_ok trace.1312.txt
caso sinal-obsoleto-status-virou-success 0 "pipeline 1110 sha $SHA_A status success check-quality success" --sinais "$SINAIS_RETRY_OBS" 10 6
verifica sinal-obsoleto-status-zero-sinais bash -c '[ ! -s "'"$SINAIS_RETRY_OBS"'" ] && ! grep -q "^SINAL_FALHA_OBRIGATORIA " "'"$TMP/saida"'"'

# 11f. Regressão r1 menor 2b: pipeline segue running mas retry substituiu o ID antes do envio -> descarta sinal obsoleto
limpa
SINAIS_RETRY_ID="$TMP/f/sinais-retry-id.ndjson"
mr_json "$SHA_A" 1111 "$SHA_A" running merge_request_event mr.1.json
mr_json "$SHA_A" 1111 "$SHA_A" running merge_request_event mr.2.json
mr_json "$SHA_A" 1111 "$SHA_A" success merge_request_event mr.json
printf '[%s]\n' "$(job_obj 1321 check-quality failed false script_failure)" > "$TMP/f/jobs.1.json"
printf '[%s,%s]\n' \
  "$(job_obj 1321 check-quality failed false script_failure true)" \
  "$(job_obj 1322 check-quality running false)" > "$TMP/f/jobs.2.json"
printf '[%s,%s]\n' \
  "$(job_obj 1321 check-quality failed false script_failure true)" \
  "$(job_obj 1322 check-quality success false)" > "$TMP/f/jobs.json"
trace_ok trace.1322.txt
caso sinal-obsoleto-id-substituido 0 "pipeline 1111 sha $SHA_A status success check-quality success" --sinais "$SINAIS_RETRY_ID" 10 6
verifica sinal-obsoleto-id-zero-sinais bash -c '[ ! -s "'"$SINAIS_RETRY_ID"'" ] && ! grep -q "^SINAL_FALHA_OBRIGATORIA " "'"$TMP/saida"'"'

# 11g. Regressão r1 menor 3: reiniciar monitor com o mesmo --sinais não duplica evento no NDJSON
limpa
SINAIS_REINICIO="$TMP/f/sinais-reinicio.ndjson"
mr_json "$SHA_A" 1120 "$SHA_A" failed
printf '[%s]\n' "$(job_obj 1331 check-quality failed false script_failure)" > "$TMP/f/jobs.json"
caso reinicio-primeira-execucao 1 "pipeline 1120 sha $SHA_A status failed check-quality failed" --sinais "$SINAIS_REINICIO" 10 0
caso reinicio-segunda-execucao 1 "pipeline 1120 sha $SHA_A status failed check-quality failed" --sinais "$SINAIS_REINICIO" 10 0
verifica reinicio-sem-duplicar-ndjson bash -c '[ "$(wc -l < "'"$SINAIS_REINICIO"'")" -eq 1 ]'

# 11h. Ressalva #96 (orq #143): erro HTTP permanente (403) na 2ª consulta de jobs é conservado e sai 5 na 1ª rodada
limpa
SINAIS_ERR2="$TMP/f/sinais-err2.ndjson"
mr_json "$SHA_A" 1130 "$SHA_A" running
printf '[%s]\n' "$(job_obj 1341 check-quality failed false script_failure)" > "$TMP/f/jobs.1.json"
printf 'glab: 403 Forbidden (HTTP 403) ao confirmar jobs\n' > "$TMP/f/jobs.2.erro"
caso segunda-consulta-jobs-preserva-http-403 5 "HTTP 403" --sinais "$SINAIS_ERR2" 10 60
verifica segunda-consulta-jobs-contexto grep -q "confirmação de jobs da pipeline #1130" "$TMP/saida"
verifica segunda-consulta-jobs-zero-sinais bash -c '[ ! -s "'"$SINAIS_ERR2"'" ]'

# 11i. Ressalva #96 (orq #143): erro HTTP transitório (500) na 2ª consulta de jobs é conservado no log e recupera
limpa
SINAIS_ERR500="$TMP/f/sinais-err500.ndjson"
mr_json "$SHA_A" 1131 "$SHA_A" running merge_request_event mr.1.json
mr_json "$SHA_A" 1131 "$SHA_A" running merge_request_event mr.2.json
mr_json "$SHA_A" 1131 "$SHA_A" failed  merge_request_event mr.json
printf '[%s]\n' "$(job_obj 1342 check-quality failed false script_failure)" > "$TMP/f/jobs.1.json"
printf 'HTTP 500 Internal Server Error na confirmacao\n' > "$TMP/f/jobs.2.erro"
printf '[%s]\n' "$(job_obj 1342 check-quality failed false script_failure)" > "$TMP/f/jobs.json"
caso segunda-consulta-jobs-preserva-http-500-e-recupera 1 "HTTP 500 Internal Server Error na confirmacao" --sinais "$SINAIS_ERR500" 10 15
verifica segunda-consulta-jobs-500-emite-um-sinal bash -c '[ "$(wc -l < "'"$SINAIS_ERR500"'")" -eq 1 ]'

# 11j. Ressalva #96 (orq #143): trace só com rodapé do runner sem evidência de análise -> falha fechada (saída 5)
limpa
mr_json "$SHA_A" 1140 "$SHA_A" success
printf '[%s]\n' "$(job_obj 1351 check-quality success)" > "$TMP/f/jobs.json"
printf 'Running with gitlab-runner 17.5.0\nPreparing the docker executor\nGetting source from Git repository\nExecuting "step_script" stage\nCleaning up project directory and file based variables\nJob succeeded\n' > "$TMP/f/trace.1351.txt"
MAXF=1 caso trace-so-rodape-runner-sem-evidencia 5 "sem evidência de análise além do rodapé do runner" 10 0

# 11j2. Regressão: comando ecoado (com e sem ANSI), análise desabilitada e mero nome de ferramenta NÃO são evidência
limpa
mr_json "$SHA_A" 1143 "$SHA_A" success
printf '[%s]\n' "$(job_obj 1353 check-quality success)" > "$TMP/f/jobs.json"
printf 'Running with gitlab-runner\n$ dagger call -m github.com/BasisTI/daggerverse/orchestrator@3.15.0 check-quality --base-branch origin/develop\nJob succeeded\n' > "$TMP/f/trace.1353.txt"
MAXF=1 caso trace-comando-ecoado-nao-e-evidencia 5 "sem evidência de análise além do rodapé do runner" 10 0

limpa
mr_json "$SHA_A" 1144 "$SHA_A" success
printf '[%s]\n' "$(job_obj 1354 check-quality success)" > "$TMP/f/jobs.json"
printf 'Running with gitlab-runner\n\033[32;1m$ dagger --progress plain call check-quality --commit-sha abc\033[0;m\nJob succeeded\n' > "$TMP/f/trace.1354.txt"
MAXF=1 caso trace-comando-ansi-nao-e-evidencia 5 "sem evidência de análise além do rodapé do runner" 10 0

limpa
mr_json "$SHA_A" 1145 "$SHA_A" success
printf '[%s]\n' "$(job_obj 1355 check-quality success)" > "$TMP/f/jobs.json"
printf 'Running with gitlab-runner\nSonarQube desativado\nJob succeeded\n' > "$TMP/f/trace.1355.txt"
MAXF=1 caso trace-sonar-desativado-nao-e-evidencia 5 "sem evidência de análise além do rodapé do runner" 10 0

limpa
mr_json "$SHA_A" 1146 "$SHA_A" success
printf '[%s]\n' "$(job_obj 1356 check-quality success)" > "$TMP/f/jobs.json"
printf 'Running with gitlab-runner\nSonarQube 10.6.0\nApache Maven 3.9.11\nTests run: 0, Failures: 0\nJob succeeded\n' > "$TMP/f/trace.1356.txt"
MAXF=1 caso trace-nome-ferramenta-e-zero-testes-nao-e-evidencia 5 "sem evidência de análise além do rodapé do runner" 10 0

# 11j3. Regressão B2 (R2): 0 targets, análise ignorada + BUILD SUCCESS, análise ignorada + OK SonarQube -> saída 5;
# resumo Maven com Skipped: 0 -> saída 0!
limpa
mr_json "$SHA_A" 1147 "$SHA_A" success
printf '[%s]\n' "$(job_obj 1357 check-quality success)" > "$TMP/f/jobs.json"
printf 'Running with gitlab-runner\n0 target(s) analisado(s)\nJob succeeded\n' > "$TMP/f/trace.1357.txt"
MAXF=1 caso trace-zero-targets-nao-e-evidencia 5 "sem evidência de análise além do rodapé do runner" 10 0

limpa
mr_json "$SHA_A" 1148 "$SHA_A" success
printf '[%s]\n' "$(job_obj 1358 check-quality success)" > "$TMP/f/jobs.json"
printf 'Running with gitlab-runner\nAnálise ignorada por configuração\n[INFO] BUILD SUCCESS\nJob succeeded\n' > "$TMP/f/trace.1358.txt"
MAXF=1 caso trace-analise-ignorada-com-build-success 5 "sem evidência de análise além do rodapé do runner" 10 0

limpa
mr_json "$SHA_A" 1149 "$SHA_A" success
printf '[%s]\n' "$(job_obj 1359 check-quality success)" > "$TMP/f/jobs.json"
printf 'Running with gitlab-runner\nAnálise ignorada\nOK SonarQube\nJob succeeded\n' > "$TMP/f/trace.1359.txt"
MAXF=1 caso trace-analise-ignorada-com-ok-sonarqube 5 "sem evidência de análise além do rodapé do runner" 10 0

limpa
mr_json "$SHA_A" 1150 "$SHA_A" success
printf '[%s]\n' "$(job_obj 1360 check-quality success)" > "$TMP/f/jobs.json"
printf 'Running with gitlab-runner\nTests run: 3, Failures: 0, Errors: 0, Skipped: 0\nJob succeeded\n' > "$TMP/f/trace.1360.txt"
caso trace-maven-skipped-zero-aceito 0 "pipeline 1150 sha $SHA_A status success check-quality success" 10 0

# 11j4. Regressão B3 (R2): retry verde de check-quality (1361 -> 1362 sem análise) após trace -> descarta 1361 e sai 4!
limpa
mr_json "$SHA_A" 1151 "$SHA_A" success
printf '[%s]\n' "$(job_obj 1361 check-quality success)" > "$TMP/f/jobs.1.json"
printf '[%s,%s]\n' "$(job_obj 1361 check-quality success false "" true)" "$(job_obj 1362 check-quality success)" > "$TMP/f/jobs.json"
trace_ok trace.1361.txt
printf 'Running with gitlab-runner\nNenhuma mudança detectada\nJob succeeded\n' > "$TMP/f/trace.1362.txt"
caso retry-check-quality-apos-trace-reavalia 4 "Nenhuma mudança detectada" 10 10

# 11j5. Regressão S1 (R2): confirmação parcial (sem allow_failure) ou reclassificada para transitória -> 0 sinais!
limpa
SINAIS_S1A="$TMP/f/sinais-s1a.ndjson"
mr_json "$SHA_A" 1152 "$SHA_A" running
printf '[%s]\n' "$(job_obj 1371 unit failed false script_failure)" > "$TMP/f/jobs.1.json"
printf '[{"id":1371,"name":"unit","status":"failed"}]\n' > "$TMP/f/jobs.2.json"
MAXF=1 caso confirmacao-parcial-sem-allow-failure 5 "confirmação de jobs da pipeline #1152" --sinais "$SINAIS_S1A" 10 5
verifica confirmacao-parcial-zero-sinais bash -c '[ ! -s "'"$SINAIS_S1A"'" ]'

limpa
SINAIS_S1B="$TMP/f/sinais-s1b.ndjson"
mr_json "$SHA_A" 1153 "$SHA_A" failed
printf '[%s]\n' "$(job_obj 1372 unit failed false script_failure)" > "$TMP/f/jobs.1.json"
printf '[%s]\n' "$(job_obj 1372 unit failed false runner_system_failure)" > "$TMP/f/jobs.json"
caso confirmacao-reclassificada-transitoria 1 "reclassificado (runner_system_failure)" --sinais "$SINAIS_S1B" 10 5
verifica confirmacao-reclassificada-zero-sinais bash -c '[ ! -s "'"$SINAIS_S1B"'" ]'

# 11j6. Regressão B2 (R3): traces contraditórios/pulados após início de análise e todos os testes pulados -> saída 5
limpa
mr_json "$SHA_A" 1154 "$SHA_A" success
printf '[%s]\n' "$(job_obj 1381 check-quality success)" > "$TMP/f/jobs.json"
printf 'Running with gitlab-runner\nAnalisando target app\nAnalysis skipped\nJob succeeded\n' > "$TMP/f/trace.1381.txt"
MAXF=1 caso trace-analisando-e-analysis-skipped 5 "sem evidência de análise além do rodapé do runner" 10 0

limpa
mr_json "$SHA_A" 1155 "$SHA_A" success
printf '[%s]\n' "$(job_obj 1382 check-quality success)" > "$TMP/f/jobs.json"
printf 'Running with gitlab-runner\nAnalisando target app\nIgnorando análise por configuração\nJob succeeded\n' > "$TMP/f/trace.1382.txt"
MAXF=1 caso trace-analisando-e-ignorando-analise 5 "sem evidência de análise além do rodapé do runner" 10 0

limpa
mr_json "$SHA_A" 1156 "$SHA_A" success
printf '[%s]\n' "$(job_obj 1383 check-quality success)" > "$TMP/f/jobs.json"
printf 'Running with gitlab-runner\ncheck-quality: OK (skipped)\nJob succeeded\n' > "$TMP/f/trace.1383.txt"
MAXF=1 caso trace-check-quality-ok-skipped 5 "sem evidência de análise além do rodapé do runner" 10 0

limpa
mr_json "$SHA_A" 1157 "$SHA_A" success
printf '[%s]\n' "$(job_obj 1384 check-quality success)" > "$TMP/f/jobs.json"
printf 'Running with gitlab-runner\nTests run: 3, Failures: 0, Errors: 0, Skipped: 3\nJob succeeded\n' > "$TMP/f/trace.1384.txt"
MAXF=1 caso trace-maven-todos-skipped 5 "sem evidência de análise além do rodapé do runner" 10 0

# 11j7. Regressão S3 (R3) e S2 (R4): MR em failed por múltiplas rodadas enquanto retry 1392 executa -> não reprova e aceita quando verde!
limpa
SINAIS_S3="$TMP/f/sinais-s3.ndjson"
mr_json "$SHA_A" 1158 "$SHA_A" failed  merge_request_event mr.1.json
mr_json "$SHA_A" 1158 "$SHA_A" failed  merge_request_event mr.2.json
mr_json "$SHA_A" 1158 "$SHA_A" failed  merge_request_event mr.3.json
mr_json "$SHA_A" 1158 "$SHA_A" failed  merge_request_event mr.4.json
mr_json "$SHA_A" 1158 "$SHA_A" success merge_request_event mr.json
printf '[%s]\n' "$(job_obj 1391 check-quality failed false script_failure)" > "$TMP/f/jobs.1.json"
printf '[%s,%s]\n' "$(job_obj 1391 check-quality failed false script_failure true)" "$(job_obj 1392 check-quality running false)" > "$TMP/f/jobs.2.json"
printf '[%s,%s]\n' "$(job_obj 1391 check-quality failed false script_failure true)" "$(job_obj 1392 check-quality running false)" > "$TMP/f/jobs.3.json"
printf '[%s,%s]\n' "$(job_obj 1391 check-quality failed false script_failure true)" "$(job_obj 1392 check-quality running false)" > "$TMP/f/jobs.4.json"
printf '[%s,%s]\n' "$(job_obj 1391 check-quality failed false script_failure true)" "$(job_obj 1392 check-quality success false)" > "$TMP/f/jobs.json"
trace_ok trace.1392.txt
caso retry-em-execucao-na-confirmacao-descarta-terminal 0 "pipeline 1158 sha $SHA_A status success check-quality success" --sinais "$SINAIS_S3" 10 15
verifica retry-em-execucao-zero-sinais bash -c '[ ! -s "'"$SINAIS_S3"'" ]'

# 11j8. Regressão B1 (R4): início sozinho e cobertura parcial de alvos Daggerverse -> saída 5; cobertura completa -> saída 0
limpa
mr_json "$SHA_A" 1159 "$SHA_A" success
printf '[%s]\n' "$(job_obj 1395 check-quality success)" > "$TMP/f/jobs.json"
printf 'Running with gitlab-runner\nAnalisando target app\nJob succeeded\n' > "$TMP/f/trace.1395.txt"
MAXF=1 caso trace-analisando-sozinho-nao-e-evidencia 5 "sem evidência de análise além do rodapé do runner" 10 0

limpa
mr_json "$SHA_A" 1160 "$SHA_A" success
printf '[%s]\n' "$(job_obj 1396 check-quality success)" > "$TMP/f/jobs.json"
printf 'Running with gitlab-runner\nAnalisando target app\nAnálise: ignorada\nJob succeeded\n' > "$TMP/f/trace.1396.txt"
MAXF=1 caso trace-analisando-analise-dois-pontos-ignorada 5 "sem evidência de análise além do rodapé do runner" 10 0

limpa
mr_json "$SHA_A" 1161 "$SHA_A" success
printf '[%s]\n' "$(job_obj 1397 check-quality success)" > "$TMP/f/jobs.json"
printf 'Running with gitlab-runner\nAnalisando target app\nAnálise foi ignorada por configuração\nJob succeeded\n' > "$TMP/f/trace.1397.txt"
MAXF=1 caso trace-analisando-analise-foi-ignorada 5 "sem evidência de análise além do rodapé do runner" 10 0

limpa
mr_json "$SHA_A" 1162 "$SHA_A" success
printf '[%s]\n' "$(job_obj 1398 check-quality success)" > "$TMP/f/jobs.json"
printf 'Running with gitlab-runner\nAnalisando target app\nSonarScanner skipped\nJob succeeded\n' > "$TMP/f/trace.1398.txt"
MAXF=1 caso trace-analisando-sonarscanner-skipped 5 "sem evidência de análise além do rodapé do runner" 10 0

limpa
mr_json "$SHA_A" 1163 "$SHA_A" success
printf '[%s]\n' "$(job_obj 1399 check-quality success)" > "$TMP/f/jobs.json"
printf 'Running with gitlab-runner\n🎯 Targets para quality check: [app api]\n🔍 [Quality] Verificando: app\n✅ [Quality] OK: app\nJob succeeded\n' > "$TMP/f/trace.1399.txt"
MAXF=1 caso trace-daggerverse-cobertura-parcial 5 "sem evidência de análise além do rodapé do runner" 10 0

limpa
mr_json "$SHA_A" 1164 "$SHA_A" success
printf '[%s]\n' "$(job_obj 1400 check-quality success)" > "$TMP/f/jobs.json"
printf 'Running with gitlab-runner\n🎯 Targets para quality check: [app api]\n🔍 [Quality] Verificando: app\n✅ [Quality] OK: app\n🔍 [Quality] Verificando: api\n✅ [Quality] OK: api\nJob succeeded\n' > "$TMP/f/trace.1400.txt"
caso trace-daggerverse-cobertura-completa 0 "pipeline 1164 sha $SHA_A status success check-quality success" 10 0

# 11j9. Regressão S3 (R4): sobreposição de páginas GitLab com mesmo job ID -> falha fechada (saída 5) sem tentativa 2 falsa
limpa
SINAIS_DUP="$TMP/f/sinais-dup.ndjson"
mr_json "$SHA_A" 1165 "$SHA_A" running
printf '[%s]\n[%s]\n' "$(job_obj 1410 unit failed false script_failure)" "$(job_obj 1410 unit failed false script_failure)" > "$TMP/f/jobs.json"
MAXF=1 caso gitlab-paginas-duplicadas-falha-fechado 5 "leitura de jobs da pipeline #1165" --sinais "$SINAIS_DUP" 10 0
verifica gitlab-paginas-duplicadas-zero-sinais bash -c '[ ! -s "'"$SINAIS_DUP"'" ]'

# 11j10. Regressão B1 (R5): comando ecoado com timestamp GitLab (Quality OK e ANALYSIS SUCCESSFUL) -> saída 5; saída genuína com timestamp -> saída 0
limpa
mr_json "$SHA_A" 1166 "$SHA_A" success
printf '[%s]\n' "$(job_obj 1420 check-quality success)" > "$TMP/f/jobs.json"
printf '2026-12-13T19:00:00.000000Z 00O $ grep -Fq "[Quality] OK: app" quality.log || true\nJob succeeded\n' > "$TMP/f/trace.1420.txt"
MAXF=1 caso trace-comando-timestamp-quality-ok 5 "sem evidência de análise além do rodapé do runner" 10 0

limpa
mr_json "$SHA_A" 1167 "$SHA_A" success
printf '[%s]\n' "$(job_obj 1421 check-quality success)" > "$TMP/f/jobs.json"
printf '2026-12-13T19:00:00.000000Z 00O $ grep -Fq "ANALYSIS SUCCESSFUL" quality.log || true\nJob succeeded\n' > "$TMP/f/trace.1421.txt"
MAXF=1 caso trace-comando-timestamp-analysis-successful 5 "sem evidência de análise além do rodapé do runner" 10 0

limpa
mr_json "$SHA_A" 1168 "$SHA_A" success
printf '[%s]\n' "$(job_obj 1422 check-quality success)" > "$TMP/f/jobs.json"
printf '2026-12-13T19:00:00.000000Z 00O 🎯 Targets para quality check: [app]\n2026-12-13T19:00:01.000000Z 00O ✅ [Quality] OK: app\nJob succeeded\n' > "$TMP/f/trace.1422.txt"
caso trace-genuino-com-timestamp-aceito 0 "pipeline 1168 sha $SHA_A status success check-quality success" 10 0

# 11j11. Regressão B2 (R5): blocos Dagger incompletos não se somam; Verificando sem OK falha; Verificando+OK aceita
limpa
mr_json "$SHA_A" 1169 "$SHA_A" success
printf '[%s]\n' "$(job_obj 1423 check-quality success)" > "$TMP/f/jobs.json"
printf '🎯 Targets para quality check: [app api]\n✅ [Quality] OK: app\n🎯 Targets para quality check: [app api]\n✅ [Quality] OK: api\nJob succeeded\n' > "$TMP/f/trace.1423.txt"
MAXF=1 caso trace-daggerverse-blocos-incompletos 5 "sem evidência de análise além do rodapé do runner" 10 0

limpa
mr_json "$SHA_A" 1170 "$SHA_A" success
printf '[%s]\n' "$(job_obj 1424 check-quality success)" > "$TMP/f/jobs.json"
printf '🔍 [Quality] Verificando: app\n✅ [Quality] OK: app\n🔍 [Quality] Verificando: api\nJob succeeded\n' > "$TMP/f/trace.1424.txt"
MAXF=1 caso trace-daggerverse-verificando-sem-ok 5 "sem evidência de análise além do rodapé do runner" 10 0

limpa
mr_json "$SHA_A" 1171 "$SHA_A" success
printf '[%s]\n' "$(job_obj 1425 check-quality success)" > "$TMP/f/jobs.json"
printf '🔍 [Quality] Verificando: app\n✅ [Quality] OK: app\nJob succeeded\n' > "$TMP/f/trace.1425.txt"
caso trace-daggerverse-verificando-concluido-aceito 0 "pipeline 1171 sha $SHA_A status success check-quality success" 10 0

# 11j12. Regressão S1 (R5): retry detectado (501->502) sobrevive quando 3ª listagem omite 501 e mostra só 502 running -> sai 0 quando verde!
limpa
SINAIS_S1R5="$TMP/f/sinais-s1r5.ndjson"
mr_json "$SHA_A" 1172 "$SHA_A" failed  merge_request_event mr.1.json
mr_json "$SHA_A" 1172 "$SHA_A" failed  merge_request_event mr.2.json
mr_json "$SHA_A" 1172 "$SHA_A" failed  merge_request_event mr.3.json
mr_json "$SHA_A" 1172 "$SHA_A" failed  merge_request_event mr.4.json
mr_json "$SHA_A" 1172 "$SHA_A" success merge_request_event mr.json
printf '[%s]\n' "$(job_obj 1501 unit failed false script_failure)" > "$TMP/f/jobs.1.json"
printf '[%s,%s]\n' "$(job_obj 1501 unit failed false script_failure true)" "$(job_obj 1502 unit running false)" > "$TMP/f/jobs.2.json"
# 3ª listagem omite 1501 retried e mostra apenas 1502 running!
printf '[%s]\n' "$(job_obj 1502 unit running false)" > "$TMP/f/jobs.3.json"
printf '[%s,%s]\n' "$(job_obj 1502 unit success false)" "$(job_obj 1503 check-quality success false)" > "$TMP/f/jobs.json"
trace_ok trace.1503.txt
caso retry-sem-historico-preserva-id-e-aceita 0 "pipeline 1172 sha $SHA_A status success check-quality success" --sinais "$SINAIS_S1R5" 10 15
verifica retry-sem-historico-zero-sinais bash -c '[ ! -s "'"$SINAIS_S1R5"'" ]'

# 11j13. Regressão B1/B2 (R6): alvo fora da lista após OK (erro irreversível no END); novo Verificando invalida OK anterior; controle positivo
limpa
mr_json "$SHA_A" 1173 "$SHA_A" success
printf '[%s]\n' "$(job_obj 1510 check-quality success)" > "$TMP/f/jobs.json"
printf '🎯 Targets para quality check: [app]\n✅ [Quality] OK: app\n🔍 [Quality] Verificando: api\nJob succeeded\n' > "$TMP/f/trace.1510.txt"
MAXF=1 caso trace-daggerverse-alvo-inesperado-apos-ok 5 "sem evidência de análise além do rodapé do runner" 10 0

limpa
mr_json "$SHA_A" 1174 "$SHA_A" success
printf '[%s]\n' "$(job_obj 1511 check-quality success)" > "$TMP/f/jobs.json"
printf '🎯 Targets para quality check: [app]\n🔍 [Quality] Verificando: app\n✅ [Quality] OK: app\n🔍 [Quality] Verificando: app\nJob succeeded\n' > "$TMP/f/trace.1511.txt"
MAXF=1 caso trace-daggerverse-ok-anterior-novo-verificando-incompleto 5 "sem evidência de análise além do rodapé do runner" 10 0

limpa
mr_json "$SHA_A" 1175 "$SHA_A" success
printf '[%s]\n' "$(job_obj 1512 check-quality success)" > "$TMP/f/jobs.json"
printf '🔍 [Quality] Verificando: app\n✅ [Quality] OK: app\n🔍 [Quality] Verificando: app\nJob succeeded\n' > "$TMP/f/trace.1512.txt"
MAXF=1 caso trace-daggerverse-sem-anuncio-ok-anterior-novo-verificando 5 "sem evidência de análise além do rodapé do runner" 10 0

limpa
mr_json "$SHA_A" 1176 "$SHA_A" success
printf '[%s]\n' "$(job_obj 1513 check-quality success)" > "$TMP/f/jobs.json"
printf '🎯 Targets para quality check: [app]\n🔍 [Quality] Verificando: app\n✅ [Quality] OK: app\n🔍 [Quality] Verificando: app\n✅ [Quality] OK: app\nJob succeeded\n' > "$TMP/f/trace.1513.txt"
caso trace-daggerverse-recheck-concluido-aceito 0 "pipeline 1176 sha $SHA_A status success check-quality success" 10 0

# 11j14. Regressão S3 (R6): Vitest positivo real aceito; comando ecoado com timestamp e 0 passed recusados
limpa
mr_json "$SHA_A" 1177 "$SHA_A" success
printf '[%s]\n' "$(job_obj 1514 check-quality success)" > "$TMP/f/jobs.json"
printf ' Test Files  1 passed (1)\n      Tests  3 passed (3)\n   Duration  1.43s\nJob succeeded\n' > "$TMP/f/trace.1514.txt"
caso trace-vitest-positivo-aceito 0 "pipeline 1177 sha $SHA_A status success check-quality success" 10 0

limpa
mr_json "$SHA_A" 1178 "$SHA_A" success
printf '[%s]\n' "$(job_obj 1515 check-quality success)" > "$TMP/f/jobs.json"
printf '2026-12-13T19:00:00.000000Z 00O $ echo "Tests  3 passed (3)"\nJob succeeded\n' > "$TMP/f/trace.1515.txt"
MAXF=1 caso trace-vitest-comando-timestamp-recusado 5 "sem evidência de análise além do rodapé do runner" 10 0

limpa
mr_json "$SHA_A" 1179 "$SHA_A" success
printf '[%s]\n' "$(job_obj 1516 check-quality success)" > "$TMP/f/jobs.json"
printf '      Tests  0 passed (0)\nJob succeeded\n' > "$TMP/f/trace.1516.txt"
MAXF=1 caso trace-vitest-zero-passed-recusado 5 "sem evidência de análise além do rodapé do runner" 10 0

# 11j15. Regressão S1 (R6): retry observado enquanto pipeline roda (running) sobrevive à transição para failed sem histórico -> chega ao verde (saída 0)
limpa
SINAIS_S1R6="$TMP/f/sinais-s1r6.ndjson"
mr_json "$SHA_A" 1180 "$SHA_A" running merge_request_event mr.1.json
mr_json "$SHA_A" 1180 "$SHA_A" failed  merge_request_event mr.2.json
mr_json "$SHA_A" 1180 "$SHA_A" failed  merge_request_event mr.3.json
mr_json "$SHA_A" 1180 "$SHA_A" success merge_request_event mr.json
printf '[%s,%s]\n' "$(job_obj 1601 unit failed false script_failure true)" "$(job_obj 1602 unit running false)" > "$TMP/f/jobs.1.json"
printf '[%s]\n' "$(job_obj 1602 unit running false)" > "$TMP/f/jobs.2.json"
printf '[%s]\n' "$(job_obj 1602 unit running false)" > "$TMP/f/jobs.3.json"
printf '[%s,%s]\n' "$(job_obj 1602 unit success false)" "$(job_obj 1603 check-quality success false)" > "$TMP/f/jobs.json"
trace_ok trace.1603.txt
caso retry-visto-em-running-sobrevive-a-failed-sem-historico 0 "pipeline 1180 sha $SHA_A status success check-quality success" --sinais "$SINAIS_S1R6" 10 15
verifica retry-visto-em-running-zero-sinais bash -c '[ ! -s "'"$SINAIS_S1R6"'" ]'

# 11j16. Regressão S2 (R6): perda de histórico na 2ª falha (1702) não suprime sinal nem reseta tentativa para 1; reinício não duplica
limpa
SINAIS_S2R6="$TMP/f/sinais-s2r6.ndjson"
mr_json "$SHA_A" 1181 "$SHA_A" running merge_request_event mr.1.json
mr_json "$SHA_A" 1181 "$SHA_A" running merge_request_event mr.2.json
mr_json "$SHA_A" 1181 "$SHA_A" running merge_request_event mr.3.json
mr_json "$SHA_A" 1181 "$SHA_A" failed  merge_request_event mr.json
# Leitura 1 + confirmação (1701 failed -> sinal tentativa 1)
printf '[%s]\n' "$(job_obj 1701 unit failed false script_failure)" > "$TMP/f/jobs.1.json"
printf '[%s]\n' "$(job_obj 1701 unit failed false script_failure)" > "$TMP/f/jobs.2.json"
# Leitura seguinte: 1701 retried + 1702 running
printf '[%s,%s]\n' "$(job_obj 1701 unit failed false script_failure true)" "$(job_obj 1702 unit running false)" > "$TMP/f/jobs.3.json"
# Leitura final e confirmação: somente 1702 failed (sem 1701 no histórico!) -> precisa emitir 2º sinal com job_id 1702 e tentativa 2
printf '[%s]\n' "$(job_obj 1702 unit failed false script_failure)" > "$TMP/f/jobs.json"
caso retry-segunda-falha-sem-historico-emite-tentativa-2 1 "pipeline 1181 sha $SHA_A status failed" --sinais "$SINAIS_S2R6" 10 15
verifica retry-segunda-falha-dois-sinais bash -c '[ "$(wc -l < "'"$SINAIS_S2R6"'")" -eq 2 ]'
verifica retry-segunda-falha-tentativa-1 bash -c 'sed -n 1p "'"$SINAIS_S2R6"'" | jq -e ".job_id == 1701 and .tentativa == 1" >/dev/null'
verifica retry-segunda-falha-tentativa-2 bash -c 'sed -n 2p "'"$SINAIS_S2R6"'" | jq -e ".job_id == 1702 and .tentativa == 2" >/dev/null'
# Reinício com o mesmo NDJSON e somente 1702 na API não duplica
rm -f "$TMP/f/mr.1.json" "$TMP/f/mr.2.json" "$TMP/f/mr.3.json" "$TMP/f/jobs.1.json" "$TMP/f/jobs.2.json" "$TMP/f/jobs.3.json"
: > "$TMP/f/chamadas.txt"
caso retry-segunda-falha-reinicio-sem-duplicar 1 "pipeline 1181 sha $SHA_A status failed" --sinais "$SINAIS_S2R6" 10 15
verifica retry-segunda-falha-ainda-dois-sinais bash -c '[ "$(wc -l < "'"$SINAIS_S2R6"'")" -eq 2 ]'

# 11j17. Regressão R6: resposta parcial que omite job obrigatório anteriormente falhado nunca torna sucesso definitivo
limpa
mr_json "$SHA_A" 1182 "$SHA_A" running merge_request_event mr.1.json
mr_json "$SHA_A" 1182 "$SHA_A" success merge_request_event mr.json
printf '[%s,%s]\n' "$(job_obj 1801 unit failed false script_failure)" "$(job_obj 1802 check-quality running false)" > "$TMP/f/jobs.1.json"
printf '[%s]\n' "$(job_obj 1802 check-quality success false)" > "$TMP/f/jobs.json"
trace_ok trace.1802.txt
MAXF=1 caso resposta-parcial-omite-job-falhado-nao-aceita 5 "inconsistência" 10 10

# 11j18. Regressão S2 (R7): Vitest com passed + skipped/todo e soma exata aceito; soma divergente, tudo skipped ou análise ignorada recusados
limpa
mr_json "$SHA_A" 1183 "$SHA_A" success
printf '[%s]\n' "$(job_obj 1810 check-quality success)" > "$TMP/f/jobs.json"
printf ' Test Files  1 passed (1)\n      Tests  3 passed | 1 skipped (4)\n   Duration  1.43s\nJob succeeded\n' > "$TMP/f/trace.1810.txt"
caso trace-vitest-passed-e-skipped-aceito 0 "pipeline 1183 sha $SHA_A status success check-quality success" 10 0

limpa
mr_json "$SHA_A" 1184 "$SHA_A" success
printf '[%s]\n' "$(job_obj 1811 check-quality success)" > "$TMP/f/jobs.json"
printf '      Tests  3 passed | 1 todo (4)\nJob succeeded\n' > "$TMP/f/trace.1811.txt"
caso trace-vitest-passed-e-todo-aceito 0 "pipeline 1184 sha $SHA_A status success check-quality success" 10 0

limpa
mr_json "$SHA_A" 1185 "$SHA_A" success
printf '[%s]\n' "$(job_obj 1812 check-quality success)" > "$TMP/f/jobs.json"
printf '      Tests  3 passed (5)\nJob succeeded\n' > "$TMP/f/trace.1812.txt"
MAXF=1 caso trace-vitest-soma-divergente-recusado 5 "sem evidência de análise além do rodapé do runner" 10 0

limpa
mr_json "$SHA_A" 1186 "$SHA_A" success
printf '[%s]\n' "$(job_obj 1813 check-quality success)" > "$TMP/f/jobs.json"
printf '      Tests  3 skipped (3)\nJob succeeded\n' > "$TMP/f/trace.1813.txt"
MAXF=1 caso trace-vitest-so-skipped-recusado 5 "sem evidência de análise além do rodapé do runner" 10 0

limpa
mr_json "$SHA_A" 1187 "$SHA_A" success
printf '[%s]\n' "$(job_obj 1814 check-quality success)" > "$TMP/f/jobs.json"
printf 'Analysis skipped\n      Tests  3 passed | 1 skipped (4)\nJob succeeded\n' > "$TMP/f/trace.1814.txt"
MAXF=1 caso trace-vitest-analysis-skipped-global-recusado 5 "sem evidência de análise além do rodapé do runner" 10 0

# 11j19. Regressão B1 (R7): após reinício, falha obrigatória persistida no NDJSON impede aceite parcial, exige retry verde nas duas leituras e libera novo head
limpa
SINAIS_B1R7="$TMP/f/sinais-b1r7.ndjson"
mr_json "$SHA_A" 1190 "$SHA_A" failed
printf '[%s]\n' "$(job_obj 1901 unit failed false script_failure)" > "$TMP/f/jobs.json"
caso reinicio-b1-falha-inicial 1 "pipeline 1190 sha $SHA_A status failed" --sinais "$SINAIS_B1R7" 10 10
verifica reinicio-b1-gravou-sinal bash -c '[ "$(wc -l < "'"$SINAIS_B1R7"'")" -eq 1 ]'

# Reinício 1: MR success com somente check-quality (omite unit 1901) -> saída 5!
rm -f "$TMP/f/jobs.json" "$TMP/f/mr.json"
: > "$TMP/f/chamadas.txt"
mr_json "$SHA_A" 1190 "$SHA_A" success
printf '[%s]\n' "$(job_obj 1902 check-quality success false)" > "$TMP/f/jobs.json"
trace_ok trace.1902.txt
MAXF=1 caso reinicio-b1-parcial-sem-unit-nao-aceita 5 "com 1 job(s) obrigatório(s) falhado(s)/não resolvido(s)" --sinais "$SINAIS_B1R7" 10 10

# Reinício 2: 1ª leitura traz unit 1903 success, mas confirmação pós-trace omite unit 1903 -> saída 5!
rm -f "$TMP/f/jobs.json" "$TMP/f/jobs.1.json" "$TMP/f/jobs.2.json"
: > "$TMP/f/chamadas.txt"
printf '[%s,%s]\n' "$(job_obj 1903 unit success false)" "$(job_obj 1902 check-quality success false)" > "$TMP/f/jobs.1.json"
printf '[%s]\n' "$(job_obj 1902 check-quality success false)" > "$TMP/f/jobs.json"
MAXF=1 caso reinicio-b1-confirmacao-omite-unit-nao-aceita 5 "inconsistência" --sinais "$SINAIS_B1R7" 10 10

# Reinício 3: ambas leituras trazem unit 1903 success + check-quality 1902 success -> saída 0!
rm -f "$TMP/f/jobs.1.json"
: > "$TMP/f/chamadas.txt"
printf '[%s,%s]\n' "$(job_obj 1903 unit success false)" "$(job_obj 1902 check-quality success false)" > "$TMP/f/jobs.json"
caso reinicio-b1-retry-verde-confirmado-aceita 0 "pipeline 1190 sha $SHA_A status success check-quality success" --sinais "$SINAIS_B1R7" 10 10

# Reinício 4: novo head SHA_B / pipeline 1191 não é bloqueado pela falha de SHA_A -> saída 0!
: > "$TMP/f/chamadas.txt"
mr_json "$SHA_B" 1191 "$SHA_B" success
printf '[%s]\n' "$(job_obj 1910 check-quality success false)" > "$TMP/f/jobs.json"
trace_ok trace.1910.txt
caso reinicio-b1-novo-head-aceita 0 "pipeline 1191 sha $SHA_B status success check-quality success" --sinais "$SINAIS_B1R7" 10 10

# 11j20. Regressão S1 (R7): após reinício, ordinal preservado pelo NDJSON (501 transitória retried + 502 falha tentativa 2 -> 503 sem histórico vira tentativa 3)
limpa
SINAIS_S1R7="$TMP/f/sinais-s1r7.ndjson"
mr_json "$SHA_A" 1192 "$SHA_A" failed
printf '[%s,%s]\n' \
  "$(job_obj 2001 unit failed false runner_system_failure true)" \
  "$(job_obj 2002 unit failed false script_failure false)" > "$TMP/f/jobs.json"
caso reinicio-s1-grava-tentativa-2 1 "pipeline 1192 sha $SHA_A status failed" --sinais "$SINAIS_S1R7" 10 10
verifica reinicio-s1-linha-1-tentativa-2 bash -c 'sed -n 1p "'"$SINAIS_S1R7"'" | jq -e ".job_id == 2002 and .tentativa == 2" >/dev/null'

# Reinício com somente 2003 failed/script_failure (sem 2001 nem 2002) -> deve gravar job_id=2003, tentativa=3!
: > "$TMP/f/chamadas.txt"
printf '[%s]\n' "$(job_obj 2003 unit failed false script_failure false)" > "$TMP/f/jobs.json"
caso reinicio-s1-nova-falha-vira-tentativa-3 1 "pipeline 1192 sha $SHA_A status failed" --sinais "$SINAIS_S1R7" 10 10
verifica reinicio-s1-duas-linhas bash -c '[ "$(wc -l < "'"$SINAIS_S1R7"'")" -eq 2 ]'
verifica reinicio-s1-linha-2-tentativa-3 bash -c 'sed -n 2p "'"$SINAIS_S1R7"'" | jq -e ".job_id == 2003 and .tentativa == 3" >/dev/null'

# Outro reinício com 2003 não duplica
: > "$TMP/f/chamadas.txt"
caso reinicio-s1-sem-duplicar-2003 1 "pipeline 1192 sha $SHA_A status failed" --sinais "$SINAIS_S1R7" 10 10
verifica reinicio-s1-ainda-duas-linhas bash -c '[ "$(wc -l < "'"$SINAIS_S1R7"'")" -eq 2 ]'

# 11k. Log longo com evidência de análise efetiva -> saída 0 (sem SIGPIPE)
limpa
mr_json "$SHA_A" 1141 "$SHA_A" success
printf '[%s]\n' "$(job_obj 1352 check-quality success)" > "$TMP/f/jobs.json"
{
  printf 'Running with gitlab-runner\n🎯 Targets para quality check: [app]\n🔍 [Quality] Verificando: app\n'
  printf 'linha de compilacao ok\n%.0s' {1..20000}
  printf '✅ [Quality] OK: app\nJob succeeded\n'
} > "$TMP/f/trace.1352.txt"
caso trace-longo-com-analise 0 "pipeline 1141 sha $SHA_A status success check-quality success" 10 0

# 11l. Pipeline external_pull_request_event nunca aceita; erro HTTP 401/403 de acesso sai 5 na 1ª tentativa
limpa
mr_json "$SHA_A" 1142 "$SHA_A" success external_pull_request_event
caso pipeline-external-pr-event 3 "origem externa (external_pull_request_event)" 10 2

limpa
printf 'glab: 401 Unauthorized (HTTP 401)\n' > "$TMP/f/mr.erro"
caso mr-erro-acesso-401 5 "HTTP 401" 10 60
verifica mr-erro-acesso-401-uma-leitura bash -c '[ "$(wc -l < "'"$TMP/f/chamadas.txt"'")" -eq 1 ]'

# 12. Filtro --jobs-obrigatorios
limpa
SINAIS="$TMP/f/sinais-filtro.ndjson"
mr_json "$SHA_A" 1200 "$SHA_A" failed
printf '[%s,%s]\n' "$(job_obj 1401 outro-job failed false script_failure)" "$(job_obj 1402 check-quality failed false script_failure)" > "$TMP/f/jobs.json"
caso filtro-jobs-obrigatorios 1 "pipeline 1200 sha $SHA_A status failed check-quality failed" --sinais "$SINAIS" --jobs-obrigatorios check-quality 10
verifica filtro-so-check-quality bash -c '[ "$(wc -l < "'"$SINAIS"'")" -eq 1 ] && jq -e ".job == \"check-quality\"" "'"$SINAIS"'" >/dev/null'

# 13. Caractere de controle cru na descrição da MR não derruba jq
limpa
printf '{"iid":10,"project_id":42,"references":{"full":"grupo/app!10"},"sha":"%s","head_pipeline":{"id":1300,"sha":"%s","status":"success","source":"merge_request_event","web_url":"https://gitlab.example/grupo/app/-/pipelines/1300"},"description":"a\tb\001c"}\n' "$SHA_A" "$SHA_A" > "$TMP/f/mr.json"
printf '[%s]\n' "$(job_obj 1501 check-quality success)" > "$TMP/f/jobs.json"
trace_ok trace.1501.txt
caso controle-cru-mr 0 "pipeline 1300 sha $SHA_A status success check-quality success" 10

# 14. Validação de uso / ambiente -> saída 2
limpa
caso uso-sem-args 2 "uso:"
caso uso-mr-invalida 2 "uso:" abc
caso uso-limite-invalido 2 "uso:" 10 -1
caso uso-flag-desconhecida 2 "uso:" --desconhecida 10
INT=0 caso uso-intervalo-zero 2 "INTERVALO inválido" 10
caso uso-sinais-diretorio 2 "aponta para um diretório" --sinais "$TMP/f" 10

echo
if [ "$falhas" -eq 0 ]; then
  echo "todos os casos passaram"
else
  echo "$falhas caso(s) falharam"
  exit 1
fi
