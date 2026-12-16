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
#                     [--onda <id>] [--reserva <id>] [--geracao <g>] [--pane <pane_id>]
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

if [ "$st" = "working" ]; then
  emitir trabalhando aguardar "agente $AGENTE está working; acompanhar sem reenviar prompt" \
    --arg agente "$AGENTE" --arg us "$US" --arg pane "$pane_obs" --arg relatorio_motivo "$rel_motivo"
  exit 10
fi

# S2 variante 1: se --pane foi informado e o pane real do agente no Herdr diverge (ou está vazio),
# registra impedimento na Central (se não dry-run) e recusa envio!
if [ -n "$PANE" ] && [ "$st" != "sumiu" ] && [ "$st" != "falhou" ]; then
  if [ -z "$pane_obs" ] || [ "$pane_obs" != "$PANE" ]; then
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
    emitir background_ativo aguardar "agente $AGENTE ($st) tem processo em segundo plano; acompanhar sem reenviar prompt" \
      --arg agente "$AGENTE" --arg us "$US" --arg relatorio_motivo "$rel_motivo" --argjson filhos "$(jq -c '.filhos // []' <<<"$f_out")"
    exit 11
  elif [ "$f_rc" -ne 0 ]; then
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
  emitir espera_decisao aguardar_decisao "US $US possui $tem_pend pendência(s) humana(s) aberta(s)" \
    --arg agente "$AGENTE" --arg us "$US" --argjson pendencias_abertas "$tem_pend"
  exit 12
fi

# 4.5. P2 Opção 1 (S2/S8/S9 R9): garantia atômica de sessão no transporte ANTES de autorizar/transmitir!
# Preserva detecção, relatórios, pendências, reconciliação e outras US.
# Se a sessão é ausente OU o transporte Herdr não suporta --session-id atomicamente:
# - Com --reconciliar-anterior: usa --somente-reconciliar (persiste reconciliação da tentativa anterior
#   pelo titular, respeitando limite e decisão, SEM abrir nova tentativa nem gastar orçamento!).
# - Sem --reconciliar-anterior: usa --dry-run (somente leitura).
# - Quando a Central permitiria novo envio, exige --pendencias-dir, grava arquivo Markdown completo
#   (com as 5 seções exigidas por `orq pend importar`), importa de fato na Central e só então emite
#   `intervencao_humana_sessao` (saída 12) com `pendencia_chave` e `pendencia_arquivo`!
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
    # S8 R9/R10: Central permitiria novo envio, mas o transporte não garante a sessão atomicamente (P2 Opção 1).
    # Exige --pendencias-dir pertencente à mesma US, usa slug canônico por despacho (US + rodada + pane)
    # sob flock para evitar duplicação concorrente e valida que a pendência retornada pertence à US e está aberta!
    if [ -z "$PENDENCIAS_DIR" ]; then
      emitir espera_decisao erro_intervencao "envio automático suspenso por P2 Opção 1 ($motivo_p2), porém --pendencias-dir não foi informado para registrar intervenção humana na Central" \
        --arg agente "$AGENTE" --arg us "$US" --arg chave "$CHAVE" --arg pane "$pane_alvo" --arg sessao "$sessao_alvo" \
        --arg impedimento "pendencias_dir_obrigatorio" --argjson garantia_sessao_transporte false --argjson bloqueia_apenas_us true
      exit 14
    fi
    if [[ "$US" == */* ]] && [[ "$PENDENCIAS_DIR" =~ ([^/]+)/TG-([0-9]+)(/[^/]+){0,2}/pendencias/?$ ]]; then
      dir_proj="${BASH_REMATCH[1]}"
      dir_ref="${BASH_REMATCH[2]}"
      us_proj="${US%%/*}"
      us_ref="${US##*/}"
      if [ "$dir_proj" != "$us_proj" ] || [ "$dir_ref" != "$us_ref" ]; then
        emitir espera_decisao erro_intervencao "diretório --pendencias-dir ($PENDENCIAS_DIR) pertence a outra US (${dir_proj}/${dir_ref}) e não a $US; nenhum arquivo gravado" \
          --arg agente "$AGENTE" --arg us "$US" --arg chave "$CHAVE" --arg pendencias_dir "$PENDENCIAS_DIR" \
          --arg impedimento "pendencias_dir_us_divergente" --argjson bloqueia_apenas_us true
        exit 14
      fi
    fi
    if ! mkdir -p "$PENDENCIAS_DIR" 2>/dev/null; then
      emitir espera_decisao erro_intervencao "falha ao criar diretório de pendências $PENDENCIAS_DIR para intervenção humana P2" \
        --arg agente "$AGENTE" --arg us "$US" --arg chave "$CHAVE" --arg impedimento "falha_escrita_pendencia" --argjson bloqueia_apenas_us true
      exit 14
    fi
    pane_slug=$(printf '%s' "${pane_alvo:-sempane}" | tr '[:upper:]_/: ' '[:lower:]-----' | tr -cd 'a-z0-9-' | sed -E 's/-+/-/g; s/^-+//; s/-+$//' | cut -c1-20)
    us_slug=$(printf '%s' "${US}" | tr '[:upper:]_/: ' '[:lower:]-----' | tr -cd 'a-z0-9-' | sed -E 's/-+/-/g; s/^-+//; s/-+$//' | cut -c1-20)
    slug_arq="intervencao-${us_slug}-r${RODADA}-${pane_slug}"
    pend_arq="$PENDENCIAS_DIR/${slug_arq}.md"
    lock_arq="$PENDENCIAS_DIR/.${slug_arq}.lock"
    imp_rc=0
    imp_out=""
    pend_chave=""
    pend_us_ret=""
    pend_estado_ret=""
    exec 9>"$lock_arq" 2>/dev/null || true
    command -v flock >/dev/null 2>&1 && flock -x 9 2>/dev/null || true
    # Revalida se já existe pendência aberta para esta US sob a trava (concorrência S8!)
    tem_pend_lock=$(tem_pendencia_aberta)
    if [ "$tem_pend_lock" -gt 0 ]; then
      command -v flock >/dev/null 2>&1 && flock -u 9 2>/dev/null || true
      exec 9>&- 2>/dev/null || true
      emitir espera_decisao aguardar_decisao "US $US já possui $tem_pend_lock pendência(s) humana(s) aberta(s)" \
        --arg agente "$AGENTE" --arg us "$US" --argjson pendencias_abertas "$tem_pend_lock"
      exit 12
    fi
    if [ ! -f "$pend_arq" ]; then
      pend_tmp="$PENDENCIAS_DIR/.${slug_arq}.md.tmp.$$"
      if ! cat >"$pend_tmp" <<EOF
---
tipo: decisao
titulo: Intervenção humana para retomada de ${US} (R${RODADA}, chave ${CHAVE})
autor: coordenador
opcoes:
  - id: 1
    titulo: Confirmar sessão e retomar manualmente
    descricao: Validar a sessão ativa no pane ${pane_alvo:-desconhecido} e acionar o worker manualmente.
    recomendada: true
    acao: retomar_manual
  - id: 2
    titulo: Não retomar e encerrar a rodada
    descricao: Manter a retomada suspensa sem enviar novo prompt.
    acao: encerrar_rodada
---
## Contexto
A US ${US} (rodada R${RODADA}, agente ${AGENTE}, pane ${pane_alvo:-desconhecido}, sessão ${sessao_alvo:-ausente}, chave ${CHAVE}, despacho_intervencao: ${US}:r${RODADA}:${pane_alvo:-desconhecido}) ficou ociosa sem relatório válido, porém o envio automático foi suspenso conforme P2 Opção 1 (${motivo_p2}).

## Pergunta
Como prosseguir com a retomada da chave ${CHAVE} no pane ${pane_alvo:-desconhecido}?

## Recomendação
Opção 1. Validar manualmente a continuidade da sessão no pane ${pane_alvo:-desconhecido} antes de enviar novo prompt, preservando P1 Opção 1A e P2 Opção 1.

## O que fica bloqueado
Apenas o envio automático da chave ${CHAVE} na US ${US}. Detecção, relatórios, reconciliação e demais US seguem normalmente.

## Evidências
- Despacho: ${US}:r${RODADA}:${pane_alvo:-desconhecido}
- US: ${US}, rodada: R${RODADA}, chave: ${CHAVE}
- Agente: ${AGENTE}, pane: ${pane_alvo:-desconhecido}, sessão observada: ${sessao_alvo:-ausente}
- Motivo da suspensão P2: ${motivo_p2}
- Relatório esperado: ${RELATORIO} (SHA: ${SHA:-não informado})
EOF
      then
        rm -f "$pend_tmp" 2>/dev/null || true
        command -v flock >/dev/null 2>&1 && flock -u 9 2>/dev/null || true
        exec 9>&- 2>/dev/null || true
        emitir espera_decisao erro_intervencao "falha ao gravar arquivo de intervenção humana em $pend_arq" \
          --arg agente "$AGENTE" --arg us "$US" --arg chave "$CHAVE" --arg impedimento "falha_escrita_pendencia" --argjson bloqueia_apenas_us true
        exit 14
      fi
      if ! mv "$pend_tmp" "$pend_arq" 2>/dev/null; then
        rm -f "$pend_tmp" 2>/dev/null || true
        command -v flock >/dev/null 2>&1 && flock -u 9 2>/dev/null || true
        exec 9>&- 2>/dev/null || true
        emitir espera_decisao erro_intervencao "falha ao finalizar gravação de $pend_arq" \
          --arg agente "$AGENTE" --arg us "$US" --arg chave "$CHAVE" --arg impedimento "falha_escrita_pendencia" --argjson bloqueia_apenas_us true
        exit 14
      fi
    fi
    imp_out=$(orq pend importar "$pend_arq" --output json 2>&1) || imp_rc=$?
    command -v flock >/dev/null 2>&1 && flock -u 9 2>/dev/null || true
    exec 9>&- 2>/dev/null || true
    if [ "$imp_rc" -eq 0 ]; then
      pend_chave=$(jq -r '.chave // .pendencia.chave // .id // ""' <<<"$imp_out" 2>/dev/null || true)
      pend_us_ret=$(jq -r '.us // .pendencia.us // ""' <<<"$imp_out" 2>/dev/null || true)
      pend_estado_ret=$(jq -r '.estado // .pendencia.estado // ""' <<<"$imp_out" 2>/dev/null || true)
    else
      # Idempotência: se já foi importada anteriormente, localiza a pendência aberta existente pelo slug!
      lst_ab=$(orq pend list --abertas --output json 2>/dev/null || echo '[]')
      pend_chave=$(jq -r --arg sl "$slug_arq" --arg us "$US" '[.[] | select((.slug // "") == $sl and (.us // "") == $us)][0].chave // ""' <<<"$lst_ab" 2>/dev/null || true)
      pend_us_ret="$US"
      pend_estado_ret="aberta"
      if [ -z "$pend_chave" ]; then
        emitir espera_decisao erro_intervencao "falha ao importar intervenção humana na Central (código $imp_rc); nenhum envio automático realizado" \
          --arg agente "$AGENTE" --arg us "$US" --arg chave "$CHAVE" --arg pendencia_arquivo "$pend_arq" \
          --arg impedimento "falha_importar_pendencia" --arg erro_central "$imp_out" --argjson bloqueia_apenas_us true
        exit 14
      fi
    fi
    if [ -n "$pend_us_ret" ] && [ "$pend_us_ret" != "$US" ]; then
      emitir espera_decisao erro_intervencao "pendência importada ($pend_chave) pertence à US $pend_us_ret e não a $US" \
        --arg agente "$AGENTE" --arg us "$US" --arg chave "$CHAVE" --arg pendencia_chave "$pend_chave" --arg pendencia_arquivo "$pend_arq" \
        --arg impedimento "pendencia_us_divergente" --argjson bloqueia_apenas_us true
      exit 14
    fi
    if [[ "$US" == */* ]] && [ -n "$pend_chave" ] && [[ "$pend_chave" == */*#P* ]] && [[ "$pend_chave" != "${US}#P"* ]]; then
      emitir espera_decisao erro_intervencao "chave da pendência importada ($pend_chave) não pertence à US $US" \
        --arg agente "$AGENTE" --arg us "$US" --arg chave "$CHAVE" --arg pendencia_chave "$pend_chave" --arg pendencia_arquivo "$pend_arq" \
        --arg impedimento "pendencia_us_divergente" --argjson bloqueia_apenas_us true
      exit 14
    fi
    if [ -z "$pend_chave" ]; then
      emitir espera_decisao erro_intervencao "importação de $pend_arq não retornou chave de pendência na Central" \
        --arg agente "$AGENTE" --arg us "$US" --arg chave "$CHAVE" --arg pendencia_arquivo "$pend_arq" \
        --arg impedimento "falha_importar_pendencia" --arg erro_central "$imp_out" --argjson bloqueia_apenas_us true
      exit 14
    fi
    # S8 R10: se a importação devolveu registro já existente (não "registrada" nova),
    # confirma na Central que a pendência realmente continua ABERTA (nunca re-anuncia decisão já encerrada!).
    if [ -n "$pend_estado_ret" ] && [ "$pend_estado_ret" != "registrada" ] && [ "$pend_estado_ret" != "aberta" ]; then
      lst_conf=$(orq pend list --abertas --output json 2>/dev/null || echo '[]')
      esta_aberta=$(jq -r --arg ch "$pend_chave" '[.[] | select((.chave // "") == $ch)] | length' <<<"$lst_conf" 2>/dev/null || echo 0)
      if [ "$esta_aberta" -eq 0 ]; then
        emitir ocioso_sem_relatorio impedimento "intervenção humana $pend_chave para este despacho já está encerrada na Central; não reaberta automaticamente" \
          --arg agente "$AGENTE" --arg us "$US" --arg chave "$CHAVE" --arg pendencia_chave "$pend_chave" --arg pendencia_arquivo "$pend_arq" \
          --arg impedimento "decisao_intervencao_ja_encerrada" --argjson bloqueia_apenas_us true
        exit 14
      fi
    fi
    emitir espera_decisao intervencao_humana_sessao "envio automático suspenso por P2 Opção 1 ($motivo_p2); intervenção humana registrada na Central ($pend_chave) sem gastar orçamento nem enviar prompt" \
      --arg agente "$AGENTE" --arg us "$US" --arg chave "$CHAVE" --arg pane "$pane_alvo" --arg sessao "$sessao_alvo" \
      --arg impedimento "$motivo_p2" --arg pendencia_arquivo "$pend_arq" --arg pendencia_chave "$pend_chave" \
      --argjson garantia_sessao_transporte false --argjson bloqueia_apenas_us true
    exit 12
  fi
fi

# 5. Revalidação transacional e reivindicação idempotente na Central (`orq`)
pane_envio="${pane_obs:-$PANE}"
sol_args=(us retomada solicitar "$US" --chave "$CHAVE" --rodada "$RODADA" --modo "$MODO" --motivo "$MOTIVO" --status-pane "$st" --max-tentativas "$MAX_TENTATIVAS" --output json)
[ -n "$PAPEL" ] && sol_args+=(--papel "$PAPEL")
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
  orq us retomada atualizar "$US" --chave "$CHAVE" --status cancelada --impedimento "pendencia_aberta_no_envio" --output json >/dev/null 2>&1 || true
  emitir espera_decisao aguardar_decisao "pendência humana aberta detectada antes do envio; retomada cancelada sem enviar prompt" \
    --arg agente "$AGENTE" --arg us "$US" --argjson pendencias_abertas "$tem_pend2"
  exit 12
fi

# Revalida pane alvo, sessão alvo (S2 R7!), estado e ausência de filhos imediatamente antes de transmitir
cod2=0
est_json2=$("$WORKERS" estado "$AGENTE" 2>/dev/null) || cod2=$?
pane_obs2=$(jq -r '.pane // ""' <<<"${est_json2:-{}}" 2>/dev/null || true)
sessao_obs2=$(jq -r '.sessao // ""' <<<"${est_json2:-{}}" 2>/dev/null || true)
if [ -n "$pane_alvo" ] && [ "$pane_obs2" != "$pane_alvo" ]; then
  orq us retomada atualizar "$US" --chave "$CHAVE" --status impedida --impedimento "pane_mudou_no_envio" --output json >/dev/null 2>&1 || true
  emitir ocioso_sem_relatorio impedimento "pane mudou antes do envio (${pane_obs2:-vazio} != $pane_alvo); prompt não enviado" \
    --arg agente "$AGENTE" --arg us "$US" --arg pane_esperado "$pane_alvo" --arg pane_observado "$pane_obs2" --arg impedimento "pane_mudou_no_envio" --argjson bloqueia_apenas_us true
  exit 14
fi
if [ -n "$sessao_alvo" ] && [ "$sessao_obs2" != "$sessao_alvo" ]; then
  orq us retomada atualizar "$US" --chave "$CHAVE" --status impedida --impedimento "sessao_mudou_no_envio" --output json >/dev/null 2>&1 || true
  emitir ocioso_sem_relatorio impedimento "sessão mudou antes do envio (${sessao_obs2:-vazio} != $sessao_alvo); prompt não enviado" \
    --arg agente "$AGENTE" --arg us "$US" --arg sessao_esperada "$sessao_alvo" --arg sessao_observada "$sessao_obs2" --arg impedimento "sessao_mudou_no_envio" --argjson bloqueia_apenas_us true
  exit 14
fi
if [ "$cod2" -eq 0 ]; then
  orq us retomada atualizar "$US" --chave "$CHAVE" --status cancelada --impedimento "agente_voltou_working" --output json >/dev/null 2>&1 || true
  emitir trabalhando aguardar "agente voltou a working antes do envio; prompt não enviado" \
    --arg agente "$AGENTE" --arg us "$US"
  exit 10
fi
if [ "$cod2" -ne 10 ] && [ "$cod2" -ne 12 ]; then
  orq us retomada atualizar "$US" --chave "$CHAVE" --status impedida --impedimento "estado_inseguro_no_envio:$cod2" --output json >/dev/null 2>&1 || true
  emitir ocioso_sem_relatorio impedimento "estado inseguro antes do envio (código $cod2); prompt não enviado" \
    --arg agente "$AGENTE" --arg us "$US" --arg impedimento "estado_inseguro_no_envio:$cod2" --argjson bloqueia_apenas_us true
  exit 14
fi
f_rc2=0
"$WORKERS" filhos "$AGENTE" >/dev/null 2>&1 || f_rc2=$?
if [ "$f_rc2" -eq 10 ]; then
  orq us retomada atualizar "$US" --chave "$CHAVE" --status cancelada --impedimento "background_retomou_no_envio" --output json >/dev/null 2>&1 || true
  emitir background_ativo aguardar "processo em segundo plano detectado antes do envio; prompt não enviado" \
    --arg agente "$AGENTE" --arg us "$US"
  exit 11
elif [ "$f_rc2" -ne 0 ]; then
  orq us retomada atualizar "$US" --chave "$CHAVE" --status impedida --impedimento "observacao_filhos_incerta_no_envio" --output json >/dev/null 2>&1 || true
  emitir ocioso_sem_relatorio impedimento "falha ao revalidar filhos antes do envio; prompt não enviado" \
    --arg agente "$AGENTE" --arg us "$US" --arg impedimento "observacao_filhos_incerta_no_envio" --argjson bloqueia_apenas_us true
  exit 14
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
[ -n "$RESERVA" ] && pre_args+=(--reserva "$RESERVA")
[ -n "$GERACAO" ] && pre_args+=(--geracao "$GERACAO")
[ -n "$pane_obs2" ] && pre_args+=(--pane "$pane_obs2")
[ -n "$sessao_obs2" ] && pre_args+=(--sessao "$sessao_obs2")
[ -n "$PR_URL" ] && pre_args+=(--pr "$PR_URL")
[ -n "$SHA" ] && pre_args+=(--sha "$SHA")

pre_rc=0
pre_out=$(orq "${pre_args[@]}" 2>&1) || pre_rc=$?
if [ "$pre_rc" -ne 0 ]; then
  orq us retomada atualizar "$US" --chave "$CHAVE" --status impedida --impedimento "falha_pre_envio:rc_${pre_rc}" --output json >/dev/null 2>&1 || true
  emitir ocioso_sem_relatorio impedimento "confirmação pré-envio falhou na Central (código $pre_rc); prompt não enviado" \
    --arg agente "$AGENTE" --arg us "$US" --arg impedimento "falha_pre_envio:rc_${pre_rc}" --arg erro "$pre_out" --argjson bloqueia_apenas_us true
  exit 14
fi
pre_ok=$(jq -r '.autorizada // false' <<<"$pre_out" 2>/dev/null || echo "false")
pre_acao=$(jq -r '.acao // ""' <<<"$pre_out" 2>/dev/null || echo "")
pre_imp=$(jq -r '.impedimento // "autorizacao_perdida_no_envio"' <<<"$pre_out" 2>/dev/null || echo "autorizacao_perdida_no_envio")
if [ "$pre_ok" != "true" ] || [ "$pre_acao" != "confirmado_pre_envio" ]; then
  if [ "$pre_acao" = "aguardar_decisao" ]; then
    orq us retomada atualizar "$US" --chave "$CHAVE" --status cancelada --impedimento "$pre_imp" --output json >/dev/null 2>&1 || true
    emitir espera_decisao aguardar_decisao "decisão/pendência aberta antes do envio ($pre_imp); retomada cancelada sem enviar prompt" \
      --arg agente "$AGENTE" --arg us "$US" --arg impedimento "$pre_imp"
    exit 12
  fi
  orq us retomada atualizar "$US" --chave "$CHAVE" --status impedida --impedimento "$pre_imp" --output json >/dev/null 2>&1 || true
  emitir ocioso_sem_relatorio impedimento "autorização ou reserva deixou de ser válida antes do envio ($pre_imp); prompt não enviado" \
    --arg agente "$AGENTE" --arg us "$US" --arg impedimento "$pre_imp" --argjson bloqueia_apenas_us true
  exit 14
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
      orq us retomada atualizar "$US" --chave "$CHAVE" --status impedida --recusa-pre-envio --impedimento "entrega_incompativel_antes_envio" "${upd_tok_args[@]}" --output json >/dev/null 2>&1 || true
      emitir entrega_valida entrega_incompativel "relatório na fronteira do envio recusado pela Central (versao_entrega_incompativel); trava liberada sem envio" \
        --arg agente "$AGENTE" --arg us "$US" --arg impedimento "versao_entrega_incompativel" --arg erro_central "$upd_ent_out" --argjson relatorio "$rel_out_final" --argjson bloqueia_apenas_us true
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
  orq us retomada atualizar "$US" --chave "$CHAVE" --status impedida --recusa-pre-envio --impedimento "pendencia_aberta_no_envio" "${upd_tok_args[@]}" --output json >/dev/null 2>&1 || true
  emitir espera_decisao aguardar_decisao "pendência humana aberta detectada na fronteira do envio; prompt não enviado" \
    --arg agente "$AGENTE" --arg us "$US" --argjson pendencias_abertas "$tem_pend3"
  exit 12
fi

cod3=0
est_json3=$("$WORKERS" estado "$AGENTE" 2>/dev/null) || cod3=$?
pane_obs3=$(jq -r '.pane // ""' <<<"${est_json3:-{}}" 2>/dev/null || true)
sessao_obs3=$(jq -r '.sessao // ""' <<<"${est_json3:-{}}" 2>/dev/null || true)
if [ -z "$pane_alvo" ] || [ "$pane_obs3" != "$pane_alvo" ]; then
  orq us retomada atualizar "$US" --chave "$CHAVE" --status impedida --recusa-pre-envio --impedimento "pane_mudou_no_envio" "${upd_tok_args[@]}" --output json >/dev/null 2>&1 || true
  emitir ocioso_sem_relatorio impedimento "pane mudou ou ficou indeterminado na fronteira do envio (${pane_obs3:-vazio} != ${pane_alvo:-vazio}); prompt não enviado" \
    --arg agente "$AGENTE" --arg us "$US" --arg pane_esperado "$pane_alvo" --arg pane_observado "$pane_obs3" --arg impedimento "pane_mudou_no_envio" --argjson bloqueia_apenas_us true
  exit 14
fi
if [ -n "$sessao_alvo" ] && [ "$sessao_obs3" != "$sessao_alvo" ]; then
  orq us retomada atualizar "$US" --chave "$CHAVE" --status impedida --recusa-pre-envio --impedimento "sessao_mudou_no_envio" "${upd_tok_args[@]}" --output json >/dev/null 2>&1 || true
  emitir ocioso_sem_relatorio impedimento "sessão mudou na fronteira do envio (${sessao_obs3:-vazio} != $sessao_alvo); prompt não enviado" \
    --arg agente "$AGENTE" --arg us "$US" --arg sessao_esperada "$sessao_alvo" --arg sessao_observada "$sessao_obs3" --arg impedimento "sessao_mudou_no_envio" --argjson bloqueia_apenas_us true
  exit 14
fi
if [ "$cod3" -ne 10 ] && [ "$cod3" -ne 12 ]; then
  orq us retomada atualizar "$US" --chave "$CHAVE" --status impedida --recusa-pre-envio --impedimento "estado_inseguro_$cod3" "${upd_tok_args[@]}" --output json >/dev/null 2>&1 || true
  emitir ocioso_sem_relatorio impedimento "estado inseguro na fronteira do envio (código $cod3); prompt não enviado" \
    --arg agente "$AGENTE" --arg us "$US" --arg impedimento "estado_inseguro_$cod3" --argjson bloqueia_apenas_us true
  exit 14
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
