#!/bin/bash
# Lança, avisa e consulta workers do Herdr sem montar comando em variável.
# Usado pelo coordenador (references/despacho.md e references/acompanhamento.md).
#
# Não age sobre nada além do que o subcomando diz: `start` abre agentes em panes
# que você indicou, `prompt` envia UMA vez, `estado` só lê (`herdr agent get`).
#
# Uso:
#   herdr-workers.sh start  --kind <harness> [--timeout <ms>] <nome>=<pane>... [-- <arg do agente>...]
#   herdr-workers.sh prompt <agente> <texto> [--timeout <ms>]
#   herdr-workers.sh estado <agente>
#   herdr-workers.sh filhos <agente>
#
#   <nome>=<pane>  um par por worker, já separado (`tg-77_executor=wA:p31`).
#                  O nome segue [a-z][a-z0-9_-]{0,31}. Tudo o que vier depois de
#                  `--` vai ao agente, na ordem (`-- --no-daemon` no Codex).
#   --timeout      em ms. start: espera o agente ficar pronto (padrão 30000).
#                  prompt: espera depois do envio (padrão 60000). Máximo 7200000
#                  (2 h); nenhuma espera é indefinida.
#
# Saída: SEMPRE um objeto JSON numa linha só, e é a última linha impressa. O campo
# `sinal` diz o que aconteceu e `resumo` repete em texto. Diagnóstico nunca vai
# para fora do JSON.
#
# Códigos de saída, por subcomando:
#   start   0 todos os agentes iniciados (sinal `iniciado`)
#           1 algum falhou (sinal `falhou`; `resultados` diz qual e por quê)
#           2 uso / ambiente (nada foi iniciado: os pares são validados antes)
#   prompt  0 entregue (`entregue`; ou `entregue_timeout`: o --wait estourou com
#             o agente `working`, o que prova a entrega e NÃO é falha)
#           1 erro inesperado do herdr
#           2 uso / ambiente
#           3 `nao_confirmado`: timeout sem o agente `working`. Nada foi
#             reenviado; leia a saída (`herdr agent read`) antes de decidir
#           4 `recusado_bloqueado`: o agente está `blocked` e nada foi enviado
#           5 `sumiu`: o alvo não existe (`agent_not_found`)
#   estado  0 working   10 idle   11 blocked   12 done   13 sumiu
#           14 desconhecido (status que o Herdr não classificou)   2 uso   1 erro
#   filhos  0 sem shell em background (sinal `sem_filhos`)
#           10 com shell ou Monitor em background (sinal `com_filhos`;
#              `filhos` lista pid e nome)   13 sumiu   2 uso   1 erro
#           Lê a árvore de processos do pane: `herdr pane process-info` dá os
#           pids em primeiro plano do pane (o agente) e `ps -eo pid=,ppid=,comm=`
#           dá a ascendência. Conta os descendentes do agente cujo nome é de
#           shell (bash, zsh, sh, dash, fish): é o que o Bash tool em background
#           e o Monitor deixam rodando. Tudo por pid; nunca pela linha de
#           comando (nada de pgrep -f). Servidores MCP e afins (node, python)
#           não contam.
#
# Existe por duas falhas medidas em 2026-09-20 a 2026-11-12 nos transcripts dos
# agentes:
#   - o laço de disparo guardava os pares numa variável e fazia `set -- $x`; o
#     zsh (o Bash tool roda em zsh) não separa palavras de variável, então
#     `herdr agent start` recebeu `tg-245 w1:p3C_executor` como um alvo só
#     ("agent target ... not found", "unknown option: 90000"): 21 falhas em
#     6 sessões. Aqui os argumentos entram em array e o script é bash explícito.
#   - `herdr agent prompt --wait` com timeout curto devolveu `timeout` em 1.358
#     de 3.660 chamadas, na maioria com o prompt já entregue e o agente
#     `working`, e foi tratado como falha (e às vezes reenviado). Aqui o
#     timeout só é falha se o agente NÃO estiver `working`.
#
# Requer: herdr, jq (e ps, só para `filhos`).

set -euo pipefail

TIMEOUT_MAX=7200000

# --- saída -------------------------------------------------------------------

# emitir <sinal> <resumo> [jq-args...]: imprime o JSON final. Os campos extras
# chegam como `--arg k v` / `--argjson k v` e entram no objeto pelo nome.
emitir() {
  local sinal="$1" resumo="$2"
  shift 2
  jq -cn --arg sinal "$sinal" --arg resumo "$resumo" "$@" \
    '{sinal: $sinal, resumo: $resumo} + (
       [$ARGS.named | to_entries[] | select(.key != "sinal" and .key != "resumo")]
       | from_entries)'
}

uso() {
  emitir uso "$1" --arg uso "herdr-workers.sh start|prompt|estado|filhos (cabeçalho do script)"
  exit 2
}

# --- ambiente ----------------------------------------------------------------

for cmd in herdr jq; do
  command -v "$cmd" >/dev/null 2>&1 || {
    printf '{"sinal":"uso","resumo":"falta %s no PATH"}\n' "$cmd"
    exit 2
  }
done

validar_timeout() {  # <valor>
  [[ "$1" =~ ^[0-9]+$ ]] && [ "$1" -ge 1 ] && [ "$1" -le "$TIMEOUT_MAX" ] ||
    uso "--timeout deve ser um número de 1 a $TIMEOUT_MAX (ms), veio: $1"
}

# codigo_do_erro <saída do herdr>: o `.error.code` do JSON, ou vazio.
codigo_do_erro() {
  jq -r '.error.code // ""' <<<"$1" 2>/dev/null || true
}

# status_do_agente <agente>: imprime o status, `sumiu` ou `erro`.
status_do_agente() {
  local out rc=0 cod st
  out=$(herdr agent get "$1" 2>&1) || rc=$?
  if [ "$rc" -ne 0 ]; then
    cod=$(codigo_do_erro "$out")
    if [ "$cod" = "agent_not_found" ]; then echo sumiu; else echo erro; fi
    return 0
  fi
  st=$(jq -r '.result.agent.agent_status // ""' <<<"$out" 2>/dev/null || true)
  echo "${st:-desconhecido}"
}

# --- start -------------------------------------------------------------------

cmd_start() {
  local kind="" timeout=30000 pares=() args=()
  while [ $# -gt 0 ]; do
    case "$1" in
      --kind) [ $# -ge 2 ] || uso "--kind sem valor"; kind="$2"; shift 2 ;;
      --timeout) [ $# -ge 2 ] || uso "--timeout sem valor"; timeout="$2"; shift 2 ;;
      --) shift; args=("$@"); break ;;
      -*) uso "opção desconhecida: $1" ;;
      *) pares+=("$1"); shift ;;
    esac
  done
  [ -n "$kind" ] || uso "start exige --kind <harness>"
  [ "${#pares[@]}" -gt 0 ] || uso "start exige ao menos um par <nome>=<pane>"
  validar_timeout "$timeout"

  local par nome pane
  for par in "${pares[@]}"; do
    [[ "$par" == *=* ]] || uso "par sem '=': $par (esperado <nome>=<pane>)"
    nome="${par%%=*}"
    pane="${par#*=}"
    [[ "$nome" =~ ^[a-z][a-z0-9_-]{0,31}$ ]] || uso "nome de agente inválido: $nome"
    [ -n "$pane" ] || uso "pane vazio no par: $par"
  done

  if [ "$kind" = "agy" ]; then
    local arg
    for arg in "${args[@]+"${args[@]}"}"; do
      case "$arg" in
        --settings|--settings=*)
          uso "worker agy usa as permissões globais de ~/.gemini/antigravity-cli/settings.json; omita --settings por papel"
          ;;
        --dangerously-skip-permissions|--dangerously-skip-permissions=*)
          uso "bypass (--dangerously-skip-permissions) é proibido no lançamento do agy"
          ;;
      esac
    done
  fi

  local resultados="[]" falhas=0 out rc cod msg ok
  for par in "${pares[@]}"; do
    nome="${par%%=*}"
    pane="${par#*=}"
    rc=0
    out=$(herdr agent start "$nome" --kind "$kind" --pane "$pane" \
      --timeout "$timeout" ${args[@]+-- "${args[@]}"} 2>&1) || rc=$?
    if [ "$rc" -eq 0 ]; then
      ok=true; cod=""; msg=""
    else
      ok=false
      falhas=$((falhas + 1))
      cod=$(codigo_do_erro "$out")
      msg=$(jq -r '.error.message // ""' <<<"$out" 2>/dev/null || true)
      [ -n "$msg" ] || msg="$out"
    fi
    resultados=$(jq -c --arg nome "$nome" --arg pane "$pane" --argjson ok "$ok" \
      --arg codigo "$cod" --arg mensagem "$msg" \
      '. + [{nome: $nome, pane: $pane, ok: $ok, codigo: $codigo, mensagem: $mensagem}]' \
      <<<"$resultados")
  done

  if [ "$falhas" -eq 0 ]; then
    emitir iniciado "${#pares[@]} agente(s) iniciado(s)" --argjson resultados "$resultados"
  else
    emitir falhou "$falhas de ${#pares[@]} agente(s) não iniciaram" --argjson resultados "$resultados"
    exit 1
  fi
}

# --- prompt ------------------------------------------------------------------

suporta_sessao_prompt() {
  local ajuda
  ajuda=$(herdr agent prompt --help 2>&1 || true)
  printf '%s\n' "$ajuda" | grep -q -- '--session-id'
}

cmd_suporta_sessao() {
  if suporta_sessao_prompt; then
    emitir suportado "herdr agent prompt anuncia suporte atômico a --session-id" --argjson suporta_sessao true
    exit 0
  fi
  emitir nao_suportado "herdr agent prompt não suporta garantia atômica de sessão (--session-id ausente)" --argjson suporta_sessao false
  exit 6
}

cmd_prompt() {
  local agente="" texto="" timeout=60000 sessao="" pos=()
  while [ $# -gt 0 ]; do
    case "$1" in
      --timeout) [ $# -ge 2 ] || uso "--timeout sem valor"; timeout="$2"; shift 2 ;;
      --sessao) [ $# -ge 2 ] || uso "--sessao sem valor"; sessao="$2"; shift 2 ;;
      *) pos+=("$1"); shift ;;
    esac
  done
  [ "${#pos[@]}" -eq 2 ] || uso "prompt exige <agente> <texto>"
  agente="${pos[0]}"
  texto="${pos[1]}"
  [ -n "$agente" ] && [ -n "$texto" ] || uso "agente e texto não podem ser vazios"
  validar_timeout "$timeout"

  local out rc=0 cod st
  local prompt_args=(agent prompt "$agente" "$texto" --wait --timeout "$timeout")
  if [ -n "$sessao" ]; then
    if ! suporta_sessao_prompt; then
      emitir transporte_sem_garantia_sessao "herdr agent prompt não suporta --session-id; nenhum prompt enviado" \
        --arg agente "$agente" --arg sessao "$sessao"
      exit 6
    fi
    prompt_args+=(--session-id "$sessao")
  fi
  out=$(herdr "${prompt_args[@]}" 2>&1) || rc=$?

  if [ "$rc" -eq 0 ]; then
    st=$(status_do_agente "$agente")
    emitir entregue "prompt entregue a $agente (agora $st)" --arg agente "$agente" --arg estado "$st"
    return 0
  fi

  cod=$(codigo_do_erro "$out")
  case "$cod" in
    agent_not_found)
      emitir sumiu "$agente não existe; nada foi enviado" --arg agente "$agente"
      exit 5 ;;
    agent_blocked)
      emitir recusado_bloqueado "$agente está blocked; o Herdr recusou e nada foi enviado" \
        --arg agente "$agente"
      exit 4 ;;
    session_mismatch)
      emitir recusado_sessao_divergente "sessão do destino $agente divergiu de $sessao no ato do envio; nada foi enviado" \
        --arg agente "$agente" --arg sessao "$sessao"
      exit 4 ;;
    timeout|agent_prompt_stalled)
      st=$(status_do_agente "$agente")
      if [ "$st" = working ]; then
        emitir entregue_timeout \
          "$cod com $agente working: entrega confirmada, não reenvie" \
          --arg agente "$agente" --arg estado "$st" --arg codigo "$cod"
        return 0
      fi
      emitir nao_confirmado \
        "$cod e $agente está $st, sem estar working: entrega não confirmada; nada foi reenviado, leia a saída antes de decidir" \
        --arg agente "$agente" --arg estado "$st" --arg codigo "$cod"
      exit 3 ;;
    *)
      emitir erro "herdr agent prompt falhou (${cod:-sem código}); nada foi reenviado" \
        --arg agente "$agente" --arg codigo "$cod" --arg saida "$out"
      exit 1 ;;
  esac
}

# --- estado ------------------------------------------------------------------

cmd_estado() {
  [ $# -eq 1 ] && [ -n "$1" ] || uso "estado exige <agente>"
  local agente="$1" out rc=0 cod st pane="" sessao=""
  out=$(herdr agent get "$agente" 2>&1) || rc=$?
  if [ "$rc" -ne 0 ]; then
    cod=$(codigo_do_erro "$out")
    if [ "$cod" = "agent_not_found" ]; then st=sumiu; else st=erro; fi
  else
    st=$(jq -r '.result.agent.agent_status // ""' <<<"$out" 2>/dev/null || true)
    pane=$(jq -r '.result.agent.pane_id // ""' <<<"$out" 2>/dev/null || true)
    sessao=$(jq -r '.result.agent.agent_session.value // .result.agent.session_id // ""' <<<"$out" 2>/dev/null || true)
    [ -n "$st" ] || st=desconhecido
  fi
  case "$st" in
    working) emitir working "$agente está working" --arg agente "$agente" --arg estado "$st" --arg pane "$pane" --arg sessao "$sessao"; exit 0 ;;
    idle) emitir idle "$agente está idle" --arg agente "$agente" --arg estado "$st" --arg pane "$pane" --arg sessao "$sessao"; exit 10 ;;
    blocked) emitir blocked "$agente está blocked" --arg agente "$agente" --arg estado "$st" --arg pane "$pane" --arg sessao "$sessao"; exit 11 ;;
    done) emitir "done" "$agente está done" --arg agente "$agente" --arg estado "$st" --arg pane "$pane" --arg sessao "$sessao"; exit 12 ;;
    sumiu) emitir sumiu "$agente não existe (agent_not_found)" --arg agente "$agente" --arg estado "$st" --arg pane "$pane" --arg sessao "$sessao"; exit 13 ;;
    erro) emitir erro "herdr agent get falhou para $agente" --arg agente "$agente" --arg estado "$st" --arg pane "$pane" --arg sessao "$sessao"; exit 1 ;;
    *) emitir desconhecido "$agente com status não classificado: $st" --arg agente "$agente" --arg estado "$st" --arg pane "$pane" --arg sessao "$sessao"; exit 14 ;;
  esac
}

# --- filhos ------------------------------------------------------------------

# O agente `idle`/`done` com um shell ou Monitor em background ainda não está
# parado de verdade: a árvore de processos do pane diz se há algo rodando.
cmd_filhos() {
  [ $# -eq 1 ] && [ -n "$1" ] || uso "filhos exige <agente>"
  local agente="$1" out rc=0 pane info raizes tabela filhos qtd
  out=$(herdr agent get "$agente" 2>&1) || rc=$?
  if [ "$rc" -ne 0 ]; then
    if [ "$(codigo_do_erro "$out")" = "agent_not_found" ]; then
      emitir sumiu "$agente não existe (agent_not_found)" --arg agente "$agente"; exit 13
    fi
    emitir erro "herdr agent get falhou para $agente" --arg agente "$agente"; exit 1
  fi
  pane=$(jq -r '.result.agent.pane_id // ""' <<<"$out" 2>/dev/null || true)
  [ -n "$pane" ] || { emitir erro "herdr agent get de $agente sem pane_id" --arg agente "$agente"; exit 1; }
  info=$(herdr pane process-info --pane "$pane" 2>&1) ||
    { emitir erro "herdr pane process-info falhou para $pane" --arg agente "$agente" --arg pane "$pane"; exit 1; }
  raizes=$(jq -c '[.result.process_info.foreground_processes[]?.pid | numbers]' <<<"$info" 2>/dev/null) ||
    { emitir erro "process-info de $pane ilegível" --arg agente "$agente" --arg pane "$pane"; exit 1; }
  tabela=$(ps -eo pid=,ppid=,comm= 2>/dev/null) ||
    { emitir erro "ps falhou" --arg agente "$agente"; exit 1; }
  filhos=$(printf '%s\n' "$tabela" | jq -Rsc --argjson raizes "$raizes" '
    [ split("\n")[] | capture("^\\s*(?<pid>[0-9]+)\\s+(?<ppid>[0-9]+)\\s+(?<nome>.*)$")
      | {pid: (.pid | tonumber), ppid: (.ppid | tonumber), nome} ] as $t
    | def desc($pids): ([$t[] | select(.ppid as $p | $pids | index($p))]) as $f
        | if ($f | length) == 0 then [] else $f + desc([$f[].pid]) end;
      [desc($raizes)[] | select(.nome | IN("bash", "zsh", "sh", "dash", "fish")) | {pid, nome}]')
  qtd=$(jq 'length' <<<"$filhos")
  if [ "$qtd" -gt 0 ]; then
    emitir com_filhos "$agente tem $qtd shell(s) em background no pane $pane" \
      --arg agente "$agente" --arg pane "$pane" --argjson filhos "$filhos"
    exit 10
  fi
  emitir sem_filhos "$agente sem shell em background no pane $pane" --arg agente "$agente" --arg pane "$pane"
  exit 0
}

# --- despacho ----------------------------------------------------------------

sub="${1:-}"
[ $# -gt 0 ] && shift
case "$sub" in
  start) cmd_start "$@" ;;
  prompt) cmd_prompt "$@" ;;
  estado) cmd_estado "$@" ;;
  filhos) cmd_filhos "$@" ;;
  suporta-sessao) cmd_suporta_sessao "$@" ;;
  *) uso "subcomando desconhecido ou ausente: ${sub:-<nenhum>}" ;;
esac
