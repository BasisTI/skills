#!/bin/bash
# Testes de scripts/retomar-worker.sh e novas flags de espera-onda.sh (US #145).
# Usa herdr, orq e ps simulados no PATH; nenhuma sessão real é acionada.

set -euo pipefail

AQUI=$(cd "${BASH_SOURCE[0]%/*}" && pwd)
RETOMAR="$AQUI/../retomar-worker.sh"
ESPERA="$AQUI/../espera-onda.sh"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

FAKEBIN="$TMP/bin"
STATE="$TMP/state"
mkdir -p "$FAKEBIN" "$STATE"
export PATH="$FAKEBIN:$PATH"
export TEST_STATE="$STATE"

# Herdr simulado
cat >"$FAKEBIN/herdr" <<'EOF'
#!/bin/bash
cmd="$1"; shift
sub="${1:-}"; shift || true
case "$cmd:$sub" in
  agent:get)
    ag="$1"
    st=$(cat "$TEST_STATE/status_$ag" 2>/dev/null || echo "done")
    pn=$(cat "$TEST_STATE/pane_$ag" 2>/dev/null || echo "w1:p31")
    sid=$(cat "$TEST_STATE/sessao_$ag" 2>/dev/null || echo "sess-A")
    if [ "$st" = "sumiu" ]; then
      echo '{"error":{"code":"agent_not_found","message":"not found"}}'
      exit 1
    fi
    if [ -f "$TEST_STATE/sessao_ausente" ]; then
      printf '{"result":{"agent":{"name":"%s","agent_status":"%s","pane_id":"%s","terminal_id":"T-31"}}}\n' "$ag" "$st" "$pn"
    else
      printf '{"result":{"agent":{"name":"%s","agent_status":"%s","pane_id":"%s","terminal_id":"T-31","agent_session":{"value":"%s"}}}}\n' "$ag" "$st" "$pn" "$sid"
    fi
    exit 0 ;;
  pane:process-info)
    if [ -f "$TEST_STATE/procinfo_falha" ]; then
      echo '{"error":{"code":"internal","message":"process-info failed"}}'
      exit 1
    fi
    if [ -f "$TEST_STATE/bg_ativo" ]; then
      echo '{"result":{"process_info":{"foreground_processes":[{"pid":100}]}}}'
    else
      echo '{"result":{"process_info":{"foreground_processes":[{"pid":999}]}}}'
    fi
    exit 0 ;;
  agent:prompt)
    if [ "${1:-}" = "--help" ]; then
      if [ -f "$TEST_STATE/herdr_sem_garantia" ]; then
        echo "Usage: herdr agent prompt <TARGET> <TEXT> [--wait] [--timeout <ms>]"
      else
        echo "Usage: herdr agent prompt <TARGET> <TEXT> [--wait] [--timeout <ms>] [--session-id <id>]"
      fi
      exit 0
    fi
    ag="$1"
    if [ -f "$TEST_STATE/prompt_session_mismatch" ]; then
      echo '{"error":{"code":"session_mismatch","message":"session changed atomically"}}'
      exit 1
    fi
    echo "$ag" >>"$TEST_STATE/prompts.log"
    if [ -f "$TEST_STATE/prompt_disconnect" ]; then
      exit 1
    fi
    if [ -f "$TEST_STATE/prompt_timeout" ]; then
      echo '{"error":{"code":"timeout","message":"timed out"}}'
      exit 1
    fi
    if [ -f "$TEST_STATE/prompt_falha" ]; then
      echo '{"error":{"code":"agent_not_found","message":"gone"}}'
      exit 1
    fi
    echo '{"result":{"ok":true}}'
    exit 0 ;;
esac
exit 1
EOF
chmod +x "$FAKEBIN/herdr"

# ps simulado (para herdr-workers.sh filhos)
cat >"$FAKEBIN/ps" <<'EOF'
#!/bin/bash
if [ -f "$TEST_STATE/bg_ativo" ]; then
  printf '  100     1 agy\n  200   100 bash\n'
else
  printf '  999     1 agy\n'
fi
EOF
chmod +x "$FAKEBIN/ps"

# orq simulado
cat >"$FAKEBIN/orq" <<'EOF'
#!/bin/bash
echo "$*" >>"$TEST_STATE/orq.log"
if [ "$1" = "pend" ] && [ "$2" = "importar" ]; then
  if [ -f "$TEST_STATE/falha_importar_pend" ]; then
    echo '{"error":{"code":"pendencia_invalida","cause":"simulada"}}' >&2
    exit 1
  fi
  echo '{"chave":"orq/143#P9","id":"TG-143#P9"}'
  exit 0
fi
if [ "$1" = "pend" ] && [ "$2" = "list" ]; then
  if [ -f "$TEST_STATE/pend_aberta" ]; then
    echo '[{"chave":"orq/143#P1","us":"orq/143","estado":"aberta"}]'
  else
    echo '[]'
  fi
  exit 0
fi
if [ "$1" = "us" ] && [ "$2" = "retomada" ] && [ "$3" = "solicitar" ]; then
  # Simula relatório aparecendo EXATAMENTE no instante da retomada
  if [ -f "$TEST_STATE/relatorio_no_instante" ]; then
    alvo=$(cat "$TEST_STATE/relatorio_no_instante")
    cat >"$alvo" <<'R'
# Relatório R6
Rodada: 6
SHA: 0bc48059b5d9948237395c59d04a0d2dab65871c
Evidências: concluído no instante
R
  fi
  if printf '%s\n' "$*" | grep -q -- "--relatorio-valido"; then
    if [ -f "$TEST_STATE/falha_relatorio_central" ]; then
      echo "central_indisponivel" >&2
      exit 1
    fi
    if [ -f "$TEST_STATE/entrega_incompativel_central" ]; then
      echo '{"autorizada":false,"acao":"entrega_incompativel","impedimento":"entrega_incompativel_com_tentativa","bloqueia_apenas_us":true}'
      exit 0
    fi
    echo '{"autorizada":false,"acao":"relatorio_ja_disponivel","bloqueia_apenas_us":true}'
    exit 0
  fi
  if printf '%s\n' "$*" | grep -q -- "--confirmar-pre-envio"; then
    if [ -f "$TEST_STATE/falha_pre_envio" ]; then
      echo "pre_indisponivel" >&2
      exit 1
    fi
    if [ -f "$TEST_STATE/mover_pane_apos_pre" ]; then
      echo "w1:p99" >"$TEST_STATE/pane_exec1"
    fi
    if [ -f "$TEST_STATE/trocar_sessao_apos_pre" ]; then
      echo "sess-B" >"$TEST_STATE/sessao_exec1"
    fi
    if [ -f "$TEST_STATE/relatorio_no_pre_envio" ]; then
      rel_dest=$(cat "$TEST_STATE/relatorio_no_pre_envio")
      cat >"$rel_dest" <<'RELEOF'
# Relatório R6
Rodada: 6
SHA: 0bc4805
Evidências: gravado durante pre-envio
RELEOF
    fi
    if [ -f "$TEST_STATE/reserva_liberada_no_meio" ]; then
      echo '{"autorizada":false,"acao":"impedimento","impedimento":"reserva_encerrada","bloqueia_apenas_us":true}'
      exit 0
    fi
    echo '{"autorizada":true,"acao":"confirmado_pre_envio","bloqueia_apenas_us":true}'
    exit 0
  fi
  if [ -f "$TEST_STATE/mover_pane_no_meio" ]; then
    echo "w1:p99" >"$TEST_STATE/pane_exec1"
  fi
  if [ -f "$TEST_STATE/pend_no_envio" ]; then
    touch "$TEST_STATE/pend_aberta"
  fi
  if printf '%s\n' "$*" | grep -q -- "--dry-run"; then
    echo '{"autorizada":true,"acao":"dry_run","bloqueia_apenas_us":true}'
    exit 0
  fi
  if [ -f "$TEST_STATE/orq_duplicada" ]; then
    echo '{"autorizada":false,"acao":"ja_em_andamento","duplicada":true,"bloqueia_apenas_us":true}'
    exit 0
  fi
  if [ -f "$TEST_STATE/orq_impedimento" ]; then
    echo '{"autorizada":false,"acao":"impedimento","impedimento":"limite_tentativas_atingido:2/2","bloqueia_apenas_us":true}'
    exit 0
  fi
  echo '{"autorizada":true,"acao":"retomar","bloqueia_apenas_us":true,"retomada":{"chave":"k1","tentativa":1,"max_tentativas":2,"status":"autorizada"}}'
  exit 0
fi
if [ "$1" = "us" ] && [ "$2" = "retomada" ] && [ "$3" = "intervencao" ]; then
  printf '%s\n' "$*" >>"$TEST_STATE/intervencao.log"
  if printf '%s\n' "$*" | grep -q -- "--somente-existente"; then
    if [ -f "$TEST_STATE/sem_par" ]; then
      echo '{"despacho_id":42,"us":"orq/143","rodada":6,"pendencia_chave":"orq/143#P1","estado":"aberta","vigente":true,"pane_id":"w1:p31","sessao_abertura":"sess-A"}'
      exit 0
    fi
    # S8 R12: consulta sem criar; devolve a sessão vigente recebida como gravada no vínculo.
    sess=$(printf '%s\n' "$@" | awk 'p { print; exit } $0 == "--sessao" { p = 1 }')
    printf '{"despacho_id":42,"us":"orq/143","rodada":6,"pendencia_chave":"orq/143#P1","estado":"aberta","ja_existe":true,"vigente":true,"pane_id":"w1:p31","sessao_observada":"%s","sessao_abertura":"sess-A","sessao_atualizada":true}\n' "$sess"
    exit 0
  fi
  if [ -f "$TEST_STATE/falha_intervencao_central" ]; then
    echo '{"error":{"code":"despacho_nao_encontrado","cause":"despacho inexistente"}}' >&2
    exit 4
  fi
  if [ -f "$TEST_STATE/intervencao_vetada" ]; then
    echo '{"despacho_id":42,"us":"orq/143","ciclo":1,"rodada":6,"pendencia_numero":1,"pendencia_chave":"orq/143#P1","estado":"resolvida","ja_existe":true,"vetada":true,"acao_escolhida":"encerrar_rodada"}'
    exit 0
  fi
  echo '{"despacho_id":42,"us":"orq/143","ciclo":1,"rodada":6,"pendencia_numero":1,"pendencia_chave":"orq/143#P1","estado":"aberta","ja_existe":false,"vetada":false}'
  exit 0
fi
if [ "$1" = "us" ] && [ "$2" = "retomada" ] && [ "$3" = "listar" ]; then
  if [ -f "$TEST_STATE/status_central_enviada" ]; then
    ch=$(cat "$TEST_STATE/status_central_enviada")
    printf '[{"chave":"%s","status":"enviada"}]\n' "$ch"
    exit 0
  fi
  if [ -f "$TEST_STATE/status_central_impedida" ]; then
    ch=$(cat "$TEST_STATE/status_central_impedida")
    printf '[{"chave":"%s","status":"impedida"}]\n' "$ch"
    exit 0
  fi
  if [ -f "$TEST_STATE/status_central_em_envio" ]; then
    ch=$(cat "$TEST_STATE/status_central_em_envio")
    printf '[{"chave":"%s","status":"em_envio"}]\n' "$ch"
    exit 0
  fi
  echo '[]'
  exit 0
fi
if [ "$1" = "us" ] && [ "$2" = "retomada" ] && [ "$3" = "atualizar" ]; then
  if printf '%s\n' "$*" | grep -q -- "--entrega-antes-envio" && [ -f "$TEST_STATE/recusa_versao_pre_envio" ]; then
    echo '{"error":{"code":"versao_entrega_incompativel","cause":"v1 < v3"}}' >&2
    exit 4
  fi
  if printf '%s\n' "$*" | grep -q -- "--recusa-pre-envio" && [ -f "$TEST_STATE/falha_recusa_pre_envio" ]; then
    echo "falha_rede_pre_envio" >&2
    exit 5
  fi
  if [ -f "$TEST_STATE/falha_atualizar" ]; then
    echo "atualizacao_perdida" >&2
    exit 1
  fi
  # Como a Central real, devolve a tentativa com o status efetivamente gravado (S10 R12 confere).
  st_pedido=$(printf '%s\n' "$@" | awk 'p { print; exit } $0 == "--status" { p = 1 }')
  printf '{"status":"%s"}\n' "${st_pedido:-ok}"
  exit 0
fi
echo '{}'
EOF
chmod +x "$FAKEBIN/orq"

falhas=0
assert_case() {
  local nome="$1" esp_rc="$2" esp_estado="$3" esp_acao="$4"
  shift 4
  local out rc=0
  out=$("$RETOMAR" "$@" 2>&1) || rc=$?
  local est ac
  est=$(jq -r '.estado // ""' <<<"$out" 2>/dev/null || true)
  ac=$(jq -r '.acao // ""' <<<"$out" 2>/dev/null || true)
  if [ "$rc" -eq "$esp_rc" ] && [ "$est" = "$esp_estado" ] && [ "$ac" = "$esp_acao" ]; then
    echo "ok   $nome"
  else
    echo "FAIL $nome (rc=$rc/$esp_rc estado=$est/$esp_estado acao=$ac/$esp_acao out=$out)"
    falhas=$((falhas + 1))
  fi
}

REL="$TMP/relatorio.md"
SHA="0bc4805"

# 1. Entrega válida
cat >"$REL" <<'EOF'
# Relatório R6
Rodada: 6
SHA: 0bc48059b5d9948237395c59d04a0d2dab65871c
Evidências: ok
EOF
assert_case "entrega válida libera revisão" 0 entrega_valida liberar_revisao \
  --agente exec1 --relatorio "$REL" --us orq/143 --rodada 6 --sha "$SHA" --chave k-val

# 2. Relatório de outro SHA não libera revisão; agente working -> trabalhando
cat >"$REL" <<'EOF'
# Relatório R6
Rodada: 6
SHA: 1111111111111111
Evidências: antigo
EOF
echo "working" >"$STATE/status_exec1"
assert_case "SHA errado + working -> trabalhando (não reenvia)" 10 trabalhando aguardar \
  --agente exec1 --relatorio "$REL" --us orq/143 --rodada 6 --sha "$SHA" --chave k-work

# 3. Agente done com testes em background -> background_ativo (não reenvia)
echo "done" >"$STATE/status_exec1"
touch "$STATE/bg_ativo"
assert_case "done + background ativo -> acompanha sem reenviar" 11 background_ativo aguardar \
  --agente exec1 --relatorio "$REL" --us orq/143 --rodada 6 --sha "$SHA" --chave k-bg
rm -f "$STATE/bg_ativo"

# 4. Pendência humana aberta -> espera_decisao (não retoma)
touch "$STATE/pend_aberta"
assert_case "pendência humana aberta -> espera_decisao" 12 espera_decisao aguardar_decisao \
  --agente exec1 --relatorio "$REL" --us orq/143 --rodada 6 --sha "$SHA" --onda 435 --chave k-pend
rm -f "$STATE/pend_aberta"

# 5. Relatório aparece NO INSTANTE DA RETOMADA -> evitada_por_relatorio, prompt NÃO enviado!
rm -f "$REL" "$STATE/prompts.log"
echo "$REL" >"$STATE/relatorio_no_instante"
assert_case "relatório no instante da retomada evita prompt" 0 entrega_valida evitada_por_relatorio \
  --agente exec1 --relatorio "$REL" --us orq/143 --rodada 6 --sha "$SHA" --chave k-inst
if [ -f "$STATE/prompts.log" ]; then
  echo "FAIL prompt não deveria ter sido enviado quando relatório apareceu no instante"
  falhas=$((falhas + 1))
else
  echo "ok   nenhum prompt enviado quando relatório apareceu no instante"
fi
rm -f "$STATE/relatorio_no_instante"

# 6. Ocioso sem relatório após background -> retoma sessão uma única vez
rm -f "$REL" "$STATE/prompts.log"
assert_case "ocioso sem relatório -> retoma mesma sessão" 0 ocioso_sem_relatorio retomado \
  --agente exec1 --relatorio "$REL" --us orq/143 --rodada 6 --sha "$SHA" --chave k-ret1 --fim-testes "2026-12-14T00:25:00Z"
if [ "$(wc -l <"$STATE/prompts.log")" -eq 1 ]; then
  echo "ok   prompt enviado exatamente 1 vez"
else
  echo "FAIL esperava 1 envio de prompt"
  falhas=$((falhas + 1))
fi

# 7. Dois coordenadores / reinício -> ja_em_andamento (sem duplicata)
rm -f "$STATE/prompts.log"
touch "$STATE/orq_duplicada"
assert_case "concorrência/reinício -> ja_em_andamento sem duplicata" 13 ocioso_sem_relatorio ja_em_andamento \
  --agente exec1 --relatorio "$REL" --us orq/143 --rodada 6 --sha "$SHA" --chave k-dup
if [ -f "$STATE/prompts.log" ]; then
  echo "FAIL duplicata não deveria enviar prompt"
  falhas=$((falhas + 1))
else
  echo "ok   nenhum prompt duplicado enviado"
fi
rm -f "$STATE/orq_duplicada"

# 8. Falha da sessão no envio do prompt -> impedimento sem travar outras US
touch "$STATE/prompt_falha"
assert_case "falha da sessão registra impedimento" 14 ocioso_sem_relatorio impedimento \
  --agente exec1 --relatorio "$REL" --us orq/143 --rodada 6 --sha "$SHA" --chave k-fail
rm -f "$STATE/prompt_falha"

# 9. S2 variante 1: pane no Herdr diverge do pane autorizado -> impede sem enviar prompt!
rm -f "$REL" "$STATE/prompts.log"
echo "w1:p99" >"$STATE/pane_exec1"
assert_case "S2.1: pane divergente no Herdr impede envio" 14 ocioso_sem_relatorio impedimento \
  --agente exec1 --relatorio "$REL" --us orq/143 --rodada 6 --sha "$SHA" --pane w1:p31 --chave k-pane-div
if [ -f "$STATE/prompts.log" ]; then
  echo "FAIL S2.1: não deveria enviar prompt quando pane diverge"
  falhas=$((falhas + 1))
else
  echo "ok   S2.1: zero prompts enviados em pane divergente"
fi
rm -f "$STATE/pane_exec1"

# 10. S2 variante 2: falha de process-info impede envio (incerteza de observação)
rm -f "$REL" "$STATE/prompts.log"
touch "$STATE/procinfo_falha"
assert_case "S2.2: falha de process-info impede retomada" 14 ocioso_sem_relatorio impedimento \
  --agente exec1 --relatorio "$REL" --us orq/143 --rodada 6 --sha "$SHA" --pane w1:p31 --chave k-proc-fail
rm -f "$STATE/procinfo_falha"

# 11. S2 variante 3: pendência aberta ENTRE autorização e envio cancela sem enviar prompt!
rm -f "$REL" "$STATE/prompts.log" "$STATE/pend_aberta"
touch "$STATE/pend_no_envio"
assert_case "S2.3: pendência aberta entre autorização e envio cancela envio" 12 espera_decisao aguardar_decisao \
  --agente exec1 --relatorio "$REL" --us orq/143 --rodada 6 --sha "$SHA" --onda 435 --pane w1:p31 --chave k-pend-meio
if [ -f "$STATE/prompts.log" ]; then
  echo "FAIL S2.3: não deveria enviar prompt com pendência aberta antes do envio"
  falhas=$((falhas + 1))
else
  echo "ok   S2.3: zero prompts enviados quando pendência abriu antes do envio"
fi
rm -f "$STATE/pend_no_envio" "$STATE/pend_aberta"

# 12. S3: timeout incerto (nao_confirmado) marca status 'incerta' e sai 15
rm -f "$REL" "$STATE/orq.log"
touch "$STATE/prompt_timeout"
assert_case "S3: timeout incerto grava status incerta (saída 15)" 15 ocioso_sem_relatorio envio_incerto \
  --agente exec1 --relatorio "$REL" --us orq/143 --rodada 6 --sha "$SHA" --pane w1:p31 --chave k-tout
if grep -q -- "--status incerta" "$STATE/orq.log"; then
  echo "ok   S3: Central recebeu --status incerta"
else
  echo "FAIL S3: esperava --status incerta no orq.log"
  falhas=$((falhas + 1))
fi
rm -f "$STATE/prompt_timeout"

# 13. S4: --dry-run repassa --dry-run à Central e não envia prompt
rm -f "$REL" "$STATE/prompts.log"
assert_case "S4: dry-run não envia prompt nem grava tentativa" 0 ocioso_sem_relatorio dry_run \
  --agente exec1 --relatorio "$REL" --us orq/143 --rodada 6 --sha "$SHA" --pane w1:p31 --chave k-dry --dry-run
if [ -f "$STATE/prompts.log" ]; then
  echo "FAIL S4: dry-run não deveria enviar prompt"
  falhas=$((falhas + 1))
else
  echo "ok   S4: dry-run não enviou prompt"
fi

# 14. S2 R3: sem --pane, pane moveu de w1:p31 para w1:p99 após autorização -> impede sem enviar!
rm -f "$REL" "$STATE/prompts.log" "$STATE/pane_exec1"
touch "$STATE/mover_pane_no_meio"
assert_case "S2 R3: pane movido sem --pane impede envio" 14 ocioso_sem_relatorio impedimento \
  --agente exec1 --relatorio "$REL" --us orq/143 --rodada 6 --sha "$SHA" --chave k-mov
if [ -f "$STATE/prompts.log" ]; then
  echo "FAIL S2 R3: não deveria enviar prompt após pane mover"
  falhas=$((falhas + 1))
else
  echo "ok   S2 R3: zero prompts enviados quando pane mudou sem --pane"
fi
rm -f "$STATE/mover_pane_no_meio" "$STATE/pane_exec1"

# 15. S2 R3: reserva liberada entre autorização e envio -> ConfirmarPreEnvio impede envio!
rm -f "$REL" "$STATE/prompts.log"
touch "$STATE/reserva_liberada_no_meio"
assert_case "S2 R3: reserva liberada antes do envio impede prompt" 14 ocioso_sem_relatorio impedimento \
  --agente exec1 --relatorio "$REL" --us orq/143 --rodada 6 --sha "$SHA" --pane w1:p31 --reserva 1 --geracao 1 --chave k-resv-lib
if [ -f "$STATE/prompts.log" ]; then
  echo "FAIL S2 R3: não deveria enviar prompt após reserva liberada"
  falhas=$((falhas + 1))
else
  echo "ok   S2 R3: zero prompts enviados quando reserva foi liberada no meio"
fi
rm -f "$STATE/reserva_liberada_no_meio"

# 16. S3 R3: desconexão sem JSON (código 1) marca 'incerta' e sai 15 (nunca 'impedida'!)
rm -f "$REL" "$STATE/orq.log"
touch "$STATE/prompt_disconnect"
assert_case "S3 R3: desconexão sem JSON grava status incerta (saída 15)" 15 ocioso_sem_relatorio envio_incerto \
  --agente exec1 --relatorio "$REL" --us orq/143 --rodada 6 --sha "$SHA" --pane w1:p31 --chave k-disc
if grep -q -- "--status incerta" "$STATE/orq.log"; then
  echo "ok   S3 R3: desconexão sem JSON gravou --status incerta na Central"
else
  echo "FAIL S3 R3: esperava --status incerta no orq.log"
  falhas=$((falhas + 1))
fi
rm -f "$STATE/prompt_disconnect"

# 17. S6 R3: 5+ falhas consecutivas de process-info com agent get saudável emitem herdr-indisponivel (8)!
rm -f "$REL"
touch "$STATE/procinfo_falha"
rc_s6=0
out_s6=$("$ESPERA" "exec1=$REL" --sair-pos-background --intervalo-s 1 --limite-s 12 --parado-s 60 2>&1) || rc_s6=$?
rm -f "$STATE/procinfo_falha"
if [ "$rc_s6" -eq 8 ] && grep -q "sinal=herdr-indisponivel" <<<"$out_s6"; then
  echo "ok   S6 R3: falhas de process-info acumulam em contador próprio e emitem herdr-indisponivel (8)"
else
  echo "FAIL S6 R3: esperava saída 8 herdr-indisponivel, veio rc=$rc_s6 out=$out_s6"
  falhas=$((falhas + 1))
fi

# 18. espera-onda.sh com --sha/--rodada rejeita relatório de outro SHA e sai em pos-background (11)
cat >"$REL" <<'EOF'
# Relatório R5
Rodada: 5
SHA: deadbeef1234
Evidências: antigo
EOF
touch "$STATE/bg_ativo"
# Remove bg_ativo após 1 segundo em subshell para simular término dos testes
(sleep 1; rm -f "$STATE/bg_ativo") &
rc_esp=0
out_esp=$("$ESPERA" "exec1=$REL" --sha "$SHA" --rodada 6 --sair-pos-background --pos-background-s 0 --intervalo-s 1 --limite-s 6 --parado-s 60 2>&1) || rc_esp=$?
wait || true
if [ "$rc_esp" -eq 11 ] && grep -q "sinal=pos-background" <<<"$out_esp" && grep -q "fim_testes_em=" <<<"$out_esp" && grep -q "aviso=relatorio_invalido" <<<"$out_esp"; then
  echo "ok   espera-onda.sh rejeita relatório antigo/outro SHA e emite sinal 11 pos-background com fim_testes_em"
else
  echo "FAIL espera-onda.sh pos-background (rc=$rc_esp out=$out_esp)"
  falhas=$((falhas + 1))
fi

# 19. S2 R4 (falhapre): erro (exit 1) em --confirmar-pre-envio impede envio (zero prompts, saída 14)!
rm -f "$REL" "$STATE/prompts.log"
touch "$STATE/falha_pre_envio"
assert_case "S2 R4: falha em --confirmar-pre-envio impede prompt (saída 14)" 14 ocioso_sem_relatorio impedimento \
  --agente exec1 --relatorio "$REL" --us orq/143 --rodada 6 --sha "$SHA" --pane w1:p31 --chave k-falhapre
if [ -f "$STATE/prompts.log" ]; then
  echo "FAIL S2 R4: não deveria enviar prompt após falha de --confirmar-pre-envio"
  falhas=$((falhas + 1))
else
  echo "ok   S2 R4: zero prompts enviados quando --confirmar-pre-envio falhou"
fi
rm -f "$STATE/falha_pre_envio"

# 20. S2 R4 (atrasado): relatório válido gravado durante --confirmar-pre-envio evita envio (zero prompts, saída 0)!
rm -f "$REL" "$STATE/prompts.log"
echo "$REL" >"$STATE/relatorio_no_pre_envio"
assert_case "S2 R4: relatório criado durante --confirmar-pre-envio evita prompt" 0 entrega_valida evitada_por_relatorio \
  --agente exec1 --relatorio "$REL" --us orq/143 --rodada 6 --sha "$SHA" --pane w1:p31 --chave k-atrasado
if [ -f "$STATE/prompts.log" ]; then
  echo "FAIL S2 R4: não deveria enviar prompt quando relatório apareceu na fronteira"
  falhas=$((falhas + 1))
else
  echo "ok   S2 R4: zero prompts enviados quando relatório apareceu na fronteira do envio"
fi
rm -f "$STATE/relatorio_no_pre_envio" "$REL"

# 21. S3 R4 (falhapos): prompt entregue mas falha ao gravar 'enviada' na Central -> saída 15 (não mente sucesso e declara status_central='desconhecido'!)
rm -f "$REL" "$STATE/prompts.log"
touch "$STATE/falha_atualizar"
assert_case "S3 R4: falha ao gravar status enviada após prompt devolve saída 15 (envio_incerto)" 15 ocioso_sem_relatorio envio_incerto \
  --agente exec1 --relatorio "$REL" --us orq/143 --rodada 6 --sha "$SHA" --pane w1:p31 --chave k-falhapos
rm -f "$STATE/falha_atualizar"

# 22. S1 R5 (falharel): relatório válido localmente mas Central falha ao confirmar -> suspende revisão (saída 14)!
cat >"$REL" <<'EOF'
# Relatório R6
Rodada: 6
SHA: 0bc4805
Evidências: ok
EOF
touch "$STATE/falha_relatorio_central"
assert_case "S1 R5: falha ao confirmar entrega na Central suspende revisão (saída 14)" 14 entrega_valida erro_central \
  --agente exec1 --relatorio "$REL" --us orq/143 --rodada 6 --sha "$SHA" --chave k-falharel
rm -f "$STATE/falha_relatorio_central" "$REL"

# 23. S2 R5 (mudou): pane muda de w1:p31 para w1:p99 durante --confirmar-pre-envio -> aborta antes de herdr prompt (zero prompts, saída 14)!
rm -f "$REL" "$STATE/prompts.log" "$STATE/pane_exec1"
touch "$STATE/mover_pane_apos_pre"
assert_case "S2 R5: pane movido após --confirmar-pre-envio aborta antes do envio (saída 14)" 14 ocioso_sem_relatorio impedimento \
  --agente exec1 --relatorio "$REL" --us orq/143 --rodada 6 --sha "$SHA" --pane w1:p31 --reserva 1 --geracao 1 --chave k-mudou
if [ -f "$STATE/prompts.log" ]; then
  echo "FAIL S2 R5: não deveria enviar prompt após pane mudar depois do pré-envio"
  falhas=$((falhas + 1))
else
  echo "ok   S2 R5: zero prompts enviados quando pane mudou após --confirmar-pre-envio"
fi
rm -f "$STATE/mover_pane_apos_pre" "$STATE/pane_exec1"

# 24. S3 R5 (perda): resposta de atualizar perdida mas Central gravou 'enviada' -> consulta confirma status real 'enviada'!
rm -f "$REL" "$STATE/prompts.log"
touch "$STATE/falha_atualizar"
echo "k-perda" >"$STATE/status_central_enviada"
out_perda=$("$RETOMAR" --agente exec1 --relatorio "$REL" --us orq/143 --rodada 6 --sha "$SHA" --pane w1:p31 --chave k-perda 2>&1) || true
if [ "$(jq -r '.status_central // ""' <<<"$out_perda")" = "enviada" ] && [ "$(jq -r '.acao // ""' <<<"$out_perda")" = "retomado" ]; then
  echo "ok   S3 R5: perda de resposta consulta Central e reporta status_central=enviada real"
else
  echo "FAIL S3 R5: esperava status_central=enviada e acao=retomado, veio $out_perda"
  falhas=$((falhas + 1))
fi
rm -f "$STATE/falha_atualizar" "$STATE/status_central_enviada"

# 25. S2 R6: transmissão usa destino imutável (pane w1:p31) e nunca nome mutável (exec1)!
if grep -qx "w1:p31" "$STATE/prompts.log" && ! grep -qx "exec1" "$STATE/prompts.log"; then
  echo "ok   S2 R6: herdr agent prompt recebeu pane imutável w1:p31 (nunca nome mutável)"
else
  echo "FAIL S2 R6: esperava w1:p31 no prompts.log, veio $(cat "$STATE/prompts.log" 2>/dev/null)"
  falhas=$((falhas + 1))
fi

# 26. S2 R7 (sessao): session_id muda (sess-A -> sess-B) no mesmo pane após pré-envio -> aborta (0 prompts, saída 14)!
rm -f "$REL" "$STATE/prompts.log" "$STATE/sessao_exec1"
touch "$STATE/trocar_sessao_apos_pre"
assert_case "S2 R7: troca de sessão no mesmo pane aborta antes do envio (saída 14)" 14 ocioso_sem_relatorio impedimento \
  --agente exec1 --relatorio "$REL" --us orq/143 --rodada 6 --sha "$SHA" --pane w1:p31 --reserva 1 --geracao 1 --chave k-sess
if [ -f "$STATE/prompts.log" ]; then
  echo "FAIL S2 R7: não deveria enviar prompt após troca de sessão"
  falhas=$((falhas + 1))
else
  echo "ok   S2 R7: zero prompts enviados quando sessão mudou no mesmo pane"
fi
rm -f "$STATE/trocar_sessao_apos_pre" "$STATE/sessao_exec1"

# 27. S1/O10 R7 (velha): Central recusa relatório por entrega_incompativel -> saída 14 (não libera revisão)!
cat >"$REL" <<'EOF'
# Relatório R6
Rodada: 6
SHA: 0bc4805
Evidências: ok
EOF
touch "$STATE/entrega_incompativel_central"
assert_case "S1/O10 R7: entrega_incompativel na Central impede liberação (saída 14)" 14 entrega_valida entrega_incompativel \
  --agente exec1 --relatorio "$REL" --us orq/143 --rodada 6 --sha "$SHA" --chave k-velha
rm -f "$STATE/entrega_incompativel_central" "$REL"

# 28. S1/O10 R7 (falhaent): falha ao gravar entrega tardia na fronteira devolve erro_central (saída 14, nunca exit 0)!
rm -f "$REL" "$STATE/prompts.log"
echo "$REL" >"$STATE/relatorio_no_pre_envio"
touch "$STATE/falha_atualizar"
assert_case "S1/O10 R7: falha ao gravar entrega tardia na fronteira devolve erro_central (saída 14)" 14 entrega_valida erro_central \
  --agente exec1 --relatorio "$REL" --us orq/143 --rodada 6 --sha "$SHA" --pane w1:p31 --chave k-falhaent
rm -f "$STATE/relatorio_no_pre_envio" "$STATE/falha_atualizar" "$REL"

# 29. S2/S8 R11 (TG-145#P3 Opção 1A): Herdr instalado sem --session-id -> ZERO prompts, sem arquivo em --pendencias-dir,
# exige --despacho e cria intervenção diretamente na Central (`orq us retomada intervencao --despacho`)!
rm -f "$REL" "$STATE/prompts.log"
PDIR="$TMP/pend_p2"
mkdir -p "$PDIR"
touch "$STATE/herdr_sem_garantia"
assert_case "S8 R11 (P3 1A): sem --despacho retorna erro_intervencao (saída 14)" 14 espera_decisao erro_intervencao \
  --agente exec1 --relatorio "$REL" --us orq/143 --rodada 6 --sha "$SHA" --pane w1:p31 --chave k-p2-semdesp --pendencias-dir "$PDIR"
assert_case "S8 R11 (P3 1A): com --despacho registra intervenção direta na Central (saída 12, 0 arquivos)" 12 espera_decisao intervencao_humana_sessao \
  --agente exec1 --relatorio "$REL" --us orq/143 --rodada 6 --sha "$SHA" --pane w1:p31 --despacho 42 --chave k-p2 --pendencias-dir "$PDIR"
if [ -f "$STATE/prompts.log" ] || [ "$(ls -1 "$PDIR" 2>/dev/null | wc -l)" -ne 0 ]; then
  echo "FAIL S8 R11 (P3 1A): esperava 0 prompts e 0 arquivos em $PDIR"
  falhas=$((falhas + 1))
else
  echo "ok   S8 R11 (P3 1A): zero prompts e zero arquivos em $PDIR (intervenção criada diretamente na Central)"
fi
touch "$STATE/falha_intervencao_central"
assert_case "S8 R11 (P3 1A): falha na Central ao registrar intervenção retorna erro_intervencao (saída 14)" 14 espera_decisao erro_intervencao \
  --agente exec1 --relatorio "$REL" --us orq/143 --rodada 6 --sha "$SHA" --pane w1:p31 --despacho 999 --chave k-p2-fail
rm -f "$STATE/falha_intervencao_central"
touch "$STATE/intervencao_vetada"
assert_case "S8 R11 (P3 1A): intervenção já vetada devolve impedimento (saída 14)" 14 ocioso_sem_relatorio impedimento \
  --agente exec1 --relatorio "$REL" --us orq/143 --rodada 6 --sha "$SHA" --pane w1:p31 --despacho 42 --chave k-p2-veto
rm -f "$STATE/intervencao_vetada"
rm -f "$STATE/herdr_sem_garantia"

# 30. S2 R8 (sessão ausente): agent_session ausente (apenas terminal_id) -> ZERO prompts, saída 12 com --despacho!
rm -f "$REL" "$STATE/prompts.log"
touch "$STATE/sessao_ausente"
assert_case "S2 R8/R11: sessão ausente (só terminal_id) suspende envio via Central (saída 12)" 12 espera_decisao intervencao_humana_sessao \
  --agente exec1 --relatorio "$REL" --us orq/143 --rodada 6 --sha "$SHA" --pane w1:p31 --despacho 42 --chave k-sem-sessao
if [ -f "$STATE/prompts.log" ]; then
  echo "FAIL S2 R8: não deveria enviar prompt com sessão ausente"
  falhas=$((falhas + 1))
else
  echo "ok   S2 R8: zero prompts enviados quando apenas terminal_id está presente"
fi
rm -f "$STATE/sessao_ausente"

# 33. S10 R11: recusa pré-envio com falha ao liberar trava (estado ainda em_envio) NÃO anuncia trava liberada!
rm -f "$REL" "$STATE/prompts.log"
echo "$REL" >"$STATE/relatorio_no_pre_envio"
touch "$STATE/recusa_versao_pre_envio" "$STATE/falha_recusa_pre_envio"
echo "k-s10-rejeita" >"$STATE/status_central_em_envio"
assert_case "S10 R11: falha na liberação pré-envio com em_envio retorna falha_liberacao_pre_envio (saída 14)" 14 entrega_valida falha_liberacao_pre_envio \
  --agente exec1 --relatorio "$REL" --us orq/143 --rodada 6 --sha "$SHA" --pane w1:p31 --chave k-s10-rejeita
rm -f "$STATE/status_central_em_envio" "$REL"
# S10 R11 (finalperda): resposta perdida mas estado persistido confirmado como 'impedida' anuncia entrega_incompativel!
echo "k-s10-perda" >"$STATE/status_central_impedida"
assert_case "S10 R11: resposta perdida mas status=impedida confirmado na Central anuncia entrega_incompativel (saída 14)" 14 entrega_valida entrega_incompativel \
  --agente exec1 --relatorio "$REL" --us orq/143 --rodada 6 --sha "$SHA" --pane w1:p31 --chave k-s10-perda
rm -f "$STATE/relatorio_no_pre_envio" "$STATE/recusa_versao_pre_envio" "$STATE/falha_recusa_pre_envio" "$STATE/status_central_impedida" "$REL"

# 31. S2 R8 (troca após última leitura): transporte atômico devolve session_mismatch -> impedida sem entregar!
rm -f "$REL" "$STATE/prompts.log"
touch "$STATE/prompt_session_mismatch"
assert_case "S2 R8: troca de sessão após última leitura recusada atomicamente (saída 14)" 14 ocioso_sem_relatorio impedimento \
  --agente exec1 --relatorio "$REL" --us orq/143 --rodada 6 --sha "$SHA" --pane w1:p31 --chave k-atom-swap
if [ -f "$STATE/prompts.log" ]; then
  echo "FAIL S2 R8: prompt não deveria ter sido entregue em session_mismatch"
  falhas=$((falhas + 1))
else
  echo "ok   S2 R8: zero prompts entregues em session_mismatch atômico"
fi
rm -f "$STATE/prompt_session_mismatch"

# 32. S1 R8: relatório aparece logo após autorização e Central falha ao persistir -> erro_central (saída 14, nunca exit 0)!
rm -f "$REL" "$STATE/prompts.log"
echo "$REL" >"$STATE/relatorio_no_instante"
touch "$STATE/falha_relatorio_central"
assert_case "S1 R8: falha ao persistir relatório intermediário devolve erro_central (saída 14)" 14 entrega_valida erro_central \
  --agente exec1 --relatorio "$REL" --us orq/143 --rodada 6 --sha "$SHA" --pane w1:p31 --chave k-rel-interm-fail
rm -f "$STATE/relatorio_no_instante" "$STATE/falha_relatorio_central" "$REL"

# 34. S10 R12: toda recusa anterior ao envio confirma a gravação. Sessão muda na fronteira (após a
# confirmação pré-envio) e a gravação de --recusa-pre-envio falha antes de gravar: estado em_envio,
# falha_liberacao_pre_envio, trava_liberada=false e zero prompts. Controle: gravação ok -> impedimento.
rm -f "$REL" "$STATE/prompts.log"
touch "$STATE/trocar_sessao_apos_pre" "$STATE/falha_recusa_pre_envio"
echo "k-s10-sessao" >"$STATE/status_central_em_envio"
out34=$("$RETOMAR" --agente exec1 --relatorio "$REL" --us orq/143 --rodada 6 --sha "$SHA" --pane w1:p31 --chave k-s10-sessao 2>&1) && rc34=0 || rc34=$?
if [ "$rc34" -eq 14 ] && [ "$(jq -r .acao <<<"$out34")" = "falha_liberacao_pre_envio" ] && [ "$(jq -r .trava_liberada <<<"$out34")" = "false" ] &&
  [ "$(jq -r .estado_central <<<"$out34")" = "em_envio" ] && [ "$(jq -r .impedimento <<<"$out34")" = "sessao_mudou_no_envio" ] && [ ! -f "$STATE/prompts.log" ]; then
  echo "ok   S10 R12: mudança de sessão na fronteira com falha de gravação não anuncia trava liberada"
else
  echo "FAIL S10 R12 (sessão/falha): rc=$rc34 out=$out34"
  falhas=$((falhas + 1))
fi
rm -f "$STATE/falha_recusa_pre_envio" "$STATE/status_central_em_envio"
echo "sess-A" >"$STATE/sessao_exec1"
out34b=$("$RETOMAR" --agente exec1 --relatorio "$REL" --us orq/143 --rodada 6 --sha "$SHA" --pane w1:p31 --chave k-s10-sessao-ok 2>&1) && rc34b=0 || rc34b=$?
if [ "$rc34b" -eq 14 ] && [ "$(jq -r .acao <<<"$out34b")" = "impedimento" ] && [ "$(jq -r .trava_liberada <<<"$out34b")" = "true" ] &&
  [ "$(jq -r .estado_central <<<"$out34b")" = "impedida" ] && [ ! -f "$STATE/prompts.log" ]; then
  echo "ok   S10 R12: controle — gravação confirmada anuncia impedimento com trava_liberada=true"
else
  echo "FAIL S10 R12 (controle): rc=$rc34b out=$out34b"
  falhas=$((falhas + 1))
fi
rm -f "$STATE/trocar_sessao_apos_pre"
echo "sess-A" >"$STATE/sessao_exec1"

# 35. S10 R12: pendência abriu entre a autorização e o envio e o cancelamento não foi gravado:
# não anuncia "retomada cancelada" como confirmada (falha_liberacao_pre_envio, saída 14).
rm -f "$REL" "$STATE/prompts.log"
touch "$STATE/pend_no_envio" "$STATE/falha_atualizar"
out35=$("$RETOMAR" --agente exec1 --relatorio "$REL" --us orq/143 --rodada 6 --sha "$SHA" --pane w1:p31 --chave k-s10-pend 2>&1) && rc35=0 || rc35=$?
if [ "$rc35" -eq 14 ] && [ "$(jq -r .acao <<<"$out35")" = "falha_liberacao_pre_envio" ] && [ "$(jq -r .status_pedido <<<"$out35")" = "cancelada" ] &&
  [ "$(jq -r .trava_liberada <<<"$out35")" = "false" ] && [ ! -f "$STATE/prompts.log" ]; then
  echo "ok   S10 R12: cancelamento não gravado é informado como falha de liberação"
else
  echo "FAIL S10 R12 (cancelamento): rc=$rc35 out=$out35"
  falhas=$((falhas + 1))
fi
rm -f "$STATE/pend_no_envio" "$STATE/falha_atualizar" "$STATE/pend_aberta"

# 36. S8 R12: intervenção aberta e sessão trocada (A -> B). Antes de aguardar, o script reapresenta o
# despacho à Central só para gravar a sessão vigente (--somente-existente, nunca cria) e devolve a
# sessão vigente B no aguardar_decisao.
rm -f "$REL" "$STATE/prompts.log" "$STATE/intervencao.log"
touch "$STATE/pend_aberta"
echo "sess-B" >"$STATE/sessao_exec1"
out36=$("$RETOMAR" --agente exec1 --relatorio "$REL" --us orq/143 --rodada 6 --sha "$SHA" --pane w1:p31 --despacho 42 --chave k-s8-vig 2>&1) && rc36=0 || rc36=$?
if [ "$rc36" -eq 12 ] && [ "$(jq -r .acao <<<"$out36")" = "aguardar_decisao" ] && [ "$(jq -r .intervencao.sessao_observada <<<"$out36")" = "sess-B" ] &&
  [ "$(jq -r .intervencao.sessao_atualizada <<<"$out36")" = "true" ] && grep -q -- "--somente-existente" "$STATE/intervencao.log" &&
  grep -q -- "--sessao sess-B" "$STATE/intervencao.log" && [ ! -f "$STATE/prompts.log" ]; then
  echo "ok   S8 R12: aguardar_decisao grava e devolve a sessão vigente da intervenção aberta"
else
  echo "FAIL S8 R12: rc=$rc36 out=$out36 log=$(cat "$STATE/intervencao.log" 2>/dev/null)"
  falhas=$((falhas + 1))
fi
touch "$STATE/sem_par"
echo "w1:p32" >"$STATE/pane_exec1"
out13=$("$RETOMAR" --agente exec1 --relatorio "$REL" --us orq/143 --rodada 6 --sha "$SHA" --despacho 42 --chave k-s8-muda) && rc13=0 || rc13=$?
if [ "$rc13" -eq 12 ] && jq -e '.sessao_vigente == null and .intervencao.sessao_abertura == "sess-A" and .intervencao.pane_id == "w1:p31"' <<<"$out13" && [ ! -f "$STATE/prompts.log" ]; then
  echo "ok   S8 R13: sessão de outro pane não é vigente"
else
  echo "FAIL S8 R13: $out13"
  falhas=$((falhas + 1))
fi
rm -f "$STATE/sem_par" "$STATE/pane_exec1"
rm -f "$STATE/intervencao.log"
out36b=$("$RETOMAR" --agente exec1 --relatorio "$REL" --us orq/143 --rodada 6 --sha "$SHA" --pane w1:p31 --chave k-s8-semdesp 2>&1) && rc36b=0 || rc36b=$?
if [ "$rc36b" -eq 12 ] && [ ! -f "$STATE/intervencao.log" ]; then
  echo "ok   S8 R12: sem --despacho a espera não consulta nem cria intervenção"
else
  echo "FAIL S8 R12 (sem despacho): rc=$rc36b"
  falhas=$((falhas + 1))
fi
rm -f "$STATE/pend_aberta"
echo "sess-A" >"$STATE/sessao_exec1"

# 37. O10 R12: a simulação (--dry-run) confere a entrega na Central em modo somente leitura e não
# indica liberar_revisao a uma versão que a execução real recusaria.
cat >"$REL" <<'EOF'
# Relatório R6
Rodada: 6
SHA: 0bc4805
Evidências: ok
EOF
touch "$STATE/entrega_incompativel_central"
assert_case "O10 R12: dry-run com entrega recusada pela Central devolve entrega_incompativel (saída 14)" 14 entrega_valida entrega_incompativel \
  --agente exec1 --relatorio "$REL" --us orq/143 --rodada 6 --sha "$SHA" --chave k-dry-v1 --dry-run
rm -f "$STATE/entrega_incompativel_central"
assert_case "O10 R12: dry-run com entrega aceita pela Central libera revisão (saída 0)" 0 entrega_valida liberar_revisao \
  --agente exec1 --relatorio "$REL" --us orq/143 --rodada 6 --sha "$SHA" --chave k-dry-v3 --dry-run
rm -f "$REL"

if [ "$falhas" -gt 0 ]; then
  echo "FALHOU: $falhas caso(s)"
  exit 1
fi
echo "OK: todos os casos de retomar-worker.sh e espera-onda.sh (US #145) passaram"
