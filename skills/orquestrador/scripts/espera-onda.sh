#!/bin/bash
# Espera armada do coordenador (references/acompanhamento.md#worker-ativo-implica-espera-armada):
# sai no primeiro sinal que exige o coordenador de volta.
#
# LEITURA de estado (`herdr-workers.sh estado`, `orq pend list`, `gh pr view` / `glab mr view`)
# e, com `--onda`, CONSUMO PERSISTENTE do aviso na Central (`orq pend consumir-aviso`) para
# disputar entrega única com o daemon. Feito para `run_in_background` no Claude Code (o
# fim do comando acorda o turno) ou para rodar com --limite-s curto, em laço,
# dentro do turno do Codex.
#
# Uso:
#   espera-onda.sh <agente>=<relatorio> [<agente>=<relatorio> ...]
#                  [--parado-s N]      (padrão 600, máx. 7200) parado = idle/done sem relatório
#                  [--background-s N]  (padrão 3600, máx. 7200) parado com shell/Monitor em background
#                  [--limite-s N]      (padrão 6600, máx. 7200) nunca espera indefinida
#                  [--intervalo-s N]   (padrão 30, máx. 600)  pausa entre voltas
#                  [--onda <id>]       vigia pendência respondida da onda
#                  [--ignorar <chave>] (repetível) com --onda: não dispara por essa chave
#                  [--mr <url>]        vigia de merge (GitHub: gh; demais: glab)
#                  [--sha <sha>]       exige SHA válido no relatório (via validar-relatorio.py)
#                  [--rodada <n>]      exige rodada válida no relatório (via validar-relatorio.py)
#                  [--inicio-epoch ts] rejeita relatório mais antigo que esse epoch
#                  [--sair-pos-background] sai com código 11 (`pos-background`) assim que o
#                                      processo em background cessa sem relatório válido
#                  [--pos-background-s N] tolerância após cessar background antes de sair (padrão 0)
#                  [--pendencia-aberta-us <ref>] não dispara `parado` enquanto a US tiver pendência aberta na onda
#
# Relatório: conta o arquivo regular não vazio. O worker deve gravá-lo por
# `.<nome>.tmp` + `mv` (atômico); um relatório escrito aos poucos sairia no
# primeiro byte.
#
# Pendência (--onda):
# - Lote (`eh_lote == true`): detecta resposta nova ou parcial por item onde
#   `resposta_versao > avisada_versao` (inclusive com pai aberto sem `respondida_em`),
#   consumindo cada item individualmente com `orq pend consumir-aviso --item <cod>=<ver>`.
# - Avulsa (`eh_lote != true`): exige `avisada_em` vazio e `resposta_versao > avisada_versao`
#   (imune a relógio em respostas alteradas) ou `respondida_em >= inicio` em formato legado,
#   consumindo com `orq pend consumir-aviso --versao <n>`.
# - Em ambos os casos, só emite saída 6 para consumos confirmados (exit 0); disputa perdida
#   (`aviso_ja_reivindicado` / `aviso_reservado_em_curso`) não gera erro, enquanto conflitos
#   reais (ex.: `versao_inexistente`) ou falhas operacionais acumulam até saída 9.
# `--ignorar <chave>` (ex.: `infra-2025/438#P1`) suprime chaves já tratadas.
#
# MR (--mr): com URL do GitLab no formato `.../-/merge_requests/<n>` o script
# passa `-R <grupo/projeto>` ao `glab`, que então funciona de qualquer cwd.
# Fora desse formato, o `glab mr view <url>` exige cwd dentro de um repositório.
#
# Parado com processo em background: `idle`/`done` não prova worker parado se o
# agente deixou um shell ou um Monitor rodando (ondas 219/220, 2026-11-12: duas
# falsas anomalias). Com o agente `idle`/`done` a espera consulta
# `herdr-workers.sh filhos`, que lê a árvore de processos do pane por pid
# (`herdr pane process-info` + ps; nunca pgrep -f nem a linha de comando). Sem
# filho, vale --parado-s e o sinal `parado` (5). Com shell/Monitor ainda rodando,
# o contador de --parado-s não corre: a espera imprime uma linha
# `espera-onda: aviso=...` (não é sinal) e conta um limite próprio, --background-s
# (padrão 3600), ao fim do qual sai com `parado-background` (10), que o
# coordenador trata como "parado há muito, com processo ainda vivo" e não como
# anomalia comum. Trocar de situação (com/sem filho) recomeça o contador;
# `working` zera tudo.
#
# Existe porque o laço de espera escrito na hora pelo agente quebrou mais de
# uma vez: `espera.sh` reescrito ao menos 7 vezes em sessões diferentes;
# `${!R[@]}` deu "bad substitution" sob zsh e matou a espera da onda no ato;
# um filtro `select(.projeto=="orq")` em campo inexistente deixaria a
# pendência respondida sem disparar nunca; e 58 erros de `jq` vieram de ler
# texto de `pane read` em vez do JSON de `herdr agent get`. Este script é
# bash explícito (roda igual chamado do bash, zsh ou fish), lê o estado do
# agente só por `herdr-workers.sh estado` e SEMPRE imprime a linha final:
#   espera-onda: sinal=<nome> <detalhe>
#
# Saída (um código por sinal):
#   0  relatorio          relatório gravado (detalhe: agente e caminho)
#   1  blocked            worker `blocked`
#   2  uso / ambiente     argumento inválido, comando ausente
#   3  limite             limite de tempo, sem outro sinal
#   4  pane-sumido        o agente não existe mais (`agent_not_found`)
#   5  parado             idle/done sem relatório por --parado-s seguidos
#                         (`working` zera o contador)
#   6  pendencia          resposta nova em `orq pend list --respondidas` (--onda)
#   7  mr                 MR/PR mesclada ou fechada (detalhe: estado)
#   8  herdr-indisponivel o estado do agente falhou 5 voltas seguidas
#   9  fonte-indisponivel `orq` (--onda) ou `gh`/`glab` (--mr) falhou 5 voltas
#                         seguidas; o detalhe diz qual e o último erro
#  10  parado-background idle/done sem relatório por --background-s seguidos com
#                        shell/Monitor em background ainda rodando (detalhe: pids)
#  11  pos-background    processo em background cessou sem relatório válido (--sair-pos-background;
#                        detalhe traz `fim_testes_em=<UTC>` para revalidação e retomada)
# Cada chamada externa roda sob `timeout` (20 s, nunca além do tempo que resta
# do limite); travar conta como falha. Ordem de conferência a cada volta:
# relatório, pendência, MR, estado dos agentes, limite.

set -euo pipefail

AQUI=$(cd "${BASH_SOURCE[0]%/*}" && pwd)
WORKERS="$AQUI/herdr-workers.sh"
VALIDAR_REL="$AQUI/validar-relatorio.py"

PARADO_S=600
BACKGROUND_S=3600
LIMITE_S=6600
INTERVALO_S=30
CHAMADA_S=20
FALHAS_MAX=5
ONDA=""
MR=""
SHA=""
RODADA=0
INICIO_EPOCH=0
SAIR_POS_BG=0
POS_BG_S=0
PEND_ABERTA_US=""
AGENTES=()
RELATORIOS=()
IGNORAR=()

uso() {
  echo "uso: $0 <agente>=<relatorio> [...] [--parado-s N] [--background-s N] [--limite-s N] [--intervalo-s N] [--onda <id>] [--ignorar <chave>] [--mr <url>]" >&2
  echo "espera-onda: sinal=uso $1"
  exit 2
}

# numero <opção> <valor> <máximo>: inteiro decimal (zeros à esquerda não viram octal).
numero() {
  [[ "${2:-}" =~ ^[0-9]{1,9}$ ]] || uso "$1 pede um número inteiro"
  NUM=$((10#$2))
  [ "$NUM" -le "$3" ] || uso "$1 aceita no máximo $3"
}

while [ $# -gt 0 ]; do
  case "$1" in
    --parado-s) numero "$1" "${2:-}" 7200; PARADO_S=$NUM; shift 2 ;;
    --background-s) numero "$1" "${2:-}" 7200; BACKGROUND_S=$NUM; shift 2 ;;
    --limite-s) numero "$1" "${2:-}" 7200; LIMITE_S=$NUM; shift 2 ;;
    --intervalo-s) numero "$1" "${2:-}" 600; INTERVALO_S=$NUM; shift 2 ;;
    --onda) numero "$1" "${2:-}" 999999999; ONDA=$NUM; shift 2 ;;
    --ignorar) [ -n "${2:-}" ] || uso "--ignorar pede a chave"; IGNORAR+=("$2"); shift 2 ;;
    --mr) [ -n "${2:-}" ] || uso "--mr pede a URL"; MR=$2; shift 2 ;;
    --sha) [ -n "${2:-}" ] || uso "--sha pede o hash"; SHA=$2; shift 2 ;;
    --rodada) numero "$1" "${2:-}" 999999; RODADA=$NUM; shift 2 ;;
    --inicio-epoch) numero "$1" "${2:-}" 9999999999; INICIO_EPOCH=$NUM; shift 2 ;;
    --sair-pos-background) SAIR_POS_BG=1; shift ;;
    --pos-background-s) numero "$1" "${2:-}" 7200; POS_BG_S=$NUM; shift 2 ;;
    --pendencia-aberta-us) [ -n "${2:-}" ] || uso "--pendencia-aberta-us pede a ref da US"; PEND_ABERTA_US=$2; shift 2 ;;
    -h|--help)
      awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"
      exit 0 ;;
    --*) uso "opção desconhecida: $1" ;;
    *=*)
      [ -n "${1%%=*}" ] && [ -n "${1#*=}" ] || uso "esperava <agente>=<relatorio>, veio: $1"
      AGENTES+=("${1%%=*}")
      RELATORIOS+=("${1#*=}")
      shift ;;
    *) uso "esperava <agente>=<relatorio>, veio: $1" ;;
  esac
done

[ "${#AGENTES[@]}" -gt 0 ] || uso "informe ao menos um <agente>=<relatorio>"
[ "$INTERVALO_S" -ge 1 ] || uso "--intervalo-s precisa ser 1 ou mais"
if [ "${#IGNORAR[@]}" -gt 0 ] && [ -z "$ONDA" ]; then uso "--ignorar só vale com --onda"; fi

precisa=(herdr jq timeout)
if [ -n "$ONDA" ]; then precisa+=(orq); fi
if [ -n "$SHA" ] || [ "$RODADA" -gt 0 ] || [ "$INICIO_EPOCH" -gt 0 ]; then precisa+=(python3); fi
if [ -n "$MR" ]; then
  case "$MR" in
    *github.com*) precisa+=(gh) ;;
    *) precisa+=(glab) ;;
  esac
fi
for cmd in "${precisa[@]}"; do
  command -v "$cmd" >/dev/null 2>&1 || { echo "falta \`$cmd\` no PATH" >&2; echo "espera-onda: sinal=uso falta $cmd"; exit 2; }
done
[ -x "$WORKERS" ] || { echo "falta $WORKERS" >&2; echo "espera-onda: sinal=uso falta herdr-workers.sh"; exit 2; }

fim() {  # fim <código> <sinal> <detalhe>
  printf 'espera-onda: sinal=%s %s\n' "$2" "$3"
  exit "$1"
}

inicio=$(date +%s)

# Extrai .error.code do envelope JSON em stderr do orq (tolerando avisos de versão e multilinha).
extrair_codigo_erro_orq() {
  local txt="${1:-}"
  [ -n "$txt" ] || { printf ''; return 0; }
  jq -rn --arg s "$txt" '
    ($s | indices("{")) as $idxs |
    [ $idxs[] | ($s[.:] | try fromjson catch null)
      | select(type == "object" and (.error.code? | type == "string" and length > 0))
      | .error.code ]
    | first // ""
  ' 2>/dev/null || true
}

# chamar <comando> [args...]: roda sob `timeout`, nunca além do que resta do limite.
chamar() {
  local resta=$((LIMITE_S - ($(date +%s) - inicio)))
  local t=$CHAMADA_S
  [ "$resta" -lt "$t" ] && t=$resta
  [ "$t" -ge 1 ] || t=1
  timeout "$t" "$@"
}

# Alvo do glab: com URL `.../-/merge_requests/<n>`, `<n> -R <grupo/projeto>`.
MR_ARGS=("$MR")
if [ -n "$MR" ] && [[ "$MR" =~ ^https?://[^/]+/(.+)/-/merge_requests/([0-9]+) ]]; then
  MR_ARGS=("${BASH_REMATCH[2]}" -R "${BASH_REMATCH[1]}")
fi

n=${#AGENTES[@]}
parado_desde=()
com_filho=()  # 1 quando a contagem de parado em curso é a do background
pos_bg_desde=()
fim_testes_utc=()
falhas=()
falhas_filhos=()  # S6: contador separado para falhas de process-info/filhos (não zerado por agent get saudável)
for ((i = 0; i < n; i++)); do parado_desde+=(0); com_filho+=(0); pos_bg_desde+=(0); fim_testes_utc+=(""); falhas+=(0); falhas_filhos+=(0); done
falhas_pend=0
falhas_mr=0
erro_pend=""
erro_mr=""

ign='[]'
if [ "${#IGNORAR[@]}" -gt 0 ]; then ign=$(printf '%s\n' "${IGNORAR[@]}" | jq -R . | jq -sc .); fi

printf 'espera-onda: armada com %d agente(s), parado %ss, background %ss, limite %ss\n' "$n" "$PARADO_S" "$BACKGROUND_S" "$LIMITE_S"

while :; do
  agora=$(date +%s)

  for ((i = 0; i < n; i++)); do
    if [ -f "${RELATORIOS[$i]}" ] && [ -s "${RELATORIOS[$i]}" ]; then
      if [ -n "$SHA" ] || [ "$RODADA" -gt 0 ] || [ "$INICIO_EPOCH" -gt 0 ]; then
        v_args=(--arquivo "${RELATORIOS[$i]}")
        [ -n "$SHA" ] && v_args+=(--sha "$SHA")
        [ "$RODADA" -gt 0 ] && v_args+=(--rodada "$RODADA")
        [ "$INICIO_EPOCH" -gt 0 ] && v_args+=(--inicio-epoch "$INICIO_EPOCH")
        if v_out=$(python3 "$VALIDAR_REL" "${v_args[@]}" 2>/dev/null); then
          fim 0 relatorio "agente ${AGENTES[$i]} gravou ${RELATORIOS[$i]}"
        else
          v_mot=$(jq -r '.motivo // "invalido"' <<<"${v_out:-{}}" 2>/dev/null || echo "invalido")
          printf 'espera-onda: aviso=relatorio_invalido agente=%s arquivo=%s motivo=%s\n' "${AGENTES[$i]}" "${RELATORIOS[$i]}" "$v_mot"
        fi
      else
        fim 0 relatorio "agente ${AGENTES[$i]} gravou ${RELATORIOS[$i]}"
      fi
    fi
  done

  if [ -n "$ONDA" ]; then
    # US #158 / #181: separa stderr (avisos de versão da API) da listagem JSON, suporta lotes com
    # resposta parcial (pai aberto sem respondida_em) e consome cada item/versão individualmente
    # via `orq pend consumir-aviso`, distinguindo disputa (exit 4) de falha operacional.
    pend_err=$(mktemp "${TMPDIR:-/tmp}/espera-onda-pend.XXXXXX")
    pend_rc=0
    pend=$(chamar orq pend list --respondidas --onda "$ONDA" --output json 2>"$pend_err") || pend_rc=$?
    pend_err_txt=$(cat "$pend_err" 2>/dev/null || true)
    rm -f "$pend_err"
    if [ "$pend_rc" -eq 0 ] &&
       novas=$(jq -c --argjson ini "$inicio" --argjson ign "$ign" '
         if type != "array" then error("saída não é lista") else . end
         | [ .[] | select(((.chave // "") as $c | $ign | index($c)) | not)
                 | select(
                     if (.eh_lote == true) then
                       ([(.itens // [])[] | ((.resposta_versao // 0) > (.avisada_versao // 0))] | any)
                     else
                       (((.avisada_em // "") == "") and
                        (
                          if ((.resposta_versao // 0) > 0) then
                            (((.resposta_versao // 0) > (.avisada_versao // 0)) and
                             (((.avisada_versao // 0) > 0) or ((.respondida_em // "") == "") or (((.respondida_em // "" | sub("\\.[0-9]+"; "") | try fromdateiso8601 catch 0)) >= $ini)))
                          else
                            (((.respondida_em // "" | sub("\\.[0-9]+"; "") | try fromdateiso8601 catch 0)) >= $ini)
                          end
                        ))
                     end
                   ) ]
       ' <<<"$pend" 2>&1); then
      qtd=$(jq 'length' <<<"$novas")
      if [ "$qtd" -gt 0 ]; then
        chaves_ganhas=()
        erro_consumo=0
        ultimo_erro_consumo=""
        while IFS= read -r item_json; do
          [ -n "$item_json" ] || continue
          ch=$(jq -r '.chave // ""' <<<"$item_json")
          [ -n "$ch" ] || continue
          eh_lote=$(jq -r '.eh_lote // false' <<<"$item_json")
          if [ "$eh_lote" = "true" ]; then
            itens_ganhos=()
            while IFS= read -r iv; do
              [ -n "$iv" ] || continue
              c_err=$(mktemp "${TMPDIR:-/tmp}/espera-onda-cons.XXXXXX")
              cons_rc=0
              chamar orq pend consumir-aviso "$ch" --por espera --tipo resposta --item "$iv" >/dev/null 2>"$c_err" || cons_rc=$?
              c_err_txt=$(cat "$c_err" 2>/dev/null || true)
              rm -f "$c_err"
              if [ "$cons_rc" -eq 0 ]; then
                itens_ganhos+=("$iv")
              elif [ "$cons_rc" -eq 4 ]; then
                c_cod=$(extrair_codigo_erro_orq "$c_err_txt")
                if [ "$c_cod" != "aviso_ja_reivindicado" ] && [ "$c_cod" != "aviso_reservado_em_curso" ]; then
                  erro_consumo=1
                  ultimo_erro_consumo="${c_cod:-exit 4}: ${c_err_txt:-conflito inesperado}"
                fi
              else
                erro_consumo=1
                ultimo_erro_consumo="${c_err_txt:-exit $cons_rc}"
              fi
            done < <(jq -r '(.itens // [])[] | select((.resposta_versao // 0) > (.avisada_versao // 0)) | "\(.codigo)=\(.resposta_versao)"' <<<"$item_json")
            if [ "${#itens_ganhos[@]}" -gt 0 ]; then
              chaves_ganhas+=("${ch}(${itens_ganhos[*]})")
            fi
          else
            ver=$(jq -r 'if ((.resposta_versao // 0) | tonumber) >= 1 then .resposta_versao else 1 end' <<<"$item_json")
            c_err=$(mktemp "${TMPDIR:-/tmp}/espera-onda-cons.XXXXXX")
            cons_rc=0
            chamar orq pend consumir-aviso "$ch" --por espera --tipo resposta --versao "$ver" >/dev/null 2>"$c_err" || cons_rc=$?
            c_err_txt=$(cat "$c_err" 2>/dev/null || true)
            rm -f "$c_err"
            if [ "$cons_rc" -eq 0 ]; then
              chaves_ganhas+=("$ch")
            elif [ "$cons_rc" -eq 4 ]; then
              c_cod=$(extrair_codigo_erro_orq "$c_err_txt")
              if [ "$c_cod" != "aviso_ja_reivindicado" ] && [ "$c_cod" != "aviso_reservado_em_curso" ]; then
                erro_consumo=1
                ultimo_erro_consumo="${c_cod:-exit 4}: ${c_err_txt:-conflito inesperado}"
              fi
            else
              erro_consumo=1
              ultimo_erro_consumo="${c_err_txt:-exit $cons_rc}"
            fi
          fi
        done < <(jq -c '.[]' <<<"$novas")
        if [ "${#chaves_ganhas[@]}" -gt 0 ]; then
          falhas_pend=0
          fim 6 pendencia "${#chaves_ganhas[@]} resposta(s) nova(s) na onda $ONDA: ${chaves_ganhas[*]}"
        elif [ "$erro_consumo" -eq 1 ]; then
          falhas_pend=$((falhas_pend + 1))
          erro_pend=$(printf '%s' "$ultimo_erro_consumo" | head -c 200 | tr '\n' ' ')
          if [ "$falhas_pend" -ge "$FALHAS_MAX" ]; then
            fim 9 fonte-indisponivel "orq pend consumir-aviso falhou $FALHAS_MAX voltas seguidas: $erro_pend"
          fi
        else
          # Todos os itens estavam em disputa/consumidos pelo daemon (exit 4): não é erro de fonte.
          falhas_pend=0
        fi
      else
        falhas_pend=0
      fi
    else
      falhas_pend=$((falhas_pend + 1))
      erro_pend=$(printf '%s' "${novas:-${pend_err_txt:-$pend}}" | head -c 200 | tr '\n' ' ')
      if [ "$falhas_pend" -ge "$FALHAS_MAX" ]; then
        fim 9 fonte-indisponivel "orq pend list falhou $FALHAS_MAX voltas seguidas: $erro_pend"
      fi
    fi
  fi

  if [ -n "$MR" ]; then
    if case "$MR" in
         *github.com*) saida=$(chamar gh pr view "$MR" --json state -q '.state' 2>&1) ;;
         *) saida=$(chamar glab mr view "${MR_ARGS[@]}" --output json 2>&1) &&
            saida=$(jq -r '.state // ""' <<<"$saida" 2>&1) ;;
       esac; then
      falhas_mr=0
      minusculo=$(printf '%s' "$saida" | tr '[:upper:]' '[:lower:]')
      case "$minusculo" in
        merged|closed) fim 7 mr "$MR está $minusculo" ;;
      esac
    else
      falhas_mr=$((falhas_mr + 1))
      erro_mr=$(printf '%s' "$saida" | head -c 200 | tr '\n' ' ')
      if [ "$falhas_mr" -ge "$FALHAS_MAX" ]; then
        fim 9 fonte-indisponivel "consulta da MR $MR falhou $FALHAS_MAX voltas seguidas: $erro_mr"
      fi
    fi
  fi

  for ((i = 0; i < n; i++)); do
    cod=0
    chamar "$WORKERS" estado "${AGENTES[$i]}" >/dev/null 2>&1 || cod=$?
    st=""
    case "$cod" in
      0) st=working ;;
      10) st=idle ;;
      12) st="done" ;;
      14) st=desconhecido ;;
      11) fim 1 blocked "agente ${AGENTES[$i]} está blocked" ;;
      13) fim 4 pane-sumido "agente ${AGENTES[$i]} não existe mais" ;;
    esac
    if [ -z "$st" ]; then  # 1, 2, 124 (timeout) ou outro: sem leitura
      falhas[i]=$((falhas[i] + 1))
      if [ "${falhas[$i]}" -ge "$FALHAS_MAX" ]; then
        fim 8 herdr-indisponivel "estado de ${AGENTES[$i]} sem leitura em $FALHAS_MAX voltas seguidas (último código $cod)"
      fi
      continue
    fi
    falhas[i]=0

    if [ "$st" = working ]; then
      parado_desde[i]=0
      com_filho[i]=0
      pos_bg_desde[i]=0
      fim_testes_utc[i]=""
      falhas_filhos[i]=0
      continue
    fi

    # Se há pendência humana aberta para a US vigiada, o agente está em espera_decisao (não parado).
    if [ -n "$ONDA" ] && [ -n "$PEND_ABERTA_US" ]; then
      if p_ab=$(chamar orq pend list --abertas --onda "$ONDA" --output json 2>/dev/null); then
        qtd_ab=$(jq --arg us "$PEND_ABERTA_US" '[.[] | select((.us // "") == $us and (.estado // "") == "aberta")] | length' <<<"$p_ab" 2>/dev/null || echo 0)
        if [ "$qtd_ab" -gt 0 ]; then
          parado_desde[i]=0
          com_filho[i]=0
          pos_bg_desde[i]=0
          continue
        fi
      fi
    fi

    # idle/done/desconhecido: há shell ou Monitor em background no pane?
    # S2: falha na leitura de filhos (código != 0 e != 10) NÃO prova fim do background!
    # Preserva o estado anterior de background e conta como falha de observação do Herdr.
    bg=0
    pids=""
    saida_filhos=$(chamar "$WORKERS" filhos "${AGENTES[$i]}" 2>/dev/null) && cod=0 || cod=$?
    if [ "$cod" -eq 10 ]; then
      bg=1
      falhas_filhos[i]=0
      pids=$(jq -r '[.filhos[]? | "\(.nome)(\(.pid))"] | join(" ")' <<<"$saida_filhos" 2>/dev/null || true)
    elif [ "$cod" -eq 0 ]; then
      falhas_filhos[i]=0
    else
      # S2/S6: em --sair-pos-background ou quando já havia filho ativo, falha de leitura é incerteza
      # e acumula em contador próprio (não zerado por agent get saudável!).
      if [ "$SAIR_POS_BG" -eq 1 ] || [ "${com_filho[$i]}" -eq 1 ]; then
        falhas_filhos[i]=$((falhas_filhos[i] + 1))
        printf 'espera-onda: aviso=observacao_incerta agente=%s filhos_codigo=%s falhas=%s\n' "${AGENTES[$i]}" "$cod" "${falhas_filhos[$i]}"
        if [ "${falhas_filhos[$i]}" -ge "$FALHAS_MAX" ]; then
          fim 8 herdr-indisponivel "observação de filhos de ${AGENTES[$i]} falhou $FALHAS_MAX voltas seguidas (último código $cod)"
        fi
        continue
      fi
    fi

    # Transição de background ativo -> cessou sem relatório válido:
    if [ "$SAIR_POS_BG" -eq 1 ]; then
      if [ "${com_filho[$i]}" -eq 1 ] && [ "$bg" -eq 0 ]; then
        pos_bg_desde[i]=$agora
        fim_testes_utc[i]=$(date -u +%Y-%m-%dT%H:%M:%SZ)
      fi
      if [ "${pos_bg_desde[$i]}" -gt 0 ] && [ "$bg" -eq 0 ] && [ $((agora - pos_bg_desde[i])) -ge "$POS_BG_S" ]; then
        fim 11 pos-background "agente ${AGENTES[$i]} $st após fim de background sem relatório válido fim_testes_em=${fim_testes_utc[$i]}"
      fi
    fi

    if [ "${parado_desde[$i]}" -eq 0 ] || [ "${com_filho[$i]}" -ne "$bg" ]; then
      parado_desde[i]=$agora  # primeira volta parado, ou mudou a situação: recomeça
      if [ "$bg" -eq 1 ]; then
        printf 'espera-onda: aviso=%s %s com processo em background (%s); conta --background-s=%ss, não --parado-s\n' "${AGENTES[$i]}" "$st" "$pids" "$BACKGROUND_S"
      fi
    elif [ "$bg" -eq 1 ] && [ $((agora - parado_desde[i])) -ge "$BACKGROUND_S" ]; then
      fim 10 parado-background "agente ${AGENTES[$i]} $st sem relatório há $((agora - parado_desde[i]))s com processo em background ($pids; limite ${BACKGROUND_S}s)"
    elif [ "$bg" -eq 0 ] && [ $((agora - parado_desde[i])) -ge "$PARADO_S" ]; then
      fim 5 parado "agente ${AGENTES[$i]} $st sem relatório há $((agora - parado_desde[i]))s (limite ${PARADO_S}s)"
    fi
    com_filho[i]=$bg
  done

  if [ $(( $(date +%s) - inicio )) -ge "$LIMITE_S" ]; then
    fim 3 limite "limite de ${LIMITE_S}s atingido sem outro sinal"
  fi
  sleep "$INTERVALO_S"
done
