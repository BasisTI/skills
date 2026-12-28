#!/bin/bash
# Verificações de integridade do desenho prévio enxuto (`desenho.md`) e contratos reais de seleção/relatório.

set -euo pipefail

AQUI=$(cd "${BASH_SOURCE[0]%/*}" && pwd)
SKILL_DIR=$(cd "$AQUI/../.." && pwd)
ORQ_BIN="${ORQ_BIN:-orq}"
EXAMPLE_TOML="$SKILL_DIR/assets/orquestrador.example.toml"

if ! command -v "$ORQ_BIN" >/dev/null 2>&1; then
  echo "ERRO: binário orq não encontrado (defina ORQ_BIN ou coloque orq no PATH)" >&2
  exit 1
fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

falhas=0

pass() {
  echo "ok   $1"
}

fail() {
  echo "FAIL $1"
  falhas=$((falhas + 1))
}

assert_grep() {
  local nome="$1" padrao="$2" arq="$3"
  if grep -qE "$padrao" "$arq"; then
    pass "$nome"
  else
    fail "$nome (padrão '$padrao' ausente em $arq)"
  fi
}

# 1. Integridade de arquivos, links relativos e ausência de link para contrato-comportamento.md
python3 - "$SKILL_DIR" <<'PY'
import re
import sys
from pathlib import Path

skill_dir = Path(sys.argv[1])
alvos = [
    skill_dir / "SKILL.md",
    skill_dir / "references/ondas-e-despacho.md",
    skill_dir / "references/revisao-e-conclusao.md",
    skill_dir / "assets/pacote-worker.md",
]

erros = []
link_re = re.compile(r"\[[^\]]+\]\(([^)]+)\)")
for arq in alvos:
    if not arq.is_file():
        erros.append(f"arquivo ausente: {arq}")
        continue
    texto = arq.read_text(encoding="utf-8")
    sem_blocos = re.sub(r"```.*?```", "", texto, flags=re.DOTALL)
    sem_codigo = re.sub(r"`[^`]*`", "", sem_blocos)
    if re.search(r"\]\([^)]*contrato-comportamento\.md[^)]*\)", sem_codigo):
        erros.append(f"link indevido para contrato-comportamento.md em {arq}")
    for m in link_re.finditer(sem_codigo):
        destino = m.group(1)
        if destino.startswith(("http://", "https://", "#")):
            continue
        caminho_rel = destino.split("#", 1)[0]
        if not caminho_rel:
            continue
        resolvido = (arq.parent / caminho_rel).resolve()
        if not resolvido.exists():
            erros.append(f"link quebrado em {arq.relative_to(skill_dir)}: {destino}")

if erros:
    for e in erros:
        print(e)
    sys.exit(1)
PY
if [ $? -eq 0 ]; then
  pass "links relativos válidos e contrato-comportamento.md ausente"
else
  fail "validação de links relativos"
fi

# 2. Requisitos documentais mínimos da nota enxuta de desenho prévio (desenho.md)
REF="$SKILL_DIR/references/revisao-e-conclusao.md"
assert_grep "nota curta de desenho prévio em revisao-e-conclusao.md" "desenho\.md" "$REF"
assert_grep "restrito a mudanças irreversíveis em revisao-e-conclusao.md" "irreversíveis" "$REF"
assert_grep "desenho.md citado em SKILL.md" "desenho\.md" "$SKILL_DIR/SKILL.md"
assert_grep "desenho.md citado em pacote-worker.md" "desenho\.md" "$SKILL_DIR/assets/pacote-worker.md"

# 3. Contratos reais: seleção sem --sha (orq alias selecionar|validar) e validação de relatório R1 (orq relatorio validar)
US_DIR="$TMP/orq/TG-903"
mkdir -p "$US_DIR/implementacao/r1"

CONTRATO_JSON="$US_DIR/contrato-execucao.json"
"$ORQ_BIN" alias selecionar \
  --config "$EXAMPLE_TOML" \
  --papel revisao \
  --executor-familia claude \
  --onda 451 \
  --projeto basisti-skills \
  --us 903 \
  --rodada 1 \
  --base origin/main \
  --saida "$CONTRATO_JSON" \
  --output json >/dev/null

"$ORQ_BIN" alias validar "$CONTRATO_JSON" \
  --config "$EXAMPLE_TOML" \
  --base origin/main \
  --output json >/dev/null

FAM_REV=$(jq -r '.escolhido.familia' "$CONTRATO_JSON")
VERSAO_JSON=$(jq -r '.versao_contrato' "$CONTRATO_JSON")
if [ "$FAM_REV" != "claude" ] && [ -n "$FAM_REV" ] && [ "$VERSAO_JSON" != "null" ]; then
  pass "seleção e validação sem --sha via orq alias mantém contrato JSON intacto e família distinta ($FAM_REV)"
else
  fail "contrato JSON ou família inválida (fam=$FAM_REV versao=$VERSAO_JSON)"
fi

cat >"$US_DIR/implementacao/r1/relatorio.md" <<'EOF'
# Relatório de Implementação R1 — orq #903
Rodada: 1
PR: [skills#903](https://github.com/BasisTI/skills/pull/903)
SHA: 1111111222222233333334444444555555566666
Resultado: entregue

## Testes
Todos os testes locais passaram.

## Evidências
- desenho.md consultado para a mudança irreversível.
EOF

if "$ORQ_BIN" relatorio validar --arquivo "$US_DIR/implementacao/r1/relatorio.md" --rodada 1 --sha 1111111222222233333334444444555555566666 --pr BasisTI/skills#903 --output json >/dev/null; then
  pass "orq relatorio validar valida relatório R1 normalmente"
else
  fail "orq relatorio validar recusou relatório R1 válido"
fi

if [ "$falhas" -ne 0 ]; then
  echo "FALHOU: $falhas erro(s)"
  exit 1
fi

echo "OK: todas as verificações de desenho prévio e contratos reais passaram"
