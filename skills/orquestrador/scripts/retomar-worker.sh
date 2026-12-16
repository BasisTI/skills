#!/bin/bash
# Classifica o estado de um worker e executa retomada idempotente via Central (US #145).
#
# Distingue os 5 estados obrigatórios:
#   - entrega_valida       (saída 0)  relatório validado para SHA e rodada
#   - trabalhando          (saída 10) agente working — acompanhar sem reenviar prompt
#   - background_ativo     (saída 11) agente idle/done com testes/shell em background
#   - espera_decisao       (saída 12) pendência humana ou decisão de classe aberta na US
#   - ocioso_sem_relatorio -> revalida via `orq us retomada solicitar` e retoma a mesma sessão
#       0  entrega_valida (ou relatório apareceu no instante da retomada!)
#       0  retomado (prompt enviado uma única vez e confirmado na Central)
#      13  retomada_ja_em_andamento / reconciliacao_pendente (sem duplicar!)
#      14  impedimento (pane divergente/sumido/blocked, leitura incerta de filhos, reserva inválida,
#                       limite de tentativas ou falha comprovada antes do envio; não bloqueia outras US)
#      15  envio_incerto (timeout sem confirmação: trava mantida como 'incerta' até reconciliação)
#       2  uso / ambiente
#
# Uso:
#   retomar-worker.sh --agente <nome> --relatorio <caminho> --us <ref> --rodada <n>
#                     --chave <chave> [--sha <sha>] [--papel <papel>] [--inicio-epoch <ts>]
#                     [--onda <id>] [--despacho <id do despacho_controle>] [--reserva <id>] [--geracao <g>] [--pane <pane_id>]
#                     [--modo automatica|manual] [--motivo <texto>]
#                     [--fim-testes <rfc3339>] [--max-tentativas <n>]
#                     [--reconciliar-anterior] [--prompt <texto>] [--timeout-ms <ms>] [--dry-run]

set -euo pipefail

AQUI=$(cd "${BASH_SOURCE[0]%/*}" && pwd)
WORKERS="$AQUI/herdr-workers.sh"
VALIDAR="$AQUI/validar-relatorio.py"

AGENTE=""
RELATORIO=""
US=""
RODADA=""
PAPEL=""
CHAVE=""
SHA=""
PR_URL=""
INICIO_EPOCH=0
ONDA=""
DESPACHO=""
RESERVA=""
GERACAO=""
PANE=""
MODO="automatica"
MOTIVO="ocioso_apos_background"
FIM_TESTES=""
MAX_TENTATIVAS=2
RECONCILIAR_ANT=0
PROVA_NAO_ENVIO=""
DECISAO_HUMANA=""
PROMPT=""
TIMEOUT_MS=60000
PENDENCIAS_DIR=""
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
    --papel) PAPEL="${2:-}"; shift 2 ;;
    --chave) CHAVE="${2:-}"; shift 2 ;;
    --sha) SHA="${2:-}"; shift 2 ;;
    --pr) PR_URL="${2:-}"; shift 2 ;;
    --inicio-epoch) INICIO_EPOCH="${2:-0}"; shift 2 ;;
    --onda) ONDA="${2:-}"; shift 2 ;;
    --despacho) DESPACHO="${2:-}"; shift 2 ;;
    --reserva) RESERVA="${2:-}"; shift 2 ;;
    --geracao) GERACAO="${2:-}"; shift 2 ;;
    --pane) PANE="${2:-}"; shift 2 ;;
    --modo) MODO="${2:-automatica}"; shift 2 ;;
    --motivo) MOTIVO="${2:-ocioso_apos_background}"; shift 2 ;;
    --fim-testes) FIM_TESTES="${2:-}"; shift 2 ;;
    --max-tentativas) MAX_TENTATIVAS="${2:-2}"; shift 2 ;;
    --reconciliar-anterior) RECONCILIAR_ANT=1; shift ;;
    --prova-nao-envio) PROVA_NAO_ENVIO="${2:-}"; shift 2 ;;
    --decisao-humana) DECISAO_HUMANA="${2:-}"; shift 2 ;;
    --prompt) PROMPT="${2:-}"; shift 2 ;;
    --timeout-ms) TIMEOUT_MS="${2:-60000}"; shift 2 ;;
    --pendencias-dir) PENDENCIAS_DIR="${2:-}"; shift 2 ;;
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
  if [ -n "$PR_URL" ]; then
    args+=(--pr "$PR_URL")
  elif [[ "$US" == */* ]]; then
    args+=(--repo "${US%%/*}")
  fi
  [ "$INICIO_EPOCH" -gt 0 ] && args+=(--inicio-epoch "$INICIO_EPOCH")
  python3 "$VALIDAR" "${args[@]}"
}

tem_pendencia_aberta() {
  local p_args=(pend list --abertas --output json)
  [ -n "$ONDA" ] && p_args+=(--onda "$ONDA")
  local pend_json
  if pend_json=$(orq "${p_args[@]}" 2>/dev/null); then
    jq --arg us "$US" '[.[] | select((.us // "") == $us and ((.estado // "") == "aberta" or (.aberta == true and (.respondida_em // "") == "")))] | length' <<<"$pend_json" 2>/dev/null || echo 0
  else
    echo 0
  fi
}

consultar_status_central() {
  local lst
  if lst=$(orq us retomada listar "$US" --rodada "$RODADA" --output json 2>/dev/null); then
    local st_real
    st_real=$(jq -r --arg ch "$CHAVE" '[.[] | select(.chave == $ch)][0].status // ""' <<<"$lst" 2>/dev/null || true)
    if [ -n "$st_real" ]; then
      echo "$st_real"
      return 0
    fi
  fi
  echo "desconhecido"
}

# S10 R12: toda recusa anterior ao envio só é anunciada depois de confirmar o estado gravado na Central.
# registrar_recusa grava o status pedido e confere a resposta; se a resposta falhou ou se perdeu,
# relê o estado real (`orq us retomada listar`). REC_OK=1 só quando o status gravado é o pedido.
REC_OK=0
REC_ESTADO=""
REC_ERRO=""
registrar_recusa() {
  local status_alvo="$1"
  shift
  local out rc=0
  out=$(orq us retomada atualizar "$US" --chave "$CHAVE" --status "$status_alvo" "$@" --output json 2>&1) || rc=$?
  REC_ERRO=""
  REC_ESTADO=""
  if [ "$rc" -eq 0 ]; then
    REC_ESTADO=$(jq -r '.status // ""' <<<"$out" 2>/dev/null || true)
  else
    REC_ERRO="$out"
  fi
  if [ "$REC_ESTADO" != "$status_alvo" ]; then
    REC_ESTADO=$(consultar_status_central 2>/dev/null || true)
  fi
  if [ "$REC_ESTADO" = "$status_alvo" ]; then
    REC_OK=1
  else
    REC_OK=0
  fi
}

# recusar_e_emitir <saída> <status> <estado> <ação> <resumo> <args do atualizar...> -- <args do emitir...>
# Com a gravação confirmada, emite a recusa original com trava_liberada=true. Sem confirmação, emite
# falha_liberacao_pre_envio (trava_liberada=false, estado_central lido) e sai com 14: o texto nunca
# anuncia liberação que a Central não confirmou.
recusar_e_emitir() {
  local rc_saida="$1" status_alvo="$2" estado="$3" acao="$4" resumo="$5"
  shift 5
  local upd=()
  while [ $# -gt 0 ] && [ "$1" != "--" ]; do
    upd+=("$1")
    shift
  done
  [ $# -gt 0 ] && shift
  registrar_recusa "$status_alvo" "${upd[@]}"
  if [ "$REC_OK" -eq 1 ]; then
    emitir "$estado" "$acao" "$resumo" "$@" --arg estado_central "$REC_ESTADO" --argjson trava_liberada true
    exit "$rc_saida"
  fi
  emitir "$estado" falha_liberacao_pre_envio "$resumo; a Central não confirmou o registro como $status_alvo (estado=${REC_ESTADO:-desconhecido}) e a tentativa pode continuar travada até reconciliação" \
    "$@" --arg estado_central "${REC_ESTADO:-desconhecido}" --arg status_pedido "$status_alvo" --arg erro_central "$REC_ERRO" --argjson trava_liberada false
  exit 14
}

# 1. Conferência inicial do relatório (SHA, rodada, PR, completude, data)
rel_out=""
rel_rc=0
rel_out=$(validar_rel 2>/dev/null) || rel_rc=$?
if [ "$rel_rc" -eq 0 ]; then
  # O10 + S1 R6: propaga PR, SHA (efetivo ou extraído do relatório) e versão da entrega à Central!
  if [ "$DRY_RUN" -eq 0 ]; then
    sha_rel=$(jq -r '.sha_encontrado // ""' <<<"$rel_out" 2>/dev/null || true)
    ver_rel=$(jq -r '.versao_encontrada // ""' <<<"$rel_out" 2>/dev/null || true)
    sha_efetivo="${SHA:-$sha_rel}"
    rel_sol_args=(us retomada solicitar "$US" --chave "${CHAVE}-rel" --rodada "$RODADA" --relatorio-valido --output json)
    [ -n "$PR_URL" ] && rel_sol_args+=(--pr "$PR_URL")
    [ -n "$sha_efetivo" ] && rel_sol_args+=(--sha "$sha_efetivo")
    [[ "$ver_rel" =~ ^[0-9]+$ ]] && [ "$ver_rel" -ge 1 ] && rel_sol_args+=(--versao-entrega "$ver_rel")
    rel_sol_rc=0
    rel_sol_out=$(orq "${rel_sol_args[@]}" 2>&1) || rel_sol_rc=$?
    if [ "$rel_sol_rc" -ne 0 ]; then
      emitir entrega_valida erro_central "relatório válido localmente mas falha ao confirmar entrega na Central (código $rel_sol_rc); revisão suspensa" \
        --arg agente "$AGENTE" --arg us "$US" --arg erro_central "$rel_sol_out" --argjson relatorio "$rel_out" --argjson bloqueia_apenas_us true
      exit 14
    fi
    rel_sol_acao=$(jq -r '.acao // ""' <<<"$rel_sol_out" 2>/dev/null || true)
    if [ "$rel_sol_acao" = "entrega_incompativel" ]; then
      rel_sol_imp=$(jq -r '.impedimento // "entrega_incompativel_com_tentativa"' <<<"$rel_sol_out" 2>/dev/null || echo "entrega_incompativel_com_tentativa")
      emitir entrega_valida entrega_incompativel "relatório local incompatível com a entrega esperada pela Central ($rel_sol_imp); revisão não liberada" \
        --arg agente "$AGENTE" --arg us "$US" --arg impedimento "$rel_sol_imp" --argjson relatorio "$rel_out" --argjson central "$rel_sol_out" --argjson bloqueia_apenas_us true
      exit 14
    fi
  else
    # O10 R12: a simulação também confere a entrega na Central (consulta somente leitura), para não
    # indicar liberar_revisao a uma versão que a execução real recusaria.
    sha_rel=$(jq -r '.sha_encontrado // ""' <<<"$rel_out" 2>/dev/null || true)
    ver_rel=$(jq -r '.versao_encontrada // ""' <<<"$rel_out" 2>/dev/null || true)
    sha_efetivo="${SHA:-$sha_rel}"
    rel_dry_args=(us retomada solicitar "$US" --chave "${CHAVE}-rel" --rodada "$RODADA" --relatorio-valido --dry-run --output json)
    [ -n "$PR_URL" ] && rel_dry_args+=(--pr "$PR_URL")
    [ -n "$sha_efetivo" ] && rel_dry_args+=(--sha "$sha_efetivo")
    [[ "$ver_rel" =~ ^[0-9]+$ ]] && [ "$ver_rel" -ge 1 ] && rel_dry_args+=(--versao-entrega "$ver_rel")
    rel_dry_rc=0
    rel_dry_out=$(orq "${rel_dry_args[@]}" 2>&1) || rel_dry_rc=$?
    if [ "$rel_dry_rc" -ne 0 ]; then
      emitir entrega_valida erro_central "relatório válido localmente mas a simulação não conseguiu conferir a entrega na Central (código $rel_dry_rc); revisão não liberada" \
        --arg agente "$AGENTE" --arg us "$US" --arg erro_central "$rel_dry_out" --argjson relatorio "$rel_out" --argjson bloqueia_apenas_us true --argjson dry_run true
      exit 14
    fi
    if [ "$(jq -r '.acao // ""' <<<"$rel_dry_out" 2>/dev/null || true)" = "entrega_incompativel" ]; then
      rel_dry_imp=$(jq -r '.impedimento // "entrega_incompativel_com_tentativa"' <<<"$rel_dry_out" 2>/dev/null || echo "entrega_incompativel_com_tentativa")
      emitir entrega_valida entrega_incompativel "simulação: relatório local incompatível com a entrega vigente na Central ($rel_dry_imp); revisão não seria liberada" \
        --arg agente "$AGENTE" --arg us "$US" --arg impedimento "$rel_dry_imp" --argjson relatorio "$rel_out" --argjson central "$rel_dry_out" --argjson bloqueia_apenas_us true --argjson dry_run true
      exit 14
    fi
  fi
  emitir entrega_valida liberar_revisao "relatório válido para rodada $RODADA" \
    --arg agente "$AGENTE" --arg us "$US" --argjson relatorio "$rel_out"
  exit 0
fi
rel_motivo=$(jq -r '.motivo // "invalido"' <<<"${rel_out:-{}}" 2>/dev/null || echo "invalido")

# 2. Estado, pane e sessão reais do agente no Herdr (S2: valida identidade do pane e da sessão!)
cod=0
est_json=$("$WORKERS" estado "$AGENTE" 2>/dev/null) || cod=$?
st=""
pane_obs=$(jq -r '.pane // ""' <<<"${est_json:-{}}" 2>/dev/null || true)
sessao_obs=$(jq -r '.sessao // ""' <<<"${est_json:-{}}" 2>/dev/null || true)
sessao_alvo="$sessao_obs"
case "$cod" in
  0) st=working ;;
  10) st=idle ;;
  11) st=blocked ;;
  12) st=done ;;
  13) st=sumiu ;;
  *) st=falhou ;;
esac

atualizar_observacao() {
  local vig_args vig_rc vig_out
  # Se a pendência aberta é a intervenção deste despacho, reapresenta o despacho à Central só
  # para gravar a sessão vigente (nunca cria intervenção nova) antes de esperar. A Central atualiza o
  # vínculo e o texto da pendência; a sessão da abertura fica como evidência histórica.
  int_vig_json='{}'
  if [ "$DRY_RUN" -eq 0 ] && [[ "$DESPACHO" =~ ^[0-9]+$ ]] && [ "$DESPACHO" -gt 0 ]; then
    vig_args=(us retomada intervencao --despacho "$DESPACHO" --somente-existente --us "$US" --rodada "$RODADA" --output json)
    [ -n "$RESERVA" ] && vig_args+=(--reserva "$RESERVA")
    [ -n "$pane_obs" ] && vig_args+=(--pane "$pane_obs")
    [ -n "$sessao_obs" ] && vig_args+=(--sessao "$sessao_obs")
    [ -n "$RELATORIO" ] && vig_args+=(--relatorio "$RELATORIO")
    [ -n "$SHA" ] && vig_args+=(--sha "$SHA")
    vig_rc=0
    vig_out=$(orq "${vig_args[@]}" 2>&1) || vig_rc=$?
    if [ "$vig_rc" -eq 0 ] && jq -e 'type == "object"' >/dev/null 2>&1 <<<"$vig_out"; then
      int_vig_json=$(jq -c '{pendencia_chave, pane_id, estado, sessao_observada, sessao_abertura, sessao_atualizada, vigente}' <<<"$vig_out" 2>/dev/null || echo '{}')
    else
      int_vig_json=$(jq -cn --arg erro "$vig_out" --argjson rc "$vig_rc" '{erro: $erro, rc: $rc}')
    fi
  fi
}

if [ "$st" = "working" ]; then
  atualizar_observacao
  emitir trabalhando aguardar "agente $AGENTE está working; acompanhar sem reenviar prompt" \
    --arg agente "$AGENTE" --arg us "$US" --arg pane "$pane_obs" --arg relatorio_motivo "$rel_motivo"
  exit 10
fi

# S2 variante 1: se --pane foi informado e o pane real do agente no Herdr diverge (ou está vazio),
# registra impedimento na Central (se não dry-run) e recusa envio!
if [ -n "$PANE" ] && [ "$st" != "sumiu" ] && [ "$st" != "falhou" ]; then
  if [ -z "$pane_obs" ] || [ "$pane_obs" != "$PANE" ]; then
    atualizar_observacao
    if [ "$DRY_RUN" -eq 0 ]; then
      imp_args=(us retomada solicitar "$US" --chave "$CHAVE" --rodada "$RODADA" --modo "$MODO" --motivo "pane_divergente_herdr" --status-pane falhou --pane "${pane_obs:-$PANE}" --max-tentativas "$MAX_TENTATIVAS" --output json)
      [ -n "$RESERVA" ] && imp_args+=(--reserva "$RESERVA")
      [ -n "$GERACAO" ] && imp_args+=(--geracao "$GERACAO")
      orq "${imp_args[@]}" >/dev/null 2>&1 || true
    fi
    emitir ocioso_sem_relatorio impedimento "pane observado no Herdr (${pane_obs:-vazio}) diverge do pane autorizado ($PANE); nenhum prompt enviado" \
      --arg agente "$AGENTE" --arg us "$US" --arg pane_esperado "$PANE" --arg pane_observado "$pane_obs" --arg impedimento "pane_divergente_herdr" --argjson bloqueia_apenas_us true
    exit 14
  fi
fi

# S2: fixa o pane alvo efetivo (mesmo quando --pane foi omitido) para detectar mudança de alvo antes do envio!
pane_alvo="${PANE:-$pane_obs}"

# 3. Processos em segundo plano (S2 variante 2: exige observação positiva sem_filhos; erro de leitura = incerteza!)
if [ "$st" = "idle" ] || [ "$st" = "done" ]; then
  f_rc=0
  f_out=$("$WORKERS" filhos "$AGENTE" 2>/dev/null) || f_rc=$?
  if [ "$f_rc" -eq 10 ]; then
    atualizar_observacao
    emitir background_ativo aguardar "agente $AGENTE ($st) tem processo em segundo plano; acompanhar sem reenviar prompt" \
      --arg agente "$AGENTE" --arg us "$US" --arg relatorio_motivo "$rel_motivo" --argjson filhos "$(jq -c '.filhos // []' <<<"$f_out")"
    exit 11
  elif [ "$f_rc" -ne 0 ]; then
    atualizar_observacao
    if [ "$DRY_RUN" -eq 0 ]; then
      imp_args=(us retomada solicitar "$US" --chave "$CHAVE" --rodada "$RODADA" --modo "$MODO" --motivo "observacao_filhos_incerta" --status-pane falhou --max-tentativas "$MAX_TENTATIVAS" --output json)
      [ -n "$RESERVA" ] && imp_args+=(--reserva "$RESERVA")
      [ -n "$GERACAO" ] && imp_args+=(--geracao "$GERACAO")
      [ -n "$pane_alvo" ] && imp_args+=(--pane "$pane_alvo")
      orq "${imp_args[@]}" >/dev/null 2>&1 || true
    fi
    emitir ocioso_sem_relatorio impedimento "observação de processos em segundo plano falhou (código $f_rc); retomada bloqueada por incerteza" \
      --arg agente "$AGENTE" --arg us "$US" --arg impedimento "observacao_filhos_incerta" --argjson bloqueia_apenas_us true
    exit 14
  fi
fi

# 4. Espera por decisão humana (pendência aberta na Central)
tem_pend=$(tem_pendencia_aberta)
if [ "$tem_pend" -gt 0 ]; then
  atualizar_observacao
  sessao_vigente=$(jq -c --arg pane "$pane_obs" --arg sessao "$sessao_obs" '
    if .vigente and .estado == "aberta" and .pane_id == $pane and $pane != "" and
       .sessao_observada == $sessao and $sessao != "" then $sessao else null end' <<<"$int_vig_json")
  emitir espera_decisao aguardar_decisao "US $US possui $tem_pend pendência(s) humana(s) aberta(s)" \
    --arg agente "$AGENTE" --arg us "$US" --argjson pendencias_abertas "$tem_pend" --argjson sessao_vigente "$sessao_vigente" --argjson intervencao "$int_vig_json"
  exit 12
fi

# 4.5. P2 Opção 1 (S2/S8/S9 R9): garantia atômica de sessão no transporte ANTES de autorizar/transmitir!
# Preserva detecção, relatórios, pendências, reconciliação e outras US.
# Se a sessão é ausente OU o transporte Herdr não suporta --session-id atomicamente:
# - Com --reconciliar-anterior: usa --somente-reconciliar (persiste reconciliação da tentativa anterior
#   pelo titular, respeitando limite e decisão, SEM abrir nova tentativa nem gastar orçamento!).
# - Sem --reconciliar-anterior: usa --dry-run (somente leitura).
# - Quando caberia novo envio, registra a intervenção diretamente pelo ID do despacho.
if [ "$DRY_RUN" -eq 0 ]; then
  transporte_ok=0
  "$WORKERS" suporta-sessao >/dev/null 2>&1 && transporte_ok=1 || transporte_ok=0
  if [ -z "$sessao_alvo" ] || [ "$transporte_ok" -ne 1 ]; then
    motivo_p2="transporte_sem_garantia_sessao"
    [ -z "$sessao_alvo" ] && motivo_p2="sessao_ausente"
    pane_envio_dry="${pane_obs:-$PANE}"
    if [ "$RECONCILIAR_ANT" -eq 1 ]; then
      dry_args=(us retomada solicitar "$US" --chave "$CHAVE" --rodada "$RODADA" --modo "$MODO" --motivo "$MOTIVO" --status-pane "$st" --max-tentativas "$MAX_TENTATIVAS" --somente-reconciliar --reconciliar-anterior --output json)
    else
      dry_args=(us retomada solicitar "$US" --chave "$CHAVE" --rodada "$RODADA" --modo "$MODO" --motivo "$MOTIVO" --status-pane "$st" --max-tentativas "$MAX_TENTATIVAS" --dry-run --output json)
    fi
    [ -n "$PAPEL" ] && dry_args+=(--papel "$PAPEL")
    [ -n "$DESPACHO" ] && dry_args+=(--despacho "$DESPACHO")
    [ -n "$RESERVA" ] && dry_args+=(--reserva "$RESERVA")
    [ -n "$GERACAO" ] && dry_args+=(--geracao "$GERACAO")
    [ -n "$pane_envio_dry" ] && dry_args+=(--pane "$pane_envio_dry")
    [ -n "$sessao_alvo" ] && dry_args+=(--sessao "$sessao_alvo")
    [ -n "$PR_URL" ] && dry_args+=(--pr "$PR_URL")
    [ -n "$SHA" ] && dry_args+=(--sha "$SHA")
    [ -n "$FIM_TESTES" ] && dry_args+=(--fim-testes "$FIM_TESTES")
    [ -n "$PROVA_NAO_ENVIO" ] && dry_args+=(--prova-nao-envio "$PROVA_NAO_ENVIO")
    [ -n "$DECISAO_HUMANA" ] && dry_args+=(--decisao-humana "$DECISAO_HUMANA")
    dry_out=""
    if ! dry_out=$(orq "${dry_args[@]}" 2>&1); then
      emitir ocioso_sem_relatorio impedimento "falha ao validar/reconciliar retomada na Central" \
        --arg agente "$AGENTE" --arg us "$US" --arg erro "$dry_out" --argjson bloqueia_apenas_us true
      exit 14
    fi
    dry_acao=$(jq -r '.acao // ""' <<<"$dry_out")
    case "$dry_acao" in
      relatorio_ja_disponivel)
        emitir entrega_valida liberar_revisao "Central indicou relatório já disponível" \
          --arg agente "$AGENTE" --arg us "$US" --argjson central "$dry_out"
        exit 0 ;;
      aguardar_trabalho)
        emitir trabalhando aguardar "Central indicou trabalho ativo" \
          --arg agente "$AGENTE" --arg us "$US" --argjson central "$dry_out"
        exit 10 ;;
      aguardar_decisao)
        emitir espera_decisao aguardar_decisao "Central indicou pendência ou decisão aberta para $US" \
          --arg agente "$AGENTE" --arg us "$US" --argjson central "$dry_out"
        exit 12 ;;
      ja_registrada|ja_em_andamento|reconciliacao_pendente)
        emitir ocioso_sem_relatorio "$dry_acao" "retomada já registrada/em andamento ou pendente de reconciliação; nenhuma duplicata enviada" \
          --arg agente "$AGENTE" --arg us "$US" --argjson central "$dry_out"
        exit 13 ;;
      impedimento|entrega_incompativel)
        imp=$(jq -r '.impedimento // "impedimento"' <<<"$dry_out")
        emitir ocioso_sem_relatorio "$dry_acao" "retomada impedida ($imp); demais US seguem em execução" \
          --arg agente "$AGENTE" --arg us "$US" --arg impedimento "$imp" --argjson bloqueia_apenas_us true --argjson central "$dry_out"
        exit 14 ;;
    esac
    # S8 R11 (TG-145#P3 Opção 1A): Central cria e vincula a intervenção humana diretamente a partir do
    # ID canônico do despacho (despacho_controle.id), derivando US, ciclo e rodada sem arquivo intermediário!
    # Não confunde --reserva com --despacho e não infere destino por caminho, chave livre, pane ou texto.
    if [ -z "$DESPACHO" ] || ! [[ "$DESPACHO" =~ ^[0-9]+$ ]] || [ "$DESPACHO" -le 0 ]; then
      emitir espera_decisao erro_intervencao "envio automático suspenso por P2 Opção 1 ($motivo_p2), porém --despacho (ID de despacho_controle) ausente ou inválido; nenhum envio realizado" \
        --arg agente "$AGENTE" --arg us "$US" --arg chave "$CHAVE" --arg pane "$pane_alvo" --arg sessao "$sessao_alvo" \
        --arg impedimento "despacho_ausente_para_intervencao" --argjson garantia_sessao_transporte false --argjson bloqueia_apenas_us true
      exit 14
    fi
    int_args=(us retomada intervencao --despacho "$DESPACHO" --motivo "$motivo_p2" --us "$US" --rodada "$RODADA" --output json)
    [ -n "$RESERVA" ] && int_args+=(--reserva "$RESERVA")
    [ -n "$pane_obs" ] && int_args+=(--pane "$pane_obs")
    [ -n "$sessao_alvo" ] && int_args+=(--sessao "$sessao_alvo")
    [ -n "$CHAVE" ] && int_args+=(--chave "$CHAVE")
    [ -n "$RELATORIO" ] && int_args+=(--relatorio "$RELATORIO")
    [ -n "$SHA" ] && int_args+=(--sha "$SHA")
    int_rc=0
    int_out=$(orq "${int_args[@]}" 2>&1) || int_rc=$?
    if [ "$int_rc" -ne 0 ]; then
      int_err_cod=$(jq -r '.error.code // "falha_intervencao_central"' <<<"$int_out" 2>/dev/null || echo "falha_intervencao_central")
      emitir espera_decisao erro_intervencao "falha ao registrar intervenção humana na Central para despacho $DESPACHO ($int_err_cod, código $int_rc); nenhum envio automático realizado" \
        --arg agente "$AGENTE" --arg us "$US" --arg chave "$CHAVE" --arg despacho_id "$DESPACHO" \
        --arg impedimento "$int_err_cod" --arg erro_central "$int_out" --argjson garantia_sessao_transporte false --argjson bloqueia_apenas_us true
      exit 14
    fi
    pend_chave=$(jq -r '.pendencia_chave // ""' <<<"$int_out" 2>/dev/null || true)
    pend_us_ret=$(jq -r '.us // ""' <<<"$int_out" 2>/dev/null || true)
    pend_estado_ret=$(jq -r '.estado // ""' <<<"$int_out" 2>/dev/null || true)
    pend_vetada=$(jq -r '.vetada // false' <<<"$int_out" 2>/dev/null || echo "false")
    pend_ja_existe=$(jq -r '.ja_existe // false' <<<"$int_out" 2>/dev/null || echo "false")
    if [ -z "$pend_chave" ] || [ -z "$pend_estado_ret" ]; then
      emitir espera_decisao erro_intervencao "resposta da Central sem confirmação de pendência para despacho $DESPACHO; nenhum envio realizado" \
        --arg agente "$AGENTE" --arg us "$US" --arg chave "$CHAVE" --arg despacho_id "$DESPACHO" \
        --arg impedimento "falha_intervencao_central" --arg erro_central "$int_out" --argjson garantia_sessao_transporte false --argjson bloqueia_apenas_us true
      exit 14
    fi
    if [ "$pend_estado_ret" != "aberta" ]; then
      if [ "$pend_vetada" = "true" ]; then
        emitir ocioso_sem_relatorio impedimento "retomada impedida (retomada_vetada_por_decisao_humana); intervenção $pend_chave vetou o despacho $DESPACHO" \
          --arg agente "$AGENTE" --arg us "$pend_us_ret" --arg chave "$CHAVE" --arg despacho_id "$DESPACHO" --arg pendencia_chave "$pend_chave" \
          --arg impedimento "retomada_vetada_por_decisao_humana" --argjson central "$int_out" --argjson bloqueia_apenas_us true
        exit 14
      fi
      emitir ocioso_sem_relatorio impedimento "intervenção humana $pend_chave para despacho $DESPACHO já está encerrada ($pend_estado_ret) na Central; não reaberta automaticamente" \
        --arg agente "$AGENTE" --arg us "$pend_us_ret" --arg chave "$CHAVE" --arg despacho_id "$DESPACHO" --arg pendencia_chave "$pend_chave" \
        --arg impedimento "decisao_intervencao_ja_encerrada" --argjson central "$int_out" --argjson bloqueia_apenas_us true
      exit 14
    fi
    emitir espera_decisao intervencao_humana_sessao "envio automático suspenso por P2 Opção 1 ($motivo_p2); intervenção humana registrada diretamente na Central ($pend_chave, despacho $DESPACHO) sem gastar orçamento nem enviar prompt" \
      --arg agente "$AGENTE" --arg us "$pend_us_ret" --arg chave "$CHAVE" --arg despacho_id "$DESPACHO" --arg pane "$pane_alvo" --arg sessao "$sessao_alvo" \
      --arg impedimento "$motivo_p2" --arg pendencia_chave "$pend_chave" \
      --argjson ja_existe "$pend_ja_existe" --argjson garantia_sessao_transporte false --argjson bloqueia_apenas_us true --argjson central "$int_out"
    exit 12
  fi
fi

# 5. Revalidação transacional e reivindicação idempotente na Central (`orq`)
pane_envio="${pane_obs:-$PANE}"
sol_args=(us retomada solicitar "$US" --chave "$CHAVE" --rodada "$RODADA" --modo "$MODO" --motivo "$MOTIVO" --status-pane "$st" --max-tentativas "$MAX_TENTATIVAS" --output json)
[ -n "$PAPEL" ] && sol_args+=(--papel "$PAPEL")
[ -n "$DESPACHO" ] && sol_args+=(--despacho "$DESPACHO")
[ -n "$RESERVA" ] && sol_args+=(--reserva "$RESERVA")
[ -n "$GERACAO" ] && sol_args+=(--geracao "$GERACAO")
[ -n "$pane_envio" ] && sol_args+=(--pane "$pane_envio")
[ -n "$sessao_alvo" ] && sol_args+=(--sessao "$sessao_alvo")
[ -n "$PR_URL" ] && sol_args+=(--pr "$PR_URL")
[ -n "$SHA" ] && sol_args+=(--sha "$SHA")
[ -n "$FIM_TESTES" ] && sol_args+=(--fim-testes "$FIM_TESTES")
[ "$RECONCILIAR_ANT" -eq 1 ] && sol_args+=(--reconciliar-anterior)
[ -n "$PROVA_NAO_ENVIO" ] && sol_args+=(--prova-nao-envio "$PROVA_NAO_ENVIO")
[ -n "$DECISAO_HUMANA" ] && sol_args+=(--decisao-humana "$DECISAO_HUMANA")
[ "$DRY_RUN" -eq 1 ] && sol_args+=(--dry-run)

sol_out=""
if ! sol_out=$(orq "${sol_args[@]}" 2>&1); then
  emitir ocioso_sem_relatorio impedimento "falha ao solicitar retomada na Central" \
    --arg agente "$AGENTE" --arg us "$US" --arg erro "$sol_out" --argjson bloqueia_apenas_us true
  exit 14
fi

acao=$(jq -r '.acao // ""' <<<"$sol_out")
autorizada=$(jq -r '.autorizada // false' <<<"$sol_out")

case "$acao" in
  dry_run)
    emitir ocioso_sem_relatorio dry_run "retomada validada em dry-run sem gravar tentativa" \
      --arg agente "$AGENTE" --arg us "$US" --argjson central "$sol_out"
    exit 0 ;;
  relatorio_ja_disponivel)
    emitir entrega_valida liberar_revisao "Central indicou relatório já disponível" \
      --arg agente "$AGENTE" --arg us "$US" --argjson central "$sol_out"
    exit 0 ;;
  aguardar_trabalho)
    emitir trabalhando aguardar "Central indicou trabalho ativo" \
      --arg agente "$AGENTE" --arg us "$US" --argjson central "$sol_out"
    exit 10 ;;
  aguardar_decisao)
    emitir espera_decisao aguardar_decisao "Central indicou pendência ou decisão aberta para $US" \
      --arg agente "$AGENTE" --arg us "$US" --argjson central "$sol_out"
    exit 12 ;;
  ja_registrada|ja_em_andamento|reconciliacao_pendente)
    emitir ocioso_sem_relatorio "$acao" "retomada já registrada/em andamento ou pendente de reconciliação; nenhuma duplicata enviada" \
      --arg agente "$AGENTE" --arg us "$US" --argjson central "$sol_out"
    exit 13 ;;
  impedimento|entrega_incompativel)
    imp=$(jq -r '.impedimento // "impedimento"' <<<"$sol_out")
    emitir ocioso_sem_relatorio "$acao" "retomada impedida ($imp); demais US seguem em execução" \
      --arg agente "$AGENTE" --arg us "$US" --arg impedimento "$imp" --argjson bloqueia_apenas_us true --argjson central "$sol_out"
    exit 14 ;;
esac

if [ "$autorizada" != "true" ]; then
  emitir ocioso_sem_relatorio impedimento "retomada não autorizada ($acao)" \
    --arg agente "$AGENTE" --arg us "$US" --argjson bloqueia_apenas_us true --argjson central "$sol_out"
  exit 14
fi

# 6. Última revalidação no INSTANTE DO ENVIO (relatório, pendência humana e sessão/pane/filhos — S2!)
rel_out2=""
if rel_out2=$(validar_rel 2>/dev/null); then
  sha_rel2=$(jq -r '.sha_encontrado // ""' <<<"$rel_out2" 2>/dev/null || true)
  ver_rel2=$(jq -r '.versao_encontrada // ""' <<<"$rel_out2" 2>/dev/null || true)
  rel2_args=(us retomada solicitar "$US" --chave "${CHAVE}-rel" --rodada "$RODADA" --relatorio-valido --output json)
  [ -n "$PR_URL" ] && rel2_args+=(--pr "$PR_URL")
  [ -n "${SHA:-$sha_rel2}" ] && rel2_args+=(--sha "${SHA:-$sha_rel2}")
  [[ "$ver_rel2" =~ ^[0-9]+$ ]] && [ "$ver_rel2" -ge 1 ] && rel2_args+=(--versao-entrega "$ver_rel2")
  rel2_rc=0
  rel2_out=$(orq "${rel2_args[@]}" 2>&1) || rel2_rc=$?
  if [ "$rel2_rc" -ne 0 ]; then
    emitir entrega_valida erro_central "relatório apareceu após autorização mas falhou ao persistir entrega na Central (código $rel2_rc); revisão suspensa" \
      --arg agente "$AGENTE" --arg us "$US" --arg erro_central "$rel2_out" --argjson relatorio "$rel_out2" --argjson bloqueia_apenas_us true
    exit 14
  fi
  rel2_acao=$(jq -r '.acao // ""' <<<"$rel2_out" 2>/dev/null || true)
  if [ "$rel2_acao" = "entrega_incompativel" ]; then
    rel2_imp=$(jq -r '.impedimento // "entrega_incompativel_com_tentativa"' <<<"$rel2_out" 2>/dev/null || echo "entrega_incompativel_com_tentativa")
    emitir entrega_valida entrega_incompativel "relatório após autorização incompatível com a entrega vigente ($rel2_imp); revisão suspensa" \
      --arg agente "$AGENTE" --arg us "$US" --arg impedimento "$rel2_imp" --argjson relatorio "$rel_out2" --argjson central "$rel2_out" --argjson bloqueia_apenas_us true
    exit 14
  fi
  emitir entrega_valida evitada_por_relatorio "relatório válido apareceu no instante da retomada; prompt não enviado" \
    --arg agente "$AGENTE" --arg us "$US" --argjson relatorio "$rel_out2"
  exit 0
fi

# S2 variante 3: revalida pendência humana aberta entre a autorização e o envio!
tem_pend2=$(tem_pendencia_aberta)
if [ "$tem_pend2" -gt 0 ]; then
  recusar_e_emitir 12 cancelada espera_decisao aguardar_decisao "pendência humana aberta detectada antes do envio; retomada cancelada sem enviar prompt" --impedimento "pendencia_aberta_no_envio" -- \
    --arg agente "$AGENTE" --arg us "$US" --argjson pendencias_abertas "$tem_pend2"
fi

# Revalida pane alvo, sessão alvo (S2 R7!), estado e ausência de filhos imediatamente antes de transmitir
cod2=0
est_json2=$("$WORKERS" estado "$AGENTE" 2>/dev/null) || cod2=$?
pane_obs2=$(jq -r '.pane // ""' <<<"${est_json2:-{}}" 2>/dev/null || true)
sessao_obs2=$(jq -r '.sessao // ""' <<<"${est_json2:-{}}" 2>/dev/null || true)
if [ -n "$pane_alvo" ] && [ "$pane_obs2" != "$pane_alvo" ]; then
  recusar_e_emitir 14 impedida ocioso_sem_relatorio impedimento "pane mudou antes do envio (${pane_obs2:-vazio} != $pane_alvo); prompt não enviado" --impedimento "pane_mudou_no_envio" -- \
    --arg agente "$AGENTE" --arg us "$US" --arg pane_esperado "$pane_alvo" --arg pane_observado "$pane_obs2" --arg impedimento "pane_mudou_no_envio" --argjson bloqueia_apenas_us true
fi
if [ -n "$sessao_alvo" ] && [ "$sessao_obs2" != "$sessao_alvo" ]; then
  recusar_e_emitir 14 impedida ocioso_sem_relatorio impedimento "sessão mudou antes do envio (${sessao_obs2:-vazio} != $sessao_alvo); prompt não enviado" --impedimento "sessao_mudou_no_envio" -- \
    --arg agente "$AGENTE" --arg us "$US" --arg sessao_esperada "$sessao_alvo" --arg sessao_observada "$sessao_obs2" --arg impedimento "sessao_mudou_no_envio" --argjson bloqueia_apenas_us true
fi
if [ "$cod2" -eq 0 ]; then
  recusar_e_emitir 10 cancelada trabalhando aguardar "agente voltou a working antes do envio; prompt não enviado" --impedimento "agente_voltou_working" -- \
    --arg agente "$AGENTE" --arg us "$US"
fi
if [ "$cod2" -ne 10 ] && [ "$cod2" -ne 12 ]; then
  recusar_e_emitir 14 impedida ocioso_sem_relatorio impedimento "estado inseguro antes do envio (código $cod2); prompt não enviado" --impedimento "estado_inseguro_no_envio:$cod2" -- \
    --arg agente "$AGENTE" --arg us "$US" --arg impedimento "estado_inseguro_no_envio:$cod2" --argjson bloqueia_apenas_us true
fi
f_rc2=0
"$WORKERS" filhos "$AGENTE" >/dev/null 2>&1 || f_rc2=$?
if [ "$f_rc2" -eq 10 ]; then
  recusar_e_emitir 11 cancelada background_ativo aguardar "processo em segundo plano detectado antes do envio; prompt não enviado" --impedimento "background_retomou_no_envio" -- \
    --arg agente "$AGENTE" --arg us "$US"
elif [ "$f_rc2" -ne 0 ]; then
  recusar_e_emitir 14 impedida ocioso_sem_relatorio impedimento "falha ao revalidar filhos antes do envio; prompt não enviado" --impedimento "observacao_filhos_incerta_no_envio" -- \
    --arg agente "$AGENTE" --arg us "$US" --arg impedimento "observacao_filhos_incerta_no_envio" --argjson bloqueia_apenas_us true
fi

# S2 R4/R8: nova conferência da entrega imediatamente antes de assumir a transição exclusiva na Central
rel_out_pre=""
if rel_out_pre=$(validar_rel 2>/dev/null); then
  sha_relp=$(jq -r '.sha_encontrado // ""' <<<"$rel_out_pre" 2>/dev/null || true)
  ver_relp=$(jq -r '.versao_encontrada // ""' <<<"$rel_out_pre" 2>/dev/null || true)
  relp_args=(us retomada solicitar "$US" --chave "${CHAVE}-rel" --rodada "$RODADA" --relatorio-valido --output json)
  [ -n "$PR_URL" ] && relp_args+=(--pr "$PR_URL")
  [ -n "${SHA:-$sha_relp}" ] && relp_args+=(--sha "${SHA:-$sha_relp}")
  [[ "$ver_relp" =~ ^[0-9]+$ ]] && [ "$ver_relp" -ge 1 ] && relp_args+=(--versao-entrega "$ver_relp")
  relp_rc=0
  relp_out=$(orq "${relp_args[@]}" 2>&1) || relp_rc=$?
  if [ "$relp_rc" -ne 0 ]; then
    emitir entrega_valida erro_central "relatório apareceu antes do pré-envio mas falhou ao persistir entrega na Central (código $relp_rc); revisão suspensa" \
      --arg agente "$AGENTE" --arg us "$US" --arg erro_central "$relp_out" --argjson relatorio "$rel_out_pre" --argjson bloqueia_apenas_us true
    exit 14
  fi
  relp_acao=$(jq -r '.acao // ""' <<<"$relp_out" 2>/dev/null || true)
  if [ "$relp_acao" = "entrega_incompativel" ]; then
    relp_imp=$(jq -r '.impedimento // "entrega_incompativel_com_tentativa"' <<<"$relp_out" 2>/dev/null || echo "entrega_incompativel_com_tentativa")
    emitir entrega_valida entrega_incompativel "relatório antes do pré-envio incompatível com a entrega vigente ($relp_imp); revisão suspensa" \
      --arg agente "$AGENTE" --arg us "$US" --arg impedimento "$relp_imp" --argjson relatorio "$rel_out_pre" --argjson central "$relp_out" --argjson bloqueia_apenas_us true
    exit 14
  fi
  emitir entrega_valida evitada_por_relatorio "relatório válido apareceu antes da confirmação pré-envio; prompt não enviado" \
    --arg agente "$AGENTE" --arg us "$US" --argjson relatorio "$rel_out_pre"
  exit 0
fi

# S2 + O7 (Opção 1A): transição exclusiva autorizada -> em_envio na Central!
# EXIGE saída 0 E resposta positiva (autorizada=true, acao=confirmado_pre_envio).
# Se o comando falhar ou retornar qualquer recusa, NUNCA transmite prompt!
pre_args=(us retomada solicitar "$US" --chave "$CHAVE" --rodada "$RODADA" --confirmar-pre-envio --output json)
[ -n "$PAPEL" ] && pre_args+=(--papel "$PAPEL")
[ -n "$DESPACHO" ] && pre_args+=(--despacho "$DESPACHO")
[ -n "$RESERVA" ] && pre_args+=(--reserva "$RESERVA")
[ -n "$GERACAO" ] && pre_args+=(--geracao "$GERACAO")
[ -n "$pane_obs2" ] && pre_args+=(--pane "$pane_obs2")
[ -n "$sessao_obs2" ] && pre_args+=(--sessao "$sessao_obs2")
[ -n "$PR_URL" ] && pre_args+=(--pr "$PR_URL")
[ -n "$SHA" ] && pre_args+=(--sha "$SHA")

pre_rc=0
pre_out=$(orq "${pre_args[@]}" 2>&1) || pre_rc=$?
if [ "$pre_rc" -ne 0 ]; then
  recusar_e_emitir 14 impedida ocioso_sem_relatorio impedimento "confirmação pré-envio falhou na Central (código $pre_rc); prompt não enviado" --impedimento "falha_pre_envio:rc_${pre_rc}" -- \
    --arg agente "$AGENTE" --arg us "$US" --arg impedimento "falha_pre_envio:rc_${pre_rc}" --arg erro "$pre_out" --argjson bloqueia_apenas_us true
fi
pre_ok=$(jq -r '.autorizada // false' <<<"$pre_out" 2>/dev/null || echo "false")
pre_acao=$(jq -r '.acao // ""' <<<"$pre_out" 2>/dev/null || echo "")
pre_imp=$(jq -r '.impedimento // "autorizacao_perdida_no_envio"' <<<"$pre_out" 2>/dev/null || echo "autorizacao_perdida_no_envio")
if [ "$pre_ok" != "true" ] || [ "$pre_acao" != "confirmado_pre_envio" ]; then
  if [ "$pre_acao" = "aguardar_decisao" ]; then
    recusar_e_emitir 12 cancelada espera_decisao aguardar_decisao "decisão/pendência aberta antes do envio ($pre_imp); retomada cancelada sem enviar prompt" --impedimento "$pre_imp" -- \
      --arg agente "$AGENTE" --arg us "$US" --arg impedimento "$pre_imp"
  fi
  recusar_e_emitir 14 impedida ocioso_sem_relatorio impedimento "autorização ou reserva deixou de ser válida antes do envio ($pre_imp); prompt não enviado" --impedimento "$pre_imp" -- \
    --arg agente "$AGENTE" --arg us "$US" --arg impedimento "$pre_imp" --argjson bloqueia_apenas_us true
fi

TOKEN_ENVIO=$(jq -r '.retomada.token_envio // ""' <<<"$pre_out" 2>/dev/null || true)
upd_tok_args=()
[ -n "$TOKEN_ENVIO" ] && upd_tok_args+=(--token-envio "$TOKEN_ENVIO")

# S2 + O10 R6: conferência final da entrega, de pendência humana tardia E da identidade efetiva
# da sessão (pane) na fronteira exata após --confirmar-pre-envio e antes de chamar herdr agent prompt!
rel_out_final=""
if rel_out_final=$(validar_rel 2>/dev/null); then
  ver_relf=$(jq -r '.versao_encontrada // ""' <<<"$rel_out_final" 2>/dev/null || true)
  upd_ent_args=(us retomada atualizar "$US" --chave "$CHAVE" --status evitada_relatorio --entrega-antes-envio "${upd_tok_args[@]}" --output json)
  [[ "$ver_relf" =~ ^[0-9]+$ ]] && [ "$ver_relf" -ge 1 ] && upd_ent_args+=(--versao-entrega "$ver_relf")
  upd_ent_rc=0
  upd_ent_out=$(orq "${upd_ent_args[@]}" 2>&1) || upd_ent_rc=$?
  if [ "$upd_ent_rc" -ne 0 ]; then
    # S10 R10: distingue recusa definitiva de versão ANTES da transmissão (versao_entrega_incompativel)
    # de perda de confirmação incerta: na recusa definitiva antes de chamar herdr prompt, libera a trava
    # em_envio como 'impedida' (--recusa-pre-envio) para não deixar trava/incerta fictícia!
    upd_ent_cod=$(jq -r '.error.code // ""' <<<"$upd_ent_out" 2>/dev/null || true)
    if [ "$upd_ent_cod" = "versao_entrega_incompativel" ]; then
      # S10 R11: só anuncia trava liberada após confirmar status=impedida persistido na Central!
      # Se a resposta se perdeu ou falhou, relê o estado real via `orq us retomada listar` antes de concluir.
      lib_rc=0
      lib_out=$(orq us retomada atualizar "$US" --chave "$CHAVE" --status impedida --recusa-pre-envio --impedimento "entrega_incompativel_antes_envio" "${upd_tok_args[@]}" --output json 2>&1) || lib_rc=$?
      st_lib=""
      if [ "$lib_rc" -eq 0 ]; then
        st_lib=$(jq -r '.status // ""' <<<"$lib_out" 2>/dev/null || true)
      fi
      if [ "$st_lib" != "impedida" ]; then
        st_lib=$(consultar_status_central 2>/dev/null || true)
      fi
      if [ "$st_lib" = "impedida" ]; then
        emitir entrega_valida entrega_incompativel "relatório na fronteira do envio recusado pela Central (versao_entrega_incompativel); trava liberada sem envio" \
          --arg agente "$AGENTE" --arg us "$US" --arg impedimento "versao_entrega_incompativel" --arg estado_central "impedida" \
          --arg erro_central "$upd_ent_out" --argjson trava_liberada true --argjson relatorio "$rel_out_final" --argjson bloqueia_apenas_us true
        exit 14
      fi
      emitir entrega_valida falha_liberacao_pre_envio "relatório na fronteira do envio recusado (versao_entrega_incompativel), mas falha ao confirmar liberação da trava na Central (estado=${st_lib:-desconhecido}); nenhum prompt enviado" \
        --arg agente "$AGENTE" --arg us "$US" --arg impedimento "falha_liberacao_trava_pre_envio" --arg estado_central "${st_lib:-desconhecido}" \
        --arg erro_central "$lib_out" --argjson trava_liberada false --argjson relatorio "$rel_out_final" --argjson bloqueia_apenas_us true
      exit 14
    fi
    emitir entrega_valida erro_central "relatório apareceu na fronteira do envio mas a Central rejeitou a atualização da entrega (código $upd_ent_rc); prompt não enviado" \
      --arg agente "$AGENTE" --arg us "$US" --arg erro_central "$upd_ent_out" --argjson relatorio "$rel_out_final" --argjson bloqueia_apenas_us true
    exit 14
  fi
  emitir entrega_valida evitada_por_relatorio "relatório válido apareceu na fronteira do envio; prompt não enviado" \
    --arg agente "$AGENTE" --arg us "$US" --argjson relatorio "$rel_out_final"
  exit 0
fi

# S2 R6 (check5/pendente): revalida pendência humana aberta após --confirmar-pre-envio e antes do envio!
tem_pend3=$(tem_pendencia_aberta)
if [ "$tem_pend3" -gt 0 ]; then
  recusar_e_emitir 12 impedida espera_decisao aguardar_decisao "pendência humana aberta detectada na fronteira do envio; prompt não enviado" --recusa-pre-envio --impedimento "pendencia_aberta_no_envio" "${upd_tok_args[@]}" -- \
    --arg agente "$AGENTE" --arg us "$US" --argjson pendencias_abertas "$tem_pend3"
fi

cod3=0
est_json3=$("$WORKERS" estado "$AGENTE" 2>/dev/null) || cod3=$?
pane_obs3=$(jq -r '.pane // ""' <<<"${est_json3:-{}}" 2>/dev/null || true)
sessao_obs3=$(jq -r '.sessao // ""' <<<"${est_json3:-{}}" 2>/dev/null || true)
if [ -z "$pane_alvo" ] || [ "$pane_obs3" != "$pane_alvo" ]; then
  recusar_e_emitir 14 impedida ocioso_sem_relatorio impedimento "pane mudou ou ficou indeterminado na fronteira do envio (${pane_obs3:-vazio} != ${pane_alvo:-vazio}); prompt não enviado" --recusa-pre-envio --impedimento "pane_mudou_no_envio" "${upd_tok_args[@]}" -- \
    --arg agente "$AGENTE" --arg us "$US" --arg pane_esperado "$pane_alvo" --arg pane_observado "$pane_obs3" --arg impedimento "pane_mudou_no_envio" --argjson bloqueia_apenas_us true
fi
if [ -n "$sessao_alvo" ] && [ "$sessao_obs3" != "$sessao_alvo" ]; then
  recusar_e_emitir 14 impedida ocioso_sem_relatorio impedimento "sessão mudou na fronteira do envio (${sessao_obs3:-vazio} != $sessao_alvo); prompt não enviado" --recusa-pre-envio --impedimento "sessao_mudou_no_envio" "${upd_tok_args[@]}" -- \
    --arg agente "$AGENTE" --arg us "$US" --arg sessao_esperada "$sessao_alvo" --arg sessao_observada "$sessao_obs3" --arg impedimento "sessao_mudou_no_envio" --argjson bloqueia_apenas_us true
fi
if [ "$cod3" -ne 10 ] && [ "$cod3" -ne 12 ]; then
  recusar_e_emitir 14 impedida ocioso_sem_relatorio impedimento "estado inseguro na fronteira do envio (código $cod3); prompt não enviado" --recusa-pre-envio --impedimento "estado_inseguro_$cod3" "${upd_tok_args[@]}" -- \
    --arg agente "$AGENTE" --arg us "$US" --arg impedimento "estado_inseguro_$cod3" --argjson bloqueia_apenas_us true
fi

# 7. S2 R6: Envio único direcionado ao DESTINO IMUTÁVEL (pane_alvo, ex.: w1:p31) — NUNCA por nome mutável!
if [ -z "$PROMPT" ]; then
  PROMPT="As tarefas em segundo plano encerraram e o relatório válido da rodada R${RODADA} ainda não foi gravado em ${RELATORIO}. Colete o resultado final, valide o SHA ${SHA:-atual} e conclua a entrega gravando o relatório completo."
fi

p_rc=0
p_out=$("$WORKERS" prompt "$pane_alvo" "$PROMPT" --sessao "$sessao_alvo" --timeout "$TIMEOUT_MS" 2>&1) || p_rc=$?
if [ "$p_rc" -eq 0 ]; then
  upd_rc=0
  upd_out=$(orq us retomada atualizar "$US" --chave "$CHAVE" --status enviada "${upd_tok_args[@]}" --output json 2>&1) || upd_rc=$?
  if [ "$upd_rc" -ne 0 ]; then
    # S3 R5: nunca presume que a trava ficou em em_envio; consulta o estado real na Central
    # ou declara status_central='desconhecido'!
    st_real=$(consultar_status_central)
    if [ "$st_real" = "enviada" ]; then
      emitir ocioso_sem_relatorio retomado "sessão $AGENTE retomada (chave $CHAVE); resposta de atualização perdida mas Central confirmou status enviada" \
        --arg agente "$AGENTE" --arg us "$US" --arg chave "$CHAVE" --arg pane "$pane_alvo" --arg status_central "$st_real" --argjson envio "$p_out"
      exit 0
    fi
    emitir ocioso_sem_relatorio envio_incerto "prompt entregue a $AGENTE ($pane_alvo) mas falha ao confirmar gravação na Central (código $upd_rc; status observado na Central: $st_real)" \
      --arg agente "$AGENTE" --arg us "$US" --arg chave "$CHAVE" --arg pane "$pane_alvo" --arg status_central "$st_real" --arg erro_central "$upd_out" --argjson envio "$p_out" --argjson bloqueia_apenas_us true
    exit 15
  fi
  emitir ocioso_sem_relatorio retomado "sessão $AGENTE retomada com sucesso (chave $CHAVE)" \
    --arg agente "$AGENTE" --arg us "$US" --arg chave "$CHAVE" --arg pane "$pane_alvo" --arg status_central "enviada" --argjson envio "$p_out"
  exit 0
fi

# S3 / S2 R8: SOMENTE recusas comprovadamente anteriores à transmissão
# (4=recusado_bloqueado/recusado_sessao_divergente, 5=sumiu, 6=transporte_sem_garantia_sessao)
# liberam a trava como 'impedida' (com --recusa-pre-envio e --token-envio do titular!).
imp_envio=$(jq -r '.sinal // "falha_envio"' <<<"$p_out" 2>/dev/null || echo "falha_envio")
if [ "$p_rc" -eq 4 ] || [ "$p_rc" -eq 5 ] || [ "$p_rc" -eq 6 ]; then
  upd_rc=0
  upd_out=$(orq us retomada atualizar "$US" --chave "$CHAVE" --status impedida --recusa-pre-envio --impedimento "recusa_pre_envio:${imp_envio}" "${upd_tok_args[@]}" --output json 2>&1) || upd_rc=$?
  if [ "$upd_rc" -ne 0 ]; then
    st_real=$(consultar_status_central)
    emitir ocioso_sem_relatorio envio_incerto "recusa anterior à transmissão em $AGENTE ($imp_envio), mas falha ao atualizar Central (código $upd_rc; status observado na Central: $st_real)" \
      --arg agente "$AGENTE" --arg us "$US" --arg chave "$CHAVE" --arg status_central "$st_real" --arg erro_central "$upd_out" --argjson bloqueia_apenas_us true
    exit 15
  fi
  emitir ocioso_sem_relatorio impedimento "recusa anterior à transmissão em $AGENTE ($imp_envio); impedimento registrado e demais US seguem" \
    --arg agente "$AGENTE" --arg us "$US" --arg impedimento "recusa_pre_envio:${imp_envio}" --argjson bloqueia_apenas_us true
  exit 14
fi

upd_rc=0
upd_out=$(orq us retomada atualizar "$US" --chave "$CHAVE" --status incerta --impedimento "envio_incerto:${imp_envio}" "${upd_tok_args[@]}" --output json 2>&1) || upd_rc=$?
if [ "$upd_rc" -ne 0 ]; then
  st_real=$(consultar_status_central)
  emitir ocioso_sem_relatorio envio_incerto "perda de confirmação ao retomar $AGENTE ($imp_envio, código $p_rc) e falha ao gravar status incerta na Central (código $upd_rc; status observado na Central: $st_real)" \
    --arg agente "$AGENTE" --arg us "$US" --arg chave "$CHAVE" --arg status_central "$st_real" --arg impedimento "envio_incerto:${imp_envio}" --arg erro_central "$upd_out" --argjson bloqueia_apenas_us true
  exit 15
fi
emitir ocioso_sem_relatorio envio_incerto "perda de confirmação ao retomar $AGENTE ($imp_envio, código $p_rc); tentativa mantida como incerta para impedir reenvio duplicado" \
  --arg agente "$AGENTE" --arg us "$US" --arg chave "$CHAVE" --arg status_central "incerta" --arg impedimento "envio_incerto:${imp_envio}" --argjson bloqueia_apenas_us true
exit 15
