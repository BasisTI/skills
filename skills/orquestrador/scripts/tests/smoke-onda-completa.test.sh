#!/bin/bash
# Smoke test isolado de uma onda completa da skill `orquestrador` (orq #190):
# exercita os 6 subcomandos migrados no binário `orq` (`orq alias selecionar|validar`,
# `orq pend abrir`, `orq onda esperar`, `orq relatorio validar`, `orq us retomar`,
# `orq us achado` + `orq us pr-aprovar`) e os 3 wrappers enxugados
# (`herdr-workers.sh`, `codex-confiar-hooks.sh`, `agy-gerar-papeis.sh`).
#
# 100% isolado: usa mocks de `herdr` e um servidor RPC temporário apenas em 127.0.0.1.
# Nunca toca instalação, Vault, serviços reais, Taiga, ondas reais ou configurações do host.
#
# Uso: [ORQ_BIN=/caminho/para/orq] bash skills/orquestrador/scripts/tests/smoke-onda-completa.test.sh

set -euo pipefail

AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SKILL_DIR="$(cd "$AQUI/../.." && pwd)"
SCRIPTS_DIR="$SKILL_DIR/scripts"
EXAMPLE_TOML="$SKILL_DIR/assets/orquestrador.example.toml"
ORQ_BIN="${ORQ_BIN:-orq}"

if ! command -v "$ORQ_BIN" >/dev/null 2>&1; then
  echo "ERRO: binário orq não encontrado (defina ORQ_BIN ou coloque orq no PATH)" >&2
  exit 1
fi

TMP="$(mktemp -d "${TMPDIR:-/tmp}/smoke-onda-completa.XXXXXX")"
MOCK_PID=""
cleanup() {
  if [ -n "$MOCK_PID" ]; then
    kill "$MOCK_PID" 2>/dev/null || true
    wait "$MOCK_PID" 2>/dev/null || true
  fi
  case "$TMP" in */smoke-onda-completa.*) rm -rf "$TMP" ;; esac
}
trap cleanup EXIT

export HOME="$TMP/home"
export GIT_CONFIG_GLOBAL="$TMP/gitconfig"
export GIT_CONFIG_NOSYSTEM=1
export CODEX_HOME="$TMP/codex-home"
export ORQ_STATE_DIR="$TMP/orq-state"
export ORQ_COORD="smoke-coord"
export HERDR_PANE_ID="wS:p1"
mkdir -p "$HOME" "$CODEX_HOME" "$ORQ_STATE_DIR" "$TMP/bin"

falhas=0
ok() { echo "ok   $1"; }
fail() { echo "FAIL $1"; falhas=$((falhas + 1)); }

# --- Mock de herdr no PATH temporário ----------------------------------------
cat >"$TMP/bin/herdr" <<'FAKE'
#!/bin/bash
printf '%s\n' "$*" >> "$SMOKE_HERDR_LOG"
case "$1 $2" in
  "agent start")
    echo '{"id":"1","result":{"type":"agent_started"}}' ;;
  "agent prompt")
    if [ "${3:-}" = "--help" ]; then
      echo "Usage: herdr agent prompt <agent> <text> [--wait] [--timeout <ms>] [--session-id <id>]"
      exit 0
    fi
    echo '{"id":"1","result":{"type":"ok"}}' ;;
  "agent get")
    printf '{"id":"1","result":{"agent":{"agent_status":"%s","pane_id":"wS:p2","session_id":"sess-smoke","agent_session":{"value":"sess-smoke"}}}}\n' "${SMOKE_AGENT_STATUS:-working}" ;;
  "pane process-info")
    echo '{"id":"1","result":{"process_info":{"foreground_processes":[]}}}' ;;
  *)
    printf '{"error":{"code":"unknown","message":"%s"}}\n' "$*"
    exit 1 ;;
esac
FAKE
chmod +x "$TMP/bin/herdr"
export SMOKE_HERDR_LOG="$TMP/herdr.log"
: >"$SMOKE_HERDR_LOG"
export PATH="$TMP/bin:$PATH"

# --- Servidor HTTP temporário da Central (apenas 127.0.0.1) ------------------
PORT_FILE="$TMP/central.port"
RPC_LOG="$TMP/central-rpc.jsonl"
python3 - "$PORT_FILE" "$RPC_LOG" <<'PY' &
import http.server, json, sys
from pathlib import Path

port_file = Path(sys.argv[1])
rpc_log = Path(sys.argv[2])

class Handler(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        length = int(self.headers.get("Content-Length", 0))
        body = self.rfile.read(length).decode("utf-8") if length else "{}"
        metodo = self.path.rsplit("/", 1)[-1]
        with rpc_log.open("a", encoding="utf-8") as f:
            f.write(json.dumps({"metodo": metodo, "body": json.loads(body)}) + "\n")
        if metodo == "ResolverCoord":
            resp = {"result": [{"id": 1, "nome": "smoke-coord", "pane": "wS:p1"}]}
        elif metodo == "ListarPendencias":
            resp = {"result": [[]]}
        elif "Achado" in metodo:
            resp = {"result": [{
                "achado": {"rodada": 1, "ciclo": 1, "pr_url": "https://github.com/BasisTI/skills/pull/900", "classe_causa": "contrato_flag"},
                "criado": True,
                "avaliacao": {"natureza": "tecnica", "acao": "corrigir_caso", "ocorrencias_rodadas": 1}
            }]}
        elif metodo == "AprovarPR":
            resp = {"result": [{
                "pr_url": "https://github.com/BasisTI/skills/pull/900",
                "sha": "1111111222222233333334444444555555566666",
                "rodada": 1, "versao": 1, "vigente": True
            }]}
        else:
            resp = {"result": [{}]}
        payload = json.dumps(resp).encode("utf-8")
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)

    def log_message(self, *args):
        pass

srv = http.server.HTTPServer(("127.0.0.1", 0), Handler)
port_file.write_text(str(srv.server_address[1]), encoding="utf-8")
srv.serve_forever()
PY
MOCK_PID=$!

for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
  [ -s "$PORT_FILE" ] && break
  sleep 0.1
done
[ -s "$PORT_FILE" ] || { echo "ERRO: servidor loopback da Central não subiu" >&2; exit 1; }
export ORQ_SERVIDOR_URL="http://127.0.0.1:$(cat "$PORT_FILE")"

# 1. Wrapper agy-gerar-papeis.sh (geração + idempotência)
AGY_DEST="$TMP/agy-agents"
mkdir -p "$AGY_DEST"
bash "$SCRIPTS_DIR/agy-gerar-papeis.sh" --destino "$AGY_DEST" >/dev/null
OUT_AGY_IDEM="$(bash "$SCRIPTS_DIR/agy-gerar-papeis.sh" --destino "$AGY_DEST")"
if grep -q '^mainAgent: true$' "$AGY_DEST/qa-adversarial/agent.md" \
  && grep -q '^mainAgent: true$' "$AGY_DEST/planejador/agent.md" \
  && grep -q '^igual:' <<<"$OUT_AGY_IDEM"; then
  ok "wrapper agy-gerar-papeis.sh gera papéis nativos e é idempotente"
else
  fail "wrapper agy-gerar-papeis.sh falhou ($OUT_AGY_IDEM)"
fi

# 2. Wrapper codex-confiar-hooks.sh (cópia para worktree + --podar)
git config --global user.email smoke@test
git config --global user.name smoke
git config --global init.defaultBranch main
CK="$TMP/repo"
mkdir -p "$CK/.codex"
printf '{"hooks":{"Stop":[]}}\n' >"$CK/.codex/hooks.json"
git -C "$CK" init -q && git -C "$CK" add -A && git -C "$CK" commit -qm init
WT="$TMP/repo.TG-900"
git -C "$CK" worktree add -q -b TG-900 "$WT"
CKP="$(cd "$CK" && pwd -P)"
WTP="$(cd "$WT" && pwd -P)"
cat >"$CODEX_HOME/config.toml" <<EOF
[hooks.state."$CKP/.codex/hooks.json:stop:0:0"]
trusted_hash = "sha256:1111"

[hooks.state."$TMP/inexistente/.codex/hooks.json:stop:0:0"]
trusted_hash = "sha256:2222"
EOF
if bash "$SCRIPTS_DIR/codex-confiar-hooks.sh" "$WT" --config "$CODEX_HOME/config.toml" --podar >/dev/null \
  && grep -qF "[hooks.state.\"$WTP/.codex/hooks.json:stop:0:0\"]" "$CODEX_HOME/config.toml" \
  && ! grep -qF "$TMP/inexistente" "$CODEX_HOME/config.toml"; then
  ok "wrapper codex-confiar-hooks.sh replica confiança para worktree e poda órfãos"
else
  fail "wrapper codex-confiar-hooks.sh falhou"
fi

# 3. Seleção e validação de alias (`orq alias selecionar` + `orq alias validar`)
US_DIR="$TMP/orq/TG-900"
mkdir -p "$US_DIR/implementacao/r1" "$US_DIR/revisao/r1" "$US_DIR/pendencias"
CONTRATO_EXEC="$US_DIR/implementacao/r1/contrato.json"
CONTRATO_REV="$US_DIR/revisao/r1/contrato.json"

"$ORQ_BIN" alias selecionar \
  --config "$EXAMPLE_TOML" \
  --papel implementacao \
  --onda 500 --projeto orq --us 900 --rodada 1 --base main \
  --saida "$CONTRATO_EXEC" --output json >/dev/null
"$ORQ_BIN" alias validar "$CONTRATO_EXEC" --config "$EXAMPLE_TOML" --base main --output json >/dev/null
FAM_EXEC="$(jq -r '.escolhido.familia' "$CONTRATO_EXEC")"

"$ORQ_BIN" alias selecionar \
  --config "$EXAMPLE_TOML" \
  --papel revisao --executor-familia "$FAM_EXEC" \
  --onda 500 --projeto orq --us 900 --rodada 1 --base main \
  --saida "$CONTRATO_REV" --output json >/dev/null
"$ORQ_BIN" alias validar "$CONTRATO_REV" --config "$EXAMPLE_TOML" --base main --output json >/dev/null
FAM_REV="$(jq -r '.escolhido.familia' "$CONTRATO_REV")"

if [ -n "$FAM_EXEC" ] && [ -n "$FAM_REV" ] && [ "$FAM_EXEC" != "$FAM_REV" ]; then
  ok "orq alias selecionar|validar garante separação de famílias (exec=$FAM_EXEC, rev=$FAM_REV)"
else
  fail "separação de famílias falhou (exec=$FAM_EXEC, rev=$FAM_REV)"
fi

# 4. Wrapper herdr-workers.sh (start, prompt, estado)
OUT_START="$(bash "$SCRIPTS_DIR/herdr-workers.sh" start --kind agy tg-900_executor=wS:p2 -- --model gemini-4-neon-medium --mode auto)"
OUT_PROMPT="$(bash "$SCRIPTS_DIR/herdr-workers.sh" prompt tg-900_executor "Execute smoke TG-900")"
OUT_ESTADO="$(bash "$SCRIPTS_DIR/herdr-workers.sh" estado tg-900_executor)"
if [ "$(jq -r '.sinal' <<<"$OUT_START")" = "iniciado" ] \
  && [ "$(jq -r '.sinal' <<<"$OUT_PROMPT")" = "entregue" ] \
  && [ "$(jq -r '.sinal' <<<"$OUT_ESTADO")" = "working" ]; then
  ok "wrapper herdr-workers.sh executa start, prompt e estado"
else
  fail "wrapper herdr-workers.sh falhou ($OUT_START | $OUT_PROMPT | $OUT_ESTADO)"
fi

# 5. Pendência pelo arquivo (`orq pend abrir`)
cat >"$US_DIR/pendencias/.decisao-smoke.md.tmp" <<'EOF'
---
tipo: decisao
titulo: Decisão de smoke test
autor: tg-900_executor
opcoes:
  - id: 1
    titulo: Seguir
    descricao: Continuar o smoke test
    recomendada: true
  - id: 2
    titulo: Parar
    descricao: Interromper o smoke test
---
## Contexto
Smoke test isolado.
EOF
(
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    if [ -f "$US_DIR/pendencias/decisao-smoke.md" ]; then
      printf '{"id":1,"chave":"orq/900#P1","url":"http://127.0.0.1/p/1"}\n' >"$US_DIR/pendencias/decisao-smoke.registrada.json"
      break
    fi
    sleep 0.1
  done
) &
DAEMON_SIM_PID=$!
OUT_PEND="$("$ORQ_BIN" pend abrir "$US_DIR/pendencias" decisao-smoke 5 --output json)"
wait "$DAEMON_SIM_PID" || true
if [ "$(jq -r '.estado' <<<"$OUT_PEND")" = "registrada" ] \
  && [ "$(jq -r '.chave' <<<"$OUT_PEND")" = "orq/900#P1" ]; then
  ok "orq pend abrir move atômico e confirma registro pelo daemon"
else
  fail "orq pend abrir falhou: $OUT_PEND"
fi

# 6. Espera armada + validação de relatório (`orq onda esperar` + `orq relatorio validar`)
SHA_R1="1111111222222233333334444444555555566666"
REL_R1="$US_DIR/implementacao/r1/relatorio.md"
cat >"$US_DIR/implementacao/r1/.relatorio.md.tmp" <<EOF
# Implementação R1 · orq #900
Rodada: 1
PR: [skills#900](https://github.com/BasisTI/skills/pull/900)
SHA: $SHA_R1
Resultado: entregue

## Testes
Smoke test isolado passou.

## Evidências
- Relatório gravado atomicamente.
EOF
mv "$US_DIR/implementacao/r1/.relatorio.md.tmp" "$REL_R1"

OUT_ESPERA="$("$ORQ_BIN" onda esperar "tg-900_executor=$REL_R1" --rodada 1 --sha "$SHA_R1" --intervalo-s 1 --limite-s 10 --output json)"
OUT_VAL="$("$ORQ_BIN" relatorio validar --arquivo "$REL_R1" --rodada 1 --sha "$SHA_R1" --pr "https://github.com/BasisTI/skills/pull/900" --output json)"
rc_sha_bad=0
"$ORQ_BIN" relatorio validar --arquivo "$REL_R1" --rodada 1 --sha "deadbeefdeadbeefdeadbeefdeadbeefdeadbeef" --output json >/dev/null || rc_sha_bad=$?
if [ "$(jq -r '.sinal' <<<"$OUT_ESPERA")" = "relatorio" ] \
  && [ "$(jq -r '.valido' <<<"$OUT_VAL")" = "true" ] \
  && [ "$rc_sha_bad" -eq 1 ]; then
  ok "orq onda esperar e orq relatorio validar aprovam entrega atômica e rejeitam SHA divergente"
else
  fail "espera/validação de relatório falhou (espera=$OUT_ESPERA val=$OUT_VAL rc_bad=$rc_sha_bad)"
fi

# 7. Retomada idempotente (`orq us retomar` com relatório já válido não envia prompt)
PROMPT_ANTES="$(grep -c '^agent prompt ' "$SMOKE_HERDR_LOG" || true)"
rc_ret=0
OUT_RET="$("$ORQ_BIN" us retomar orq/900 --agente tg-900_executor --relatorio "$REL_R1" --rodada 1 --sha "$SHA_R1" --pr "https://github.com/BasisTI/skills/pull/900" --chave smoke-r1 --output json 2>&1)" || rc_ret=$?
PROMPT_DEPOIS="$(grep -c '^agent prompt ' "$SMOKE_HERDR_LOG" || true)"
if [ "$rc_ret" -eq 0 ] && [ "$(jq -r '.estado' <<<"$OUT_RET")" = "entrega_valida" ] && [ "$PROMPT_ANTES" -eq "$PROMPT_DEPOIS" ]; then
  ok "orq us retomar reconhece entrega_valida sem duplicar prompt"
else
  fail "orq us retomar falhou (rc=$rc_ret out=$OUT_RET; prompts $PROMPT_ANTES -> $PROMPT_DEPOIS)"
fi

# 8. Recorrência técnica (`orq us achado`) e aprovação de PR (`orq us pr-aprovar`) via Central loopback
OUT_ACH="$("$ORQ_BIN" us achado orq/900 --rodada 1 --pr "https://github.com/BasisTI/skills/pull/900" --classe contrato_flag --severidade menor --variante "v1" --justificativa "smoke" --output json)"
OUT_APR="$("$ORQ_BIN" us pr-aprovar orq/900 --rodada 1 --pr "https://github.com/BasisTI/skills/pull/900" --sha "$SHA_R1" --modelo gpt-6.3-astra --output json)"
NAT_ENVIADA="$(jq -r 'select(.metodo | contains("Achado")) | .body.args[0].Natureza // .body.args[0].natureza // ""' "$RPC_LOG" | tail -n 1)"
if grep -q 'Achado' "$RPC_LOG" \
  && grep -q '"AprovarPR"' "$RPC_LOG" \
  && [ "$(jq -r '.avaliacao.natureza' <<<"$OUT_ACH")" = "tecnica" ] \
  && [ "$(jq -r '.vigente' <<<"$OUT_APR")" = "true" ]; then
  ok "orq us achado (natureza=${NAT_ENVIADA:-tecnica}) e orq us pr-aprovar integrados com Central loopback"
else
  fail "orq us achado / pr-aprovar falhou (ach=$OUT_ACH apr=$OUT_APR)"
fi

if [ "$falhas" -gt 0 ]; then
  echo "FALHOU: $falhas etapa(s) do smoke test"
  exit 1
fi
echo "OK: smoke test completo de onda passou (8/8 etapas)"
