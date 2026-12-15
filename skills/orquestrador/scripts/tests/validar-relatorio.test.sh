#!/bin/bash
# Testes de scripts/validar-relatorio.py (US #145).

set -euo pipefail

AQUI=$(cd "${BASH_SOURCE[0]%/*}" && pwd)
SCRIPT="$AQUI/../validar-relatorio.py"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

falhas=0
check() {
  local nome="$1" esp_rc="$2" esp_motivo="$3"
  shift 3
  local out rc=0
  out=$(python3 "$SCRIPT" "$@" 2>&1) || rc=$?
  local mot
  mot=$(jq -r '.motivo // ""' <<<"$out" 2>/dev/null || echo "")
  if [ "$rc" -eq "$esp_rc" ] && [ "$mot" = "$esp_motivo" ]; then
    echo "ok   $nome"
  else
    echo "FAIL $nome (rc=$rc esp=$esp_rc mot=$mot esp=$esp_motivo out=$out)"
    falhas=$((falhas + 1))
  fi
}

# 1. Ausente
check "relatório ausente" 1 ausente --arquivo "$TMP/nao-existe.md" --rodada 6 --sha 0bc4805

# 2. Vazio
: >"$TMP/vazio.md"
check "relatório vazio" 1 vazio --arquivo "$TMP/vazio.md" --rodada 6 --sha 0bc4805

# 3. Antigo (mtime anterior ao início da rodada)
cat >"$TMP/antigo.md" <<'EOF'
# Relatório R6
Rodada: 6
SHA: 0bc48059b5d9948237395c59d04a0d2dab65871c
Evidências: testes passaram
EOF
touch -d "2026-12-10 00:00:00 UTC" "$TMP/antigo.md"
check "relatório antigo" 1 antigo --arquivo "$TMP/antigo.md" --rodada 6 --sha 0bc4805 --inicio-epoch 1797200000

# 4. Incompleto
cat >"$TMP/incompleto.md" <<'EOF'
# Relatório R6
Rodada: 6
SHA: 0bc4805
Status: em andamento
EOF
check "relatório incompleto" 1 incompleto --arquivo "$TMP/incompleto.md" --rodada 6 --sha 0bc4805

# 5. Rodada divergente
cat >"$TMP/rodada_errada.md" <<'EOF'
# Relatório R5
Rodada: 5
SHA: 0bc48059b5d9948237395c59d04a0d2dab65871c
Evidências: testes passaram
EOF
check "rodada divergente" 1 rodada_divergente --arquivo "$TMP/rodada_errada.md" --rodada 6 --sha 0bc4805

# 6. SHA divergente
cat >"$TMP/sha_errado.md" <<'EOF'
# Relatório R6
Rodada: 6
SHA: deadbeef1234567890
Evidências: testes passaram
EOF
check "SHA divergente" 1 sha_divergente --arquivo "$TMP/sha_errado.md" --rodada 6 --sha 0bc4805

# 7. Válido (prefixo casa com SHA completo)
cat >"$TMP/valido.md" <<'EOF'
# Relatório R6
Rodada: 6
SHA: 0bc48059b5d9948237395c59d04a0d2dab65871c
Evidências: go test -race ./... verde
EOF
check "relatório válido com prefixo SHA" 0 ok --arquivo "$TMP/valido.md" --rodada 6 --sha 0bc4805

if [ "$falhas" -gt 0 ]; then
  echo "FALHOU: $falhas caso(s)"
  exit 1
fi
echo "OK: todos os casos de validar-relatorio.py passaram"
