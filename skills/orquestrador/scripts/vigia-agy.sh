#!/bin/bash
# Vigia de aprovações do worker agy (references/harnesses.md#agy-antigravity-cli).
#
# O agy pede aprovação para o comando de shell que o modo não libera sozinho
# (`--mode accept-edits`: todos; `--mode auto`: os que ele não julga seguros), e
# quem responde é o coordenador. Este script consulta estado, lê a tela e envia
# teclas via `orq worker *` (funciona tanto em `herdr` TUI quanto em `hc`/`herdr-app`).
# Quando aparece o diálogo "Requesting permission for: … Run this command?",
# passa o comando pelo vigia_agy_classificar.py (lista fechada por palavra):
#   - aprovado: responde "uma vez" (Enter com a opção 1 selecionada) e registra;
#   - qualquer outra coisa: NÃO responde, registra e sai com o sinal `decisao`,
#     para o coordenador ler a tela e decidir.
# Nunca escolhe "sempre nesta conversa" nem a opção que persiste em
# settings.json: só envia `enter`, e só com "> 1. Yes, run command" logo abaixo de
# "Run this command?". Comando que ocupa mais de uma linha na tela sempre para:
# na tela, a quebra feita pela largura do pane não se distingue de uma nova linha
# do comando, que seria outro comando. Cabeçalho, pergunta e opção que persiste
# precisam aparecer uma vez só na tela inteira (o comando pode imitá-los).
#
# LIMITE: evita o acidente de um agente honesto; não é fronteira contra agente
# hostil (o agy lê qualquer arquivo sem aprovação e o build roda o código da
# worktree, que ele edita sem aprovação no auto e no accept-edits).
#
# Feito para `run_in_background` no coordenador: substitui espera genérica
# para o worker agy (que acordaria a cada diálogo, porque o diálogo deixa o
# agente `blocked`). Sai também no relatório gravado. Não vigia MR nem
# pendência: a pendência respondida chega pelo aviso do daemon.
#
# Uso:
#   vigia-agy.sh <agente>=<relatorio> --log <arquivo>
#                [--backend <herdr|hc>] override opcional repassado ao `orq worker`
#                [--onda <id>]          onda opcional repassada ao `orq worker`
#                [--build-slot <caminho>] (repetível) build-slot.sh do projeto
#                [--raiz <dir>]      (repetível) onde caminho absoluto pode ser lido:
#                                    worktree, pasta da US, TMPDIR, ~/.m2/repository…
#                                    Também limita de onde `node` roda arquivo (caminho resolvido).
#                [--escrita <dir>]   (repetível) onde o `mv` pode escrever: o diretório da
#                                    rodada do worker (<pasta da US>/<papel>/r<n>). Nunca a
#                                    pasta da US inteira nem cache. Sem ela, `mv` é `decisao`.
#                [--identidade <dir>] (repetível) diretório de identidade do glab que o
#                                    papel usa: só `GLAB_CONFIG_DIR=<dir>` passa na frente
#                                    de comando (nenhuma outra variável)
#                [--mr-iid <n>]      número da MR da US: com ele passam as escritas do revisor
#                                    nela (`glab mr note <n> -m`, `glab mr update <n> --ready`,
#                                    `glab api --method POST|PUT …/merge_requests/<n>/notes|discussions`).
#                                    Sem ele toda escrita no glab para. Só o revisor da MR recebe.
#                [--limite-s N]      (padrão 6600, máx. 7200)
#                [--ocioso-s N]      (padrão 600, máx. 7200) idle/done sem relatório
#                [--bloqueado-s N]   (padrão 20, máx. 600) blocked sem diálogo reconhecido
#                [--intervalo-s N]   (padrão 3, 1 a 60) pausa entre leituras da tela
#   vigia-agy.sh --classificar '<comando>' [--build-slot <caminho>] [--raiz <dir>] [--escrita <dir>] [--identidade <dir>] [--mr-iid <n>]
#                só classifica (sem orq/Herdr): imprime `aprova` ou `para: <motivo>`
#                e sai 0 (aprova) ou 1 (para).
#
# Log (TSV): instante UTC, decisão (`aprovado`, `parado`, `falha`, `incerto`), comando como
# apareceu na tela, motivo. É o registro de permissões da rodada: o autorrelato
# do agy não serve para isso.
#
# Saída: sempre a linha final `vigia-agy: sinal=<nome> <detalhe>`.
#   0  relatorio          relatório gravado (arquivo regular não vazio)
#   1  decisao            diálogo fora da lista, worker em estado `error`, ou diálogo
#                         que não saiu da tela depois do Enter: o coordenador lê e decide
#   2  uso                argumento inválido, comando ausente ou `backend_indefinido`
#   3  limite             --limite-s sem outro sinal
#   4  pane-sumido        o agente não existe mais
#   5  ocioso             idle/done sem relatório por --ocioso-s (o agy fica idle
#                         esperando tarefa em background: confira /tasks no worker)
#   8  herdr-indisponivel estado, leitura da tela ou envio da tecla via `orq worker` falhou
#
# Origem: onda 317 (TG-32 do trabalhe-conosco, 2026-11-22), revisor agy
# gemini-4-neon-high. A primeira versão deste script, com lista proibida por
# regex, foi reprovada na revisão do PR skills#88: `< $(…)`, `&` sozinho, aspas
# desemparelhadas, `sed -n 1p -e`, `git grep -lO`, `sort -uo` e linhas juntadas
# aprovavam comandos que apagavam ou executavam. Cada caso virou teste em
# scripts/tests/vigia-agy.test.sh. Textos do diálogo conferidos no agy 1.5.14.
# Casos novos (orq #119, 2026-11-26), do revisor agy da TG-408 (2026-11-25), que
# parou o vigia 9 vezes em comando legítimo: `GLAB_CONFIG_DIR=<identidade>` na
# frente, `node <arquivo>` dentro das raízes, `mv` só da entrega atômica dentro
# de `--escrita`, subshell de comandos que já passam. (r2 do PR skills#90: o `mv`
# nasceu com `--raiz` como escopo de escrita; a revisão provou que isso alcançava
# recursos.json e o cache Maven.) Comando em várias linhas na tela segue parando (ver o diálogo "⋯ (N lines hidden)").

set -uo pipefail
export LC_ALL=C.UTF-8

AQUI=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
CLASSIFICADOR="$AQUI/vigia_agy_classificar.py"
ORQ_BIN="${ORQ_BIN:-orq}"

LIMITE_S=6600
OCIOSO_S=600
BLOQUEADO_S=20
INTERVALO_S=3
FALHAS_MAX=5
AGENTE=""
RELATORIO=""
LOG=""
CLASSIFICAR=""
MODO_CLASSIFICAR=0
OPC_CLASSIF=()
OPC_ORQ=()
MR_IID=""

uso() {
  echo "uso: $0 <agente>=<relatorio> --log <arquivo> [--backend <herdr|hc>] [--onda <id>] [--build-slot <caminho>] [--raiz <dir>] [--escrita <dir>] [--identidade <dir>] [--mr-iid <n>] [--limite-s N] [--ocioso-s N] [--bloqueado-s N] [--intervalo-s N] | --classificar '<comando>' [--build-slot <caminho>] [--raiz <dir>] [--escrita <dir>] [--identidade <dir>] [--mr-iid <n>]" >&2
  echo "vigia-agy: sinal=uso $1"
  exit 2
}

numero() {  # numero <opção> <valor> <mínimo> <máximo>
  [[ "${2:-}" =~ ^[0-9]{1,9}$ ]] || uso "$1 pede um número inteiro"
  NUM=$((10#$2))
  [ "$NUM" -ge "$3" ] && [ "$NUM" -le "$4" ] || uso "$1 aceita de $3 a $4"
}

while [ $# -gt 0 ]; do
  case "$1" in
    --log) [ -n "${2:-}" ] || uso "--log pede o arquivo"; LOG=$2; shift 2 ;;
    --backend)
      case "${2:-}" in
        herdr|hc|herdr-core) OPC_ORQ+=(--backend "$2"); shift 2 ;;
        *) uso "--backend aceita herdr, hc ou herdr-core" ;;
      esac ;;
    --onda)
      [[ "${2:-}" =~ ^[1-9][0-9]{0,12}$ ]] || uso "--onda pede um id numérico positivo"
      OPC_ORQ+=(--onda "$2"); shift 2 ;;
    --build-slot) [ -n "${2:-}" ] || uso "--build-slot pede o caminho"; OPC_CLASSIF+=(--build-slot "$2"); shift 2 ;;
    --raiz) [ -n "${2:-}" ] || uso "--raiz pede o diretório"; OPC_CLASSIF+=(--raiz "$2"); shift 2 ;;
    --escrita) [ -n "${2:-}" ] || uso "--escrita pede o diretório"; OPC_CLASSIF+=(--escrita "$2"); shift 2 ;;
    --identidade) [ -n "${2:-}" ] || uso "--identidade pede o diretório"; OPC_CLASSIF+=(--identidade "$2"); shift 2 ;;
    --mr-iid) [[ "${2:-}" =~ ^[1-9][0-9]{0,8}$ ]] || uso "--mr-iid pede o número da MR (sem '!')"
      [ -z "$MR_IID" ] || uso "--mr-iid repetido: só uma MR por vigia"
      MR_IID=$2; OPC_CLASSIF+=(--mr-iid "$2"); shift 2 ;;
    --limite-s) numero "$1" "${2:-}" 1 7200; LIMITE_S=$NUM; shift 2 ;;
    --ocioso-s) numero "$1" "${2:-}" 1 7200; OCIOSO_S=$NUM; shift 2 ;;
    --bloqueado-s) numero "$1" "${2:-}" 1 600; BLOQUEADO_S=$NUM; shift 2 ;;
    --intervalo-s) numero "$1" "${2:-}" 1 60; INTERVALO_S=$NUM; shift 2 ;;
    --classificar) [ $# -ge 2 ] || uso "--classificar pede o comando"; MODO_CLASSIFICAR=1; CLASSIFICAR=$2; shift 2 ;;
    -h|--help)
      awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"
      exit 0 ;;
    --*) uso "opção desconhecida: $1" ;;
    *=*)
      [ -z "$AGENTE" ] || uso "um agente por vigia"
      [ -n "${1%%=*}" ] && [ -n "${1#*=}" ] || uso "esperava <agente>=<relatorio>, veio: $1"
      AGENTE=${1%%=*}; RELATORIO=${1#*=}; shift ;;
    *) uso "esperava <agente>=<relatorio>, veio: $1" ;;
  esac
done

command -v python3 >/dev/null 2>&1 || uso "falta python3 no PATH"
[ -f "$CLASSIFICADOR" ] || uso "falta $CLASSIFICADOR"

MOTIVO=""
# classificar <comando>: 0 aprova; 1 para, com o motivo em MOTIVO.
classificar() {
  local out rc
  out=$(python3 -I "$CLASSIFICADOR" "${OPC_CLASSIF[@]+"${OPC_CLASSIF[@]}"}" -- "$1" 2>&1)
  rc=$?
  if [ "$rc" -eq 0 ] && [ "$out" = "aprova" ]; then MOTIVO="na lista"; return 0; fi
  MOTIVO=${out#para: }
  [ -n "$MOTIVO" ] || MOTIVO="classificador falhou (rc $rc)"
  return 1
}

if [ "$MODO_CLASSIFICAR" -eq 1 ]; then
  [ -z "$AGENTE" ] || uso "--classificar não leva <agente>=<relatorio>"
  if classificar "$CLASSIFICAR"; then echo "aprova"; exit 0; fi
  echo "para: $MOTIVO"; exit 1
fi

# --- vigia -------------------------------------------------------------------

[ -n "$AGENTE" ] || uso "informe <agente>=<relatorio>"
[ -n "$LOG" ] || uso "informe --log <arquivo>"
for cmd in "$ORQ_BIN" jq timeout; do
  command -v "$cmd" >/dev/null 2>&1 || uso "falta $cmd no PATH"
done
touch "$LOG" 2>/dev/null || uso "não consigo gravar o log $LOG"

fim() {  # fim <código> <sinal> <detalhe>
  printf 'vigia-agy: sinal=%s %s\n' "$2" "$3"
  exit "$1"
}
registra() {  # registra <decisão> <comando> <motivo>
  printf '%s\t%s\t%s\t%s\n' "$(date -u +%FT%TZ)" "$1" "$2" "$3" >>"$LOG"
}

inicio=$(date +%s)
ocioso_desde=0
bloq_desde=0
falhas=0
ERRO_USO_DETALHE=""

estado() {  # working|idle|blocked|done|error|sumiu|uso|erro (via `orq worker estado`, JSON)
  local out rc=0 st sinal detalhe
  out=$(timeout 20 "$ORQ_BIN" worker estado "${OPC_ORQ[@]+"${OPC_ORQ[@]}"}" "$AGENTE" 2>/dev/null) || rc=$?
  sinal=$(jq -r '.sinal // ""' <<<"$out" 2>/dev/null || true)
  st=$(jq -r '.worker.estado // ""' <<<"$out" 2>/dev/null || true)
  if [ "$rc" -eq 3 ] || [ "$sinal" = "sumiu" ] || [ "$st" = "sumiu" ]; then
    ST=sumiu; return 0
  fi
  if [ "$rc" -eq 2 ] || [ "$sinal" = "backend_indefinido" ] || [ "$sinal" = "uso" ]; then
    detalhe=$(jq -r '.resumo // .erro.mensagem // "erro de uso em orq worker estado"' <<<"$out" 2>/dev/null || echo "erro de uso em orq worker estado")
    ERRO_USO_DETALHE="$detalhe"
    ST=uso; return 0
  fi
  if [ "$rc" -ne 0 ] || [ -z "$st" ]; then
    ST=erro; return 0
  fi
  ST="$st"
}

# ler_tela: retorna 0 com o texto em stdout, 3 se sumiu, 1 se falhou.
ler_tela() {
  local out rc=0
  out=$(timeout 20 "$ORQ_BIN" worker ler "${OPC_ORQ[@]+"${OPC_ORQ[@]}"}" "$AGENTE" --fonte visivel 2>/dev/null) || rc=$?
  if [ "$rc" -eq 3 ] || [ "$(jq -r '.sinal // ""' <<<"$out" 2>/dev/null || true)" = "sumiu" ]; then
    return 3
  fi
  [ "$rc" -eq 0 ] || return 1
  jq -e '.ok == true' >/dev/null 2>&1 <<<"$out" || return 1
  jq -r '.dados.texto // ""' <<<"$out"
}

# dialogo <tela>: lê o diálogo de comando da tela INTEIRA e imprime uma linha:
#   SEM | REPETIDO | INCOMPLETO | LINHAS <n> | OPCOES | SELECAO | OK <comando>
# O comando é texto do agente e pode imitar o diálogo; por isso o cabeçalho
# "Requesting permission for:", a pergunta "Run this command?" e a opção que
# persiste precisam aparecer UMA vez só na tela, o comando ocupa exatamente uma
# linha entre eles, e as quatro opções vêm logo abaixo da pergunta, com a 1
# selecionada e só ela.
dialogo() {
  awk '
    { linha[NR] = $0 }
    /^Requesting permission for: *$/ { nh++; hl = NR }
    /^Run this command\? *$/ { nq++; ql = NR }
    /\(Persist to settings\.json\) *$/ { np++ }
    END {
      if (nh == 0) { print "SEM"; exit }
      if (nh > 1 || nq > 1 || np > 1) { print "REPETIDO"; exit }
      if (nq == 0 || ql < hl) { print "INCOMPLETO"; exit }
      nl = 0
      for (i = hl + 1; i < ql; i++) if (linha[i] ~ /[^ ]/) { nl++; cmd = linha[i] }
      if (nl != 1) { print "LINHAS " nl; exit }
      o1 = linha[ql + 1]; o2 = linha[ql + 2]; o3 = linha[ql + 3]; o4 = linha[ql + 4]
      if (o1 !~ /^(> |  )1\. Yes, run command *$/ || o2 !~ /^(> |  )2\. Yes, and always allow in this conversation / ||
          o3 !~ /^(> |  )3\. Yes, and always allow for commands .*\(Persist to settings\.json\) *$/ || o4 !~ /^(> |  )4\. No, cancel *$/) {
        print "OPCOES"; exit
      }
      if (o1 !~ /^> / || o2 ~ /^> / || o3 ~ /^> / || o4 ~ /^> /) { print "SELECAO"; exit }
      sub(/^ +/, "", cmd); sub(/ +$/, "", cmd)
      print "OK " cmd
    }' <<<"$1"
}

printf 'vigia-agy: armada para %s, ocioso %ss, limite %ss, log %s\n' "$AGENTE" "$OCIOSO_S" "$LIMITE_S" "$LOG"

while :; do
  agora=$(date +%s)
  if [ -f "$RELATORIO" ] && [ -s "$RELATORIO" ]; then fim 0 relatorio "$AGENTE gravou $RELATORIO"; fi
  [ $((agora - inicio)) -lt "$LIMITE_S" ] || fim 3 limite "${LIMITE_S}s sem relatório de $AGENTE"

  ST=""; ERRO_USO_DETALHE=""
  estado
  st="$ST"
  case "$st" in
    sumiu) fim 4 pane-sumido "$AGENTE não existe mais" ;;
    uso) fim 2 uso "${ERRO_USO_DETALHE:-backend_indefinido ao consultar $AGENTE}" ;;
    error)
      registra parado "-" "worker em estado error"
      fim 1 decisao "$AGENTE encerrou ou falhou (estado=error)" ;;
    erro|desconhecido|"")
      falhas=$((falhas + 1))
      [ "$falhas" -lt "$FALHAS_MAX" ] || fim 8 herdr-indisponivel "estado de $AGENTE falhou $falhas voltas seguidas"
      sleep "$INTERVALO_S"; continue ;;
  esac
  rc_tela=0
  tela=$(ler_tela) || rc_tela=$?
  if [ "$rc_tela" -eq 3 ]; then
    fim 4 pane-sumido "$AGENTE não existe mais"
  elif [ "$rc_tela" -ne 0 ]; then
    falhas=$((falhas + 1))
    [ "$falhas" -lt "$FALHAS_MAX" ] || fim 8 herdr-indisponivel "leitura da tela de $AGENTE falhou $falhas voltas seguidas"
    sleep "$INTERVALO_S"; continue
  fi
  falhas=0

  if [ "$st" = "idle" ] || [ "$st" = "done" ]; then
    [ "$ocioso_desde" -gt 0 ] || ocioso_desde=$agora
    [ $((agora - ocioso_desde)) -lt "$OCIOSO_S" ] ||
      fim 5 ocioso "$AGENTE $st sem relatório há ${OCIOSO_S}s (agy idle pode estar esperando tarefa em background: /tasks no pane)"
  else
    ocioso_desde=0
  fi

  if grep -q 'Allow calling this tool?' <<<"$tela"; then
    registra parado "-" "diálogo de MCP"
    fim 1 decisao "diálogo de MCP no pane de $AGENTE"
  fi
  if grep -Eq 'Allow creation of this file\?|Accept this file edit\?' <<<"$tela"; then
    registra parado "-" "diálogo de arquivo (o worker não está em auto nem em accept-edits?)"
    fim 1 decisao "diálogo de arquivo no pane de $AGENTE"
  fi

  d=$(dialogo "$tela")
  case "$d" in
    SEM|INCOMPLETO) ;;  # sem diálogo, ou ainda desenhando: segue para o blocked
    REPETIDO)
      registra parado "-" "estrutura do diálogo repetida na tela (comando imitando o diálogo?)"
      fim 1 decisao "estrutura do diálogo aparece mais de uma vez na tela de $AGENTE" ;;
    LINHAS*)
      registra parado "-" "comando em ${d#LINHAS } linhas na tela"
      fim 1 decisao "comando em ${d#LINHAS } linhas na tela (quebra da tela não se distingue de outro comando)" ;;
    OPCOES)
      registra parado "-" "opções do diálogo fora do formato conhecido"
      fim 1 decisao "opções do diálogo fora do formato conhecido no pane de $AGENTE" ;;
    SELECAO)
      registra parado "-" "opção 1 não está selecionada"
      fim 1 decisao "opção 1 não selecionada no diálogo de $AGENTE" ;;
    OK\ *)
      cmd=${d#OK }
      case "$cmd" in
        *…|*...) registra parado "$cmd" "comando truncado na tela"; fim 1 decisao "comando truncado na tela: $cmd" ;;
      esac
      if ! classificar "$cmd"; then
        registra parado "$cmd" "$MOTIVO"
        fim 1 decisao "$MOTIVO :: $cmd"
      fi
      rc_envio=0
      timeout 20 "$ORQ_BIN" worker tecla "${OPC_ORQ[@]+"${OPC_ORQ[@]}"}" "$AGENTE" enter >/dev/null 2>&1 || rc_envio=$?
      if [ "$rc_envio" -eq 124 ] || [ "$rc_envio" -gt 128 ]; then
        registra incerto "$cmd" "orq worker tecla passou de 20 s; a tecla pode ter chegado"
        fim 1 decisao "orq worker tecla passou de 20 s, confira o worker: $cmd"
      elif [ "$rc_envio" -eq 3 ]; then
        registra falha "$cmd" "worker sumiu ao enviar tecla"
        fim 4 pane-sumido "$AGENTE não existe mais"
      elif [ "$rc_envio" -ne 0 ]; then
        registra falha "$cmd" "orq worker tecla falhou; nada aprovado"
        fim 8 herdr-indisponivel "orq worker tecla falhou para $AGENTE"
      fi
      registra aprovado "$cmd" "$MOTIVO (opção 1, uma vez)"
      # O diálogo deste comando precisa sair da tela. Se continuar, não reenvia:
      # o coordenador olha (um segundo Enter poderia responder a outro diálogo).
      saiu=0
      for _ in 1 2 3 4 5 6 7 8 9 10; do
        sleep 1
        t2=$(ler_tela) || continue
        [ "$(dialogo "$t2")" = "OK $cmd" ] || { saiu=1; break; }
      done
      [ "$saiu" -eq 1 ] || fim 1 decisao "o diálogo continua na tela 10 s depois do Enter: $cmd"
      bloq_desde=0
      continue ;;
  esac

  if [ "$st" = "blocked" ]; then
    [ "$bloq_desde" -gt 0 ] || bloq_desde=$agora
    if [ $((agora - bloq_desde)) -ge "$BLOQUEADO_S" ]; then
      registra parado "-" "blocked sem diálogo de comando reconhecido"
      fim 1 decisao "$AGENTE blocked há ${BLOQUEADO_S}s sem diálogo reconhecido"
    fi
  else
    bloq_desde=0
  fi
  sleep "$INTERVALO_S"
done
