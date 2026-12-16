#!/bin/bash
# Registra achado de revisão por classe de causa e PR na Central (`orq`) e,
# na 2ª ocorrência instrui matriz de variantes, na 3ª cria (idempotentemente, sem colisão
# entre repositórios/PRs/ciclos) uma única pendência de decisão com evidências e alternativas (US #145).
#
# Também suporta aprovação de PR no SHA (`--aprovar-pr`) para impedir reabertura
# com SHA inalterado.
#
# Uso:
#   registrar-recorrencia.sh --us <ref> --rodada <n> --pr <url> --classe <slug>
#                            --severidade bloqueante|serio|menor --variante <texto>
#                            [--sha <sha>] [--modelo <id>] [--esforco <e>]
#                            [--regressao] [--falso-aceite] [--evidencia <texto>]
#                            [--pendencias-dir <dir>] [--autor <nome>]
#   registrar-recorrencia.sh --aprovar-pr --us <ref> --rodada <n> --pr <url> --sha <sha> [--modelo <id>]
#
# Saída: objeto JSON numa linha.
# Códigos de saída:
#   0  registrado (corrigir_caso, corrigir_classe_com_matriz, interromper_e_decidir, decisao_resolvida ou pr_aprovada)
#   3  PR já aprovada no mesmo SHA (reabertura recusada)
#   2  uso / ambiente
#   1  erro da Central

set -euo pipefail

APROVAR_PR=0
US=""
RODADA=""
PR_URL=""
CLASSE=""
SEVERIDADE=""
VARIANTE=""
SHA=""
MODELO=""
ESFORCO=""
REGRESSAO=0
FALSO_ACEITE=0
EVIDENCIA=""
PENDENCIAS_DIR=""
AUTOR="coordenador"

emitir() {
  jq -cn "$@"
}

uso() {
  emitir --arg sinal uso --arg resumo "$1" '{sinal: $sinal, resumo: $resumo}'
  exit 2
}

while [ $# -gt 0 ]; do
  case "$1" in
    --aprovar-pr) APROVAR_PR=1; shift ;;
    --us) US="${2:-}"; shift 2 ;;
    --rodada) RODADA="${2:-}"; shift 2 ;;
    --pr) PR_URL="${2:-}"; shift 2 ;;
    --classe) CLASSE="${2:-}"; shift 2 ;;
    --severidade) SEVERIDADE="${2:-}"; shift 2 ;;
    --variante) VARIANTE="${2:-}"; shift 2 ;;
    --sha) SHA="${2:-}"; shift 2 ;;
    --modelo) MODELO="${2:-}"; shift 2 ;;
    --esforco) ESFORCO="${2:-}"; shift 2 ;;
    --regressao) REGRESSAO=1; shift ;;
    --falso-aceite) FALSO_ACEITE=1; shift ;;
    --evidencia) EVIDENCIA="${2:-}"; shift 2 ;;
    --pendencias-dir) PENDENCIAS_DIR="${2:-}"; shift 2 ;;
    --autor) AUTOR="${2:-coordenador}"; shift 2 ;;
    -h|--help)
      awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"
      exit 0 ;;
    *) uso "opção desconhecida: $1" ;;
  esac
done

for cmd in jq orq; do
  command -v "$cmd" >/dev/null 2>&1 || uso "falta $cmd no PATH"
done

[ -n "$US" ] || uso "falta --us"
[[ "$RODADA" =~ ^[0-9]+$ ]] && [ "$RODADA" -ge 1 ] || uso "--rodada deve ser inteiro >= 1"
[ -n "$PR_URL" ] || uso "falta --pr"

if [ "$APROVAR_PR" -eq 1 ]; then
  [ -n "$SHA" ] || uso "--aprovar-pr exige --sha"
  args=(us pr-aprovar "$US" --rodada "$RODADA" --pr "$PR_URL" --sha "$SHA" --output json)
  [ -n "$MODELO" ] && args+=(--modelo "$MODELO")
  if out=$(orq "${args[@]}" 2>&1); then
    vigente=$(jq -r '.vigente // false' <<<"$out" 2>/dev/null || echo "false")
    replay=$(jq -r '.replay_ignorado // false' <<<"$out" 2>/dev/null || echo "false")
    if [ "$replay" = "true" ] || [ "$vigente" != "true" ]; then
      vig_bool=false
      [ "$vigente" = "true" ] && vig_bool=true
      jq -cn --arg sinal replay_ignorado --argjson vigente "$vig_bool" --argjson resultado "$out" \
        '{sinal: $sinal, vigente: $vigente, resultado: $resultado}'
      exit 0
    fi
    jq -cn --arg sinal pr_aprovada --argjson vigente true --argjson resultado "$out" \
      '{sinal: $sinal, vigente: $vigente, resultado: $resultado}'
    exit 0
  else
    jq -cn --arg sinal erro --arg erro "$out" '{sinal: $sinal, erro: $erro}'
    exit 1
  fi
fi

[ -n "$CLASSE" ] || uso "falta --classe"
[ -n "$SEVERIDADE" ] || uso "falta --severidade"
[ -n "$VARIANTE" ] || uso "falta --variante"

args=(us achado "$US" --rodada "$RODADA" --pr "$PR_URL" --classe "$CLASSE" --severidade "$SEVERIDADE" --variante "$VARIANTE" --output json)
[ -n "$SHA" ] && args+=(--sha "$SHA")
[ -n "$MODELO" ] && args+=(--modelo "$MODELO")
[ -n "$ESFORCO" ] && args+=(--esforco "$ESFORCO")
[ "$REGRESSAO" -eq 1 ] && args+=(--regressao)
[ "$FALSO_ACEITE" -eq 1 ] && args+=(--falso-aceite)
[ -n "$EVIDENCIA" ] && args+=(--evidencia "$EVIDENCIA")

rc=0
out=$(orq "${args[@]}" 2>&1) || rc=$?
if [ "$rc" -ne 0 ]; then
  cod=$(jq -r '.error.code // ""' <<<"$out" 2>/dev/null || true)
  if [ "$cod" = "pr_ja_aprovada_mesmo_sha" ]; then
    jq -cn --arg sinal pr_ja_aprovada_mesmo_sha --arg pr "$PR_URL" --arg sha "$SHA" --arg erro "$out" \
      '{sinal: $sinal, pr_url: $pr, sha: $sha, erro: $erro}'
    exit 3
  fi
  jq -cn --arg sinal erro --arg erro "$out" '{sinal: $sinal, erro: $erro}'
  exit 1
fi

acao=$(jq -r '.avaliacao.acao // "corrigir_caso"' <<<"$out")
ocorrencias=$(jq -r '.avaliacao.ocorrencias_rodadas // 1' <<<"$out")
ciclo=$(jq -r '.achado.ciclo // 1' <<<"$out")
# S5: usa SEMPRE a URL canônica devolvida pela API (ex.: .../pull/76, sem /files) e o ID/sequência
# único da escalada para derivar o slug e vincular o arquivo à decisão exata (Opção 1A)!
pr_canonica=$(jq -r '.achado.pr_url // .avaliacao.pr_url // ""' <<<"$out")
[ -n "$pr_canonica" ] || pr_canonica="$PR_URL"
esc_seq=$(jq -r '.avaliacao.decisao_unica.sequencia // 1' <<<"$out")
esc_cod=$(jq -r '.avaliacao.decisao_unica.escalada_codigo // ""' <<<"$out")
pend_arquivo=""
aviso=""

# S5: na 3ª ocorrência, gera (uma única vez por episódio de escalada, com slug determinístico
# incluindo URL canônica + repo + PR + ciclo + classe + episódio + hash curto e escrita atômica)
# o arquivo Markdown completo de decisão contendo o código único da escalada.
if [ "$acao" = "interromper_e_decidir" ]; then
  if [ -z "$PENDENCIAS_DIR" ]; then
    aviso="pendencias_dir_nao_informado"
  else
    mkdir -p "$PENDENCIAS_DIR"
    repo=$(printf '%s' "$pr_canonica" | sed -E 's#^https?://[^/]+/##; s#/(pull|-/merge_requests)/[0-9]+.*$##; s#.*/##' | tr '[:upper:]' '[:lower:]' | tr -c 'a-z0-9_-' '-')
    pr_num=$(printf '%s' "$pr_canonica" | sed -E 's#^.*/(pull|-/merge_requests)/([0-9]+).*$#\2#' | grep -oE '^[0-9]+$' || echo "pr")
    hash6=$(printf '%s|%s|%s|%s' "$pr_canonica" "$ciclo" "$CLASSE" "$esc_seq" | sha256sum | cut -c1-6)
    base_slug=$(printf 'dec-%s-pr%s-c%s-%s-e%s' "$repo" "$pr_num" "$ciclo" "$CLASSE" "$esc_seq" | tr '[:upper:]' '[:lower:]' | tr -c 'a-z0-9_-' '-' | sed -E 's/-+/-/g; s/^-//; s/-$//' | cut -c1-52 | sed 's/-$//')
    slug="${base_slug}-${hash6}"
    pend_arquivo="${PENDENCIAS_DIR}/${slug}.md"
    if [ ! -e "$pend_arquivo" ]; then
      variantes_md=$(jq -r '.avaliacao.variantes_anteriores[]? | "- " + .' <<<"$out")
      modelos_txt=$(jq -r '.avaliacao.modelos_envolvidos | join(", ")' <<<"$out")
      tmp=$(mktemp "${PENDENCIAS_DIR}/.${slug}.XXXXXX.tmp")
      cat >"$tmp" <<EOF
---
tipo: decisao
titulo: Recorrência da classe ${CLASSE} na PR ${repo}#${pr_num} (${ocorrencias}ª ocorrência, ciclo ${ciclo}, escalada ${esc_seq})
autor: ${AUTOR}
opcoes:
  - id: 1
    titulo: Redesenhar a invariante da classe ${CLASSE} antes de nova rodada
    descricao: Unifica a fonte de verdade da classe e elimina todas as variantes em uma única transação/contrato; evita novas devoluções no mesmo desenho.
    recomendada: true
    acao: resolver_episodio
  - id: 2
    titulo: Aceitar limite documentado e isolar a variante residual
    descricao: Encerra o ciclo atual registrando limite explícito no relatório e abrindo story dedicada se necessário; mantém escopo menor agora.
    acao: resolver_episodio
---
## Contexto
A classe de causa \`${CLASSE}\` recorreu em ${ocorrencias} rodadas distintas na PR ${pr_canonica} (US ${US}, ciclo ${ciclo}, escalada \`${esc_cod:-e${esc_seq}}\`, modelos envolvidos: ${modelos_txt:-nao_informado}).

Variantes registradas:
${variantes_md}

## Pergunta
Como devemos prosseguir diante da ${ocorrencias}ª ocorrência da classe \`${CLASSE}\` nesta PR (${repo}#${pr_num}, escalada \`${esc_cod:-e${esc_seq}}\`): redesenhar a invariante antes de nova rodada ou aceitar o limite documentado?

## Recomendação
Opção 1 (redesenhar a invariante da classe antes de nova rodada), para interromper o acúmulo de devoluções pontuais no mesmo desenho.

## O que fica bloqueado
Apenas novas rodadas de correção da PR ${pr_canonica} na US ${US}. Demais PRs já aprovadas e outras US da onda seguem em execução normalmente.

## Evidências
- Escalada: ${esc_cod:-e${esc_seq}} (episódio ${esc_seq})
- PR: ${pr_canonica}
- Classe de causa: ${CLASSE} (${ocorrencias} rodadas, ciclo ${ciclo})
- SHA mais recente: ${SHA:-nao_informado}
- Última variante: ${VARIANTE}
EOF
      # Escrita concorrente segura: link atômico falha se outro processo já criou o destino
      if ! ln "$tmp" "$pend_arquivo" 2>/dev/null; then
        rm -f "$tmp"
      else
        rm -f "$tmp"
      fi
    fi
    # S5: confirma que o arquivo de pendência realmente existe e não está vazio após a publicação atômica!
    if [ ! -f "$pend_arquivo" ] || [ ! -s "$pend_arquivo" ]; then
      jq -cn --arg sinal erro --arg erro "falha ao publicar pendência em $pend_arquivo" '{sinal: $sinal, erro: $erro}'
      exit 1
    fi
  fi
fi

jq -cn \
  --arg sinal "$acao" \
  --arg pendencia_arquivo "$pend_arquivo" \
  --arg aviso "$aviso" \
  --argjson resultado "$out" \
  '{sinal: $sinal, pendencia_arquivo: (if $pendencia_arquivo == "" then null else $pendencia_arquivo end), aviso: (if $aviso == "" then null else $aviso end), resultado: $resultado}'
exit 0
