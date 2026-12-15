#!/bin/bash
# Classifica o estado de um worker e executa retomada idempotente via Central (US #145).
#
# Distingue os 5 estados obrigatórios:
#   - entrega_valida       (saída 0)  relatório validado para SHA e rodada
#   - trabalhando          (saída 10) agente working — acompanhar sem reenviar prompt
#   - background_ativo     (saída 11) agente idle/done com testes/shell em background
#   - espera_decisao       (saída 12) pendência humana aberta na US
#   - ocioso_sem_relatorio -> revalida via `orq us retomada solicitar` e retoma a mesma sessão
#       0  entrega_valida (ou relatório apareceu no instante da retomada!)
#       0  retomado (prompt enviado uma única vez e confirmado na Central)
#      13  retomada_ja_em_andamento (concorrência ou reinício sem duplicar)
#      14  impedimento (pane sumiu, blocked, reserva inválida, limite de tentativas ou falha no envio;
#                       não bloqueia outras US)
#       2  uso / ambiente
#
# Uso:
#   retomar-worker.sh --agente <nome> --relatorio <caminho> --us <ref> --rodada <n>
#                     --chave <chave> [--sha <sha>] [--inicio-epoch <ts>] [--onda <id>]
#                     [--reserva <id>] [--geracao <g>] [--pane <pane_id>]
#                     [--modo automatica|manual] [--motivo <texto>]
#                     [--fim-testes <rfc3339>] [--max-tentativas <n>]
#                     [--prompt <texto>] [--timeout-ms <ms>] [--dry-run]

set -euo pipefail

AQUI=$(cd "${BASH_SOURCE[0]%/*}" && pwd)
WORKERS="$AQUI/herdr-workers.sh"
VALIDAR="$AQUI/validar-relatorio.py"

AGENTE=""
RELATORIO=""
US=""
RODADA=""
CHAVE=""
SHA=""
INICIO_EPOCH=0
ONDA=""
RESERVA=""
GERACAO=""
PANE=""
MODO="automatica"
MOTIVO="ocioso_apos_background"
FIM_TESTES=""
MAX_TENTATIVAS=2
PROMPT=""
TIMEOUT_MS=60000
DRY_RUN=0

emitir() {
  local estado="$1" acao="$2" resumo="$3"
  shift 3
  jq -cn --arg estado "$estado" --arg acao "$acao" --arg resumo "$resumo" "$@" \
    '{estado: $estado, acao: $acao, resumo: $resumo} + (
       [$ARGS.named | to_entries[] | select(.key != "estado" and .key != "acao" and .key != "resumo")]
       | from_entries)'
}

uso() {
  emitir uso uso "$1"
  exit 2
}

while [ $# -gt 0 ]; do
  case "$1" in
    --agente) AGENTE="${2:-}"; shift 2 ;;
    --relatorio) RELATORIO="${2:-}"; shift 2 ;;
    --us) US="${2:-}"; shift 2 ;;
    --rodada) RODADA="${2:-}"; shift 2 ;;
    --chave) CHAVE="${2:-}"; shift 2 ;;
    --sha) SHA="${2:-}"; shift 2 ;;
    --inicio-epoch) INICIO_EPOCH="${2:-0}"; shift 2 ;;
    --onda) ONDA="${2:-}"; shift 2 ;;
    --reserva) RESERVA="${2:-}"; shift 2 ;;
    --geracao) GERACAO="${2:-}"; shift 2 ;;
    --pane) PANE="${2:-}"; shift 2 ;;
    --modo) MODO="${2:-automatica}"; shift 2 ;;
    --motivo) MOTIVO="${2:-ocioso_apos_background}"; shift 2 ;;
    --fim-testes) FIM_TESTES="${2:-}"; shift 2 ;;
    --max-tentativas) MAX_TENTATIVAS="${2:-2}"; shift 2 ;;
    --prompt) PROMPT="${2:-}"; shift 2 ;;
    --timeout-ms) TIMEOUT_MS="${2:-60000}"; shift 2 ;;
    --dry-run) DRY_RUN=1; shift ;;
    -h|--help)
      awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"
      exit 0 ;;
    *) uso "opção desconhecida: $1" ;;
  esac
done

[ -n "$AGENTE" ] || uso "falta --agente"
[ -n "$RELATORIO" ] || uso "falta --relatorio"
[ -n "$US" ] || uso "falta --us"
[[ "$RODADA" =~ ^[0-9]+$ ]] && [ "$RODADA" -ge 1 ] || uso "--rodada deve ser inteiro >= 1"
[ -n "$CHAVE" ] || uso "falta --chave"

for cmd in jq python3 orq; do
  command -v "$cmd" >/dev/null 2>&1 || uso "falta $cmd no PATH"
done
[ -x "$WORKERS" ] || uso "falta $WORKERS"
[ -f "$VALIDAR" ] || uso "falta $VALIDAR"

validar_rel() {
  local args=(--arquivo "$RELATORIO" --rodada "$RODADA")
  [ -n "$SHA" ] && args+=(--sha "$SHA")
  [ "$INICIO_EPOCH" -gt 0 ] && args+=(--inicio-epoch "$INICIO_EPOCH")
  python3 "$VALIDAR" "${args[@]}"
}

# 1. Conferência inicial do relatório (SHA, rodada, completude, data)
rel_out=""
rel_rc=0
rel_out=$(validar_rel 2>/dev/null) || rel_rc=$?
if [ "$rel_rc" -eq 0 ]; then
  emitir entrega_valida liberar_revisao "relatório válido para rodada $RODADA" \
    --arg agente "$AGENTE" --arg us "$US" --argjson relatorio "$rel_out"
  exit 0
fi
rel_motivo=$(jq -r '.motivo // "invalido"' <<<"${rel_out:-{}}" 2>/dev/null || echo "invalido")

# 2. Estado do agente no Herdr
cod=0
"$WORKERS" estado "$AGENTE" >/dev/null 2>&1 || cod=$?
st=""
case "$cod" in
  0) st=working ;;
  10) st=idle ;;
  11) st=blocked ;;
  12) st=done ;;
  13) st=sumiu ;;
  *) st=falhou ;;
esac

if [ "$st" = "working" ]; then
  emitir trabalhando aguardar "agente $AGENTE está working; acompanhar sem reenviar prompt" \
    --arg agente "$AGENTE" --arg us "$US" --arg relatorio_motivo "$rel_motivo"
  exit 10
fi

# 3. Processos em segundo plano (testes/Monitor) enquanto idle/done
bg=0
if [ "$st" = "idle" ] || [ "$st" = "done" ]; then
  f_rc=0
  f_out=$("$WORKERS" filhos "$AGENTE" 2>/dev/null) || f_rc=$?
  if [ "$f_rc" -eq 10 ]; then
    bg=1
    emitir background_ativo aguardar "agente $AGENTE ($st) tem processo em segundo plano; acompanhar sem reenviar prompt" \
      --arg agente "$AGENTE" --arg us "$US" --arg relatorio_motivo "$rel_motivo" --argjson filhos "$(jq -c '.filhos // []' <<<"$f_out")"
    exit 11
  fi
fi

# 4. Espera por decisão humana (pendência aberta na Central)
if [ -n "$ONDA" ]; then
  if pend_json=$(orq pend list --abertas --onda "$ONDA" --output json 2>/dev/null); then
    tem_pend=$(jq --arg us "$US" '[.[] | select((.us // "") == $us and (.estado // "") == "aberta")] | length' <<<"$pend_json" 2>/dev/null || echo 0)
    if [ "$tem_pend" -gt 0 ]; then
      emitir espera_decisao aguardar_decisao "US $US possui $tem_pend pendência(s) humana(s) aberta(s)" \
        --arg agente "$AGENTE" --arg us "$US" --argjson pendencias_abertas "$tem_pend"
      exit 12
    fi
  fi
fi

# 5. Revalidação transacional e reivindicação idempotente na Central (`orq`)
sol_args=(us retomada solicitar "$US" --chave "$CHAVE" --rodada "$RODADA" --modo "$MODO" --motivo "$MOTIVO" --status-pane "$st" --max-tentativas "$MAX_TENTATIVAS" --output json)
[ -n "$RESERVA" ] && sol_args+=(--reserva "$RESERVA")
[ -n "$GERACAO" ] && sol_args+=(--geracao "$GERACAO")
[ -n "$PANE" ] && sol_args+=(--pane "$PANE")
[ -n "$SHA" ] && sol_args+=(--sha "$SHA")
[ -n "$FIM_TESTES" ] && sol_args+=(--fim-testes "$FIM_TESTES")

sol_out=""
if ! sol_out=$(orq "${sol_args[@]}" 2>&1); then
  emitir ocioso_sem_relatorio impedimento "falha ao solicitar retomada na Central" \
    --arg agente "$AGENTE" --arg us "$US" --arg erro "$sol_out" --argjson bloqueia_apenas_us true
  exit 14
fi

acao=$(jq -r '.acao // ""' <<<"$sol_out")
autorizada=$(jq -r '.autorizada // false' <<<"$sol_out")

case "$acao" in
  relatorio_ja_disponivel)
    emitir entrega_valida liberar_revisao "Central indicou relatório já disponível" \
      --arg agente "$AGENTE" --arg us "$US" --argjson central "$sol_out"
    exit 0 ;;
  aguardar_trabalho)
    emitir trabalhando aguardar "Central indicou trabalho ativo" \
      --arg agente "$AGENTE" --arg us "$US" --argjson central "$sol_out"
    exit 10 ;;
  aguardar_decisao)
    emitir espera_decisao aguardar_decisao "Central indicou pendência humana aberta para $US" \
      --arg agente "$AGENTE" --arg us "$US" --argjson central "$sol_out"
    exit 12 ;;
  ja_registrada|ja_em_andamento)
    emitir ocioso_sem_relatorio "$acao" "retomada já registrada/em andamento; nenhuma duplicata enviada" \
      --arg agente "$AGENTE" --arg us "$US" --argjson central "$sol_out"
    exit 13 ;;
  impedimento)
    imp=$(jq -r '.impedimento // "impedimento"' <<<"$sol_out")
    emitir ocioso_sem_relatorio impedimento "retomada impedida ($imp); demais US seguem em execução" \
      --arg agente "$AGENTE" --arg us "$US" --arg impedimento "$imp" --argjson bloqueia_apenas_us true --argjson central "$sol_out"
    exit 14 ;;
esac

if [ "$autorizada" != "true" ]; then
  emitir ocioso_sem_relatorio impedimento "retomada não autorizada ($acao)" \
    --arg agente "$AGENTE" --arg us "$US" --argjson bloqueia_apenas_us true --argjson central "$sol_out"
  exit 14
fi

# 6. Última revalidação no INSTANTE DA RETOMADA (se o relatório apareceu agora, não envia prompt!)
rel_out2=""
if rel_out2=$(validar_rel 2>/dev/null); then
  orq us retomada atualizar "$US" --chave "$CHAVE" --status evitada_relatorio --output json >/dev/null 2>&1 || true
  emitir entrega_valida evitada_por_relatorio "relatório válido apareceu no instante da retomada; prompt não enviado" \
    --arg agente "$AGENTE" --arg us "$US" --argjson relatorio "$rel_out2"
  exit 0
fi

if [ "$DRY_RUN" -eq 1 ]; then
  emitir ocioso_sem_relatorio dry_run "retomada autorizada em dry-run" \
    --arg agente "$AGENTE" --arg us "$US" --argjson central "$sol_out"
  exit 0
fi

# 7. Envio único do prompt na mesma sessão
if [ -z "$PROMPT" ]; then
  PROMPT="As tarefas em segundo plano encerraram e o relatório válido da rodada R${RODADA} ainda não foi gravado em ${RELATORIO}. Colete o resultado final, valide o SHA ${SHA:-atual} e conclua a entrega gravando o relatório completo."
fi

p_rc=0
p_out=$("$WORKERS" prompt "$AGENTE" "$PROMPT" --timeout "$TIMEOUT_MS" 2>&1) || p_rc=$?
if [ "$p_rc" -eq 0 ]; then
  orq us retomada atualizar "$US" --chave "$CHAVE" --status enviada --output json >/dev/null 2>&1 || true
  emitir ocioso_sem_relatorio retomado "sessão $AGENTE retomada com sucesso (chave $CHAVE)" \
    --arg agente "$AGENTE" --arg us "$US" --arg chave "$CHAVE" --argjson envio "$p_out"
  exit 0
fi

# Falha ao enviar prompt (pane sumiu, blocked, erro) -> registra impedimento sem travar outras US
imp_envio=$(jq -r '.sinal // "falha_envio"' <<<"$p_out" 2>/dev/null || echo "falha_envio")
orq us retomada atualizar "$US" --chave "$CHAVE" --status impedida --impedimento "falha_prompt:${imp_envio}" --output json >/dev/null 2>&1 || true
emitir ocioso_sem_relatorio impedimento "falha ao retomar sessão $AGENTE ($imp_envio); impedimento registrado e demais US seguem" \
  --arg agente "$AGENTE" --arg us "$US" --arg impedimento "falha_prompt:${imp_envio}" --argjson bloqueia_apenas_us true
exit 14
