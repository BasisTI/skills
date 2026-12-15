#!/bin/bash
# Registra achado de revisão por classe de causa e PR na Central (`orq`) e,
# na 2ª ocorrência instrui matriz de variantes, na 3ª cria (idempotentemente)
# uma única pendência de decisão com evidências e alternativas (US #145).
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
#   0  registrado (corrigir_caso, corrigir_classe_com_matriz, interromper_e_decidir ou pr_aprovada)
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
    jq -cn --arg sinal pr_aprovada --argjson resultado "$out" '{sinal: $sinal, resultado: $resultado}'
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
pend_arquivo=""

# Na 3ª ocorrência, gera (uma única vez, slug determinístico) o arquivo Markdown de decisão
if [ "$acao" = "interromper_e_decidir" ] && [ -n "$PENDENCIAS_DIR" ]; then
  mkdir -p "$PENDENCIAS_DIR"
  pr_num=$(printf '%s' "$PR_URL" | grep -oE '[0-9]+$' || echo "pr")
  slug=$(printf 'decisao-%s-pr%s' "$CLASSE" "$pr_num" | tr '[:upper:]' '[:lower:]' | tr -c 'a-z0-9_-' '-' | cut -c1-60 | sed 's/-$//')
  pend_arquivo="${PENDENCIAS_DIR}/${slug}.md"
  if [ ! -e "$pend_arquivo" ]; then
    variantes_md=$(jq -r '.avaliacao.variantes_anteriores[]? | "- " + .' <<<"$out")
    modelos_txt=$(jq -r '.avaliacao.modelos_envolvidos | join(", ")' <<<"$out")
    tmp="${PENDENCIAS_DIR}/.${slug}.md.tmp"
    cat >"$tmp" <<EOF
---
tipo: decisao
titulo: Recorrência da classe ${CLASSE} na PR ${PR_URL} (${ocorrencias}ª ocorrência)
autor: ${AUTOR}
opcoes:
  - id: 1
    titulo: Redesenhar a invariante da classe ${CLASSE} antes de nova rodada
    descricao: Unifica a fonte de verdade da classe e elimina todas as variantes em uma única transação/contrato; evita novas devoluções no mesmo desenho.
    recomendada: true
  - id: 2
    titulo: Aceitar limite documentado e isolar a variante residual
    descricao: Encerra o ciclo atual registrando limite explícito no relatório e abrindo story dedicada se necessário; mantém escopo menor agora.
---
## Contexto
A classe de causa \`${CLASSE}\` recorreu em ${ocorrencias} rodadas distintas na PR ${PR_URL} (US ${US}, modelos envolvidos: ${modelos_txt:-nao_informado}).

Variantes registradas:
${variantes_md}

## Pergunta
Como devemos prosseguir diante da 3ª ocorrência da classe \`${CLASSE}\` nesta PR: redesenhar a invariante antes de nova rodada ou aceitar o limite documentado?

## Recomendação
Opção 1 (redesenhar a invariante da classe antes de nova rodada), para interromper o acúmulo de devoluções pontuais no mesmo desenho.

## O que fica bloqueado
Apenas novas rodadas de correção da PR ${PR_URL} na US ${US}. Demais PRs já aprovadas e outras US da onda seguem em execução normalmente.

## Evidências
- PR: ${PR_URL}
- Classe de causa: ${CLASSE} (${ocorrencias} rodadas)
- SHA mais recente: ${SHA:-nao_informado}
- Última variante: ${VARIANTE}
EOF
    mv "$tmp" "$pend_arquivo"
  fi
fi

jq -cn \
  --arg sinal "$acao" \
  --arg pendencia_arquivo "$pend_arquivo" \
  --argjson resultado "$out" \
  '{sinal: $sinal, pendencia_arquivo: (if $pendencia_arquivo == "" then null else $pendencia_arquivo end), resultado: $resultado}'
exit 0
