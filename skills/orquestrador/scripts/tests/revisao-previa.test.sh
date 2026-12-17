#!/bin/bash
# Casos reproduzíveis e verificações da revisão técnica prévia (US #153).

set -euo pipefail

AQUI=$(cd "${BASH_SOURCE[0]%/*}" && pwd)
SKILL_DIR=$(cd "$AQUI/../.." && pwd)
SELECIONAR="$SKILL_DIR/scripts/selecionar-alias.py"
VALIDAR_REL="$SKILL_DIR/scripts/validar-relatorio.py"
EXAMPLE_TOML="$SKILL_DIR/assets/orquestrador.example.toml"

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

validar_contrato_piloto() {
  local arq="$1" esp_comp="$2" esp_fluxo="$3" esp_rev="$4"
  python3 - "$arq" "$esp_comp" "$esp_fluxo" "$esp_rev" <<'PY'
import re
import sys
from pathlib import Path

arq, esp_comp, esp_fluxo, esp_rev = sys.argv[1:5]
texto = Path(arq).read_text(encoding="utf-8")

def extrair(campo):
    m = re.search(rf"(?m)^-\s+\*\*{re.escape(campo)}:\*\*\s*(.+?)\s*$", texto)
    return m.group(1) if m else None

campos = {}
for c in ("onda", "US", "ciclo", "complexidade", "fluxo", "inicio", "fim", "executor", "revisor"):
    v = extrair(c)
    if not v:
        print(f"campo obrigatório ausente: {c}")
        sys.exit(1)
    campos[c] = v

if campos["complexidade"] != esp_comp:
    print(f"complexidade={campos['complexidade']} != {esp_comp}")
    sys.exit(1)
if campos["fluxo"] != esp_fluxo:
    print(f"fluxo={campos['fluxo']} != {esp_fluxo}")
    sys.exit(1)
if esp_rev == "n/a":
    if campos["revisor"] != "n/a":
        print(f"revisor={campos['revisor']} != n/a")
        sys.exit(1)
else:
    if campos["revisor"] == "n/a":
        print("revisor não pode ser n/a em fluxo antecipado")
        sys.exit(1)
if not re.match(r"^[1-9]\d*$", campos["ciclo"]):
    print(f"ciclo inválido (esperado inteiro >= 1 da US na Central): {campos['ciclo']}")
    sys.exit(1)

rfc3339 = re.compile(r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(Z|[+-]\d{2}:\d{2})$")
for t in ("inicio", "fim"):
    if not rfc3339.match(campos[t]):
        print(f"{t} fora de RFC3339 com fuso: {campos[t]}")
        sys.exit(1)
PY
}

# 1. Integridade de arquivos, links relativos e ausência de link para contrato-comportamento.md
python3 - "$SKILL_DIR" <<'PY'
import re
import sys
from pathlib import Path

skill_dir = Path(sys.argv[1])
alvos = [
    skill_dir / "SKILL.md",
    skill_dir / "references/despacho.md",
    skill_dir / "references/revisao-previa.md",
    skill_dir / "assets/proposta-desenho.md",
    skill_dir / "assets/parecer-desenho.md",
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
  pass "links relativos válidos e contrato-comportamento.md sem link quebrado"
else
  fail "validação de links relativos"
fi

# 2. Requisitos documentais mínimos na referência e nos modelos
REF="$SKILL_DIR/references/revisao-previa.md"
PROP="$SKILL_DIR/assets/proposta-desenho.md"
PAR="$SKILL_DIR/assets/parecer-desenho.md"

assert_grep "sinal concorrência" "Concorrência" "$REF"
assert_grep "sinal identidade" "Identidade" "$REF"
assert_grep "sinal recuperação" "Recuperação" "$REF"
assert_grep "sinal migração" "Migração" "$REF"
assert_grep "sinal integração entre repositórios" "Integração entre repositórios" "$REF"
assert_grep "exemplo ilustrativo US #143" "US #143.*checks de CI homônimos concorrentes" "$REF"
assert_grep "exemplo ilustrativo US #144" "US #144.*identidade da tentativa nos caminhos de status e renovação" "$REF"
assert_grep "exemplo ilustrativo US #145" "US #145" "$REF"
assert_grep "ciclo da US na Central" "ciclo da US na Central" "$REF"
assert_grep "operação antes do SHA sem --sha" "sem \`--sha\`" "$REF"
assert_grep "sem duas reservas simultâneas" "duas reservas de agente simultâneas" "$REF"
assert_grep "sem retomada automática sem despacho válido" "retomada automática.*despacho válido" "$REF"
assert_grep "limite de 1 análise e 1 consolidação" "uma análise.*uma consolidação" "$REF"
assert_grep "preservação R1 completa" "revisão R1 continua completa" "$REF"
assert_grep "modelo proposta: caminhos" "## Caminhos e componentes afetados" "$PROP"
assert_grep "modelo proposta: regras" "## Regras de comportamento e invariantes" "$PROP"
assert_grep "modelo proposta: limites" "## Limites e exclusões" "$PROP"
assert_grep "modelo proposta: testes" "## Estratégia de testes" "$PROP"
assert_grep "modelo parecer: premissas frágeis" "## Premissas frágeis" "$PAR"
assert_grep "modelo parecer: caminhos omitidos" "## Caminhos omitidos e riscos de desenho" "$PAR"

# 3. Caso 1 — simples (direto)
US1="$TMP/orq/TG-901"
mkdir -p "$US1/implementacao/r1"
cat >"$US1/pre-voo.md" <<'EOF'
# Pré-voo — orq #901
- **complexidade:** simples
- **justificativa:** ajuste textual isolado sem impacto em contrato, estado ou integração
- **fluxo:** direto
EOF

if [ ! -e "$US1/revisao-previa/proposta-desenho.md" ] && \
   [ ! -e "$US1/revisao-previa/parecer-desenho.md" ] && \
   grep -q "complexidade:\*\* simples" "$US1/pre-voo.md" && \
   grep -q "fluxo:\*\* direto" "$US1/pre-voo.md"; then
  pass "Caso 1 (simples/direto): pré-voo registrado sem etapa prévia"
else
  fail "Caso 1 (simples/direto)"
fi

# 4. Caso 2 — media (roteiro)
US2="$TMP/orq/TG-902"
mkdir -p "$US2/revisao-previa"
cat >"$US2/revisao-previa/.proposta-desenho.md.tmp" <<'EOF'
# Proposta de desenho (etapa prévia)
- **Identidade:** onda 451, orq #902, ciclo 1, media, roteiro
- **Executor:** implementacao-padrao (agy, gemini-4-neon-medium, gemini)
- **Janela da proposta:** inicio 2026-12-17T13:10:00-03:00, fim 2026-12-17T13:15:00-03:00
## Caminhos e componentes afetados
- skills/orquestrador/scripts/validar-relatorio.py
## Regras de comportamento e invariantes
- Rejeitar seção vazia com motivo explícito.
## Limites e exclusões
- Não alterar schema do contrato JSON.
## Estratégia de testes
- Rodar validar-relatorio.test.sh com novo caso de borda.
EOF
mv "$US2/revisao-previa/.proposta-desenho.md.tmp" "$US2/revisao-previa/proposta-desenho.md"

cat >"$US2/contrato-comportamento.md" <<'EOF'
# Contrato de comportamento — orq #902
- **onda:** 451
- **US:** orq #902
- **ciclo:** 1
- **complexidade:** media
- **fluxo:** roteiro
- **inicio:** 2026-12-17T13:10:00-03:00
- **fim:** 2026-12-17T13:18:00-03:00
- **executor:** implementacao-padrao (gemini-4-neon-medium, gemini)
- **revisor:** n/a

## Consolidação
Roteiro validado pelo coordenador; implementação R1 liberada sem parecer independente.
EOF

if validar_contrato_piloto "$US2/contrato-comportamento.md" "media" "roteiro" "n/a" && \
   [ -f "$US2/revisao-previa/proposta-desenho.md" ] && \
   [ ! -e "$US2/revisao-previa/parecer-desenho.md" ]; then
  pass "Caso 2 (media/roteiro): proposta + contrato consolidado sem parecer independente"
else
  fail "Caso 2 (media/roteiro)"
fi

# 5. Caso 3 — alta (antecipado, convergente) com reaproveitamento do contrato JSON e R1 isolada
US3="$TMP/orq/TG-903"
mkdir -p "$US3/revisao-previa" "$US3/implementacao/r1"

# Reaproveita scripts/selecionar-alias.py ANTES do SHA (sem --sha) sem alterar o schema do contrato JSON
CONTRATO_JSON="$US3/contrato-execucao.json"
python3 "$SELECIONAR" \
  --config "$EXAMPLE_TOML" \
  --papel revisao \
  --executor-familia claude \
  --onda 451 \
  --projeto basisti-skills \
  --us 903 \
  --rodada 1 \
  --base origin/main \
  --saida "$CONTRATO_JSON" >/dev/null

python3 "$SELECIONAR" \
  --config "$EXAMPLE_TOML" \
  --validar-contrato "$CONTRATO_JSON" \
  --base origin/main >/dev/null

FAM_REV=$(jq -r '.escolhido.familia' "$CONTRATO_JSON")
VERSAO_JSON=$(jq -r '.versao_contrato' "$CONTRATO_JSON")
if [ "$FAM_REV" != "claude" ] && [ -n "$FAM_REV" ] && [ "$VERSAO_JSON" != "null" ]; then
  pass "Caso 3: seleção e validação sem --sha via selecionar-alias.py mantém contrato JSON intacto e família distinta ($FAM_REV)"
else
  fail "Caso 3: contrato JSON ou família inválida (fam=$FAM_REV versao=$VERSAO_JSON)"
fi

cat >"$US3/revisao-previa/.proposta-desenho.md.tmp" <<'EOF'
# Proposta de desenho (etapa prévia)
- **Identidade:** onda 451, orq #903, ciclo 1, alta, antecipado
- **Executor:** implementacao-padrao (claude, claude-opus-4-6, claude)
- **Janela da proposta:** inicio 2026-12-17T13:20:00-03:00, fim 2026-12-17T13:28:00-03:00
## Caminhos e componentes afetados
- Retomada idempotente em scripts/retomar-worker.sh (perfil ilustrativo US #145).
## Regras de comportamento e invariantes
- Reivindicar exclusividade antes de enviar prompt.
## Limites e exclusões
- Não alterar política de fallback.
## Estratégia de testes
- Simular concorrência entre dois coordenadores em TMPDIR.
EOF
mv "$US3/revisao-previa/.proposta-desenho.md.tmp" "$US3/revisao-previa/proposta-desenho.md"

cat >"$US3/revisao-previa/.parecer-desenho.md.tmp" <<'EOF'
# Parecer de desenho (etapa prévia)
- **Identidade:** onda 451, orq #903, ciclo 1, alta, antecipado
- **Revisor:** revisao-padrao (codex, gpt-6.3-astra, gpt)
- **Veredito do desenho:** ajustes_na_consolidacao
## Premissas frágeis
- Assumir que o relatório não aparece entre a checagem e o envio do prompt.
## Caminhos omitidos e riscos de desenho
- Revalidação do relatório no instante imediatamente anterior ao envio.
## Ajustes recomendados para consolidação
- Incluir dupla verificação do relatório antes do prompt.
EOF
mv "$US3/revisao-previa/.parecer-desenho.md.tmp" "$US3/revisao-previa/parecer-desenho.md"

cat >"$US3/contrato-comportamento.md" <<'EOF'
# Contrato de comportamento — orq #903
- **onda:** 451
- **US:** orq #903
- **ciclo:** 1
- **complexidade:** alta
- **fluxo:** antecipado
- **inicio:** 2026-12-17T13:20:00-03:00
- **fim:** 2026-12-17T13:40:00-03:00
- **executor:** implementacao-padrao (claude-opus-4-6, claude)
- **revisor:** revisao-padrao (gpt-6.3-astra, gpt)

## Consolidação
Incorporada dupla verificação do relatório antes do envio do prompt. Etapa prévia encerrada no ciclo 1; R1 de implementação e revisão preservadas integralmente.
EOF

# Confirma que a etapa prévia não ocupa nem invalida a R1 real
cat >"$US3/implementacao/r1/relatorio.md" <<'EOF'
# Relatório de Implementação R1 — orq #903
Rodada: 1
PR: [skills#903](https://github.com/BasisTI/skills/pull/903)
SHA: 1111111222222233333334444444555555566666
Resultado: devolvida

## Testes
Todos os testes locais passaram.

## Evidências
- contrato-comportamento.md consultado como referência complementar.
EOF

if validar_contrato_piloto "$US3/contrato-comportamento.md" "alta" "antecipado" "revisao-padrao" && \
   python3 "$VALIDAR_REL" --arquivo "$US3/implementacao/r1/relatorio.md" --rodada 1 --sha 1111111222222233333334444444555555566666 --pr BasisTI/skills#903 >/dev/null; then
  pass "Caso 3 (alta/antecipado): proposta + parecer + consolidação única e R1 independente válida"
else
  fail "Caso 3 (alta/antecipado)"
fi

# 6. Caso 4 — alta (antecipado, impasse) sem ciclo 2 e sem iniciar implementação afetada
US4="$TMP/orq/TG-904"
mkdir -p "$US4/revisao-previa" "$US4/pendencias"

cat >"$US4/revisao-previa/proposta-desenho.md" <<'EOF'
# Proposta de desenho (etapa prévia)
- **Identidade:** onda 451, orq #904, ciclo 2 (ciclo da US na Central), alta, antecipado
## Caminhos e componentes afetados
- Identidade da tentativa nos caminhos de status e renovação (perfil ilustrativo US #144): alterar formato do identificador sem convivência com leitores antigos.
EOF

cat >"$US4/revisao-previa/parecer-desenho.md" <<'EOF'
# Parecer de desenho (etapa prévia)
- **Identidade:** onda 451, orq #904, ciclo 2 (ciclo da US na Central), alta, antecipado
- **Veredito do desenho:** impasse_para_decisao
## Divergências que exigem decisão humana
- Alterar o identificador sem convivência quebra consultas de status e renovação de tentativas em andamento; critérios não definem janela de transição.
EOF

cat >"$US4/contrato-comportamento.md" <<'EOF'
# Contrato de comportamento — orq #904
- **onda:** 451
- **US:** orq #904
- **ciclo:** 2
- **complexidade:** alta
- **fluxo:** antecipado
- **inicio:** 2026-12-17T14:00:00-03:00
- **fim:** 2026-12-17T14:15:00-03:00
- **executor:** implementacao-padrao (gemini-4-neon-medium, gemini)
- **revisor:** revisao-padrao (gpt-6.3-astra, gpt)

## Estado
Bloqueado por decisão humana (pendência `compatibilidade-identidade-tentativa`). Implementação afetada não iniciada; segunda análise de parecer não aberta.
EOF

cat >"$US4/pendencias/compatibilidade-identidade-tentativa.md" <<'EOF'
---
tipo: decisao
titulo: Manter convivência da identidade da tentativa em status e renovação na TG-904?
autor: orq-revisao-previa
opcoes:
  - id: 1
    titulo: Aceitar formato antigo e novo durante a transição
    descricao: Evita falha em tentativas em andamento ao custo de normalizar ambos os formatos temporariamente.
    recomendada: true
  - id: 2
    titulo: Trocar o formato imediatamente
    descricao: Simplifica os caminhos de status e renovação, mas invalida tentativas já abertas.
---
## Contexto
Na etapa prévia (ciclo 2 da US na Central), executor e revisor divergiram sobre manter convivência na identidade da tentativa.
## Pergunta
Qual política de compatibilidade adotar antes de iniciar a implementação R1?
## Recomendação
Opção 1, preservando tentativas ativas durante a transição.
## O que fica bloqueado
Início da implementação R1 dos caminhos de status e renovação da orq #904.
## Evidências
- revisao-previa/proposta-desenho.md
- revisao-previa/parecer-desenho.md
- contrato-comportamento.md
EOF

if validar_contrato_piloto "$US4/contrato-comportamento.md" "alta" "antecipado" "revisao-padrao" && \
   [ ! -d "$US4/implementacao/r1" ] && \
   [ ! -e "$US4/revisao-previa/parecer-desenho-r2.md" ] && \
   grep -q "^tipo: decisao$" "$US4/pendencias/compatibilidade-identidade-tentativa.md" && \
   grep -q "^## Contexto$" "$US4/pendencias/compatibilidade-identidade-tentativa.md" && \
   grep -q "^## Pergunta$" "$US4/pendencias/compatibilidade-identidade-tentativa.md" && \
   grep -q "^## Recomendação$" "$US4/pendencias/compatibilidade-identidade-tentativa.md" && \
   grep -q "^## O que fica bloqueado$" "$US4/pendencias/compatibilidade-identidade-tentativa.md" && \
   grep -q "^## Evidências$" "$US4/pendencias/compatibilidade-identidade-tentativa.md"; then
  pass "Caso 4 (alta/impasse): ciclo da US na Central, sem 2ª análise, sem R1 afetada e pendência válida gerada"
else
  fail "Caso 4 (alta/impasse)"
fi

if [ "$falhas" -ne 0 ]; then
  echo "FALHOU: $falhas erro(s)"
  exit 1
fi

echo "OK: todos os casos de revisão técnica prévia (US #153) passaram"
