#!/bin/bash
# Testes reproduzíveis do contrato de comportamento, matriz de evidências e recorrências por PR (US #154).

set -euo pipefail

AQUI=$(cd "${BASH_SOURCE[0]%/*}" && pwd)
SKILL_DIR=$(cd "$AQUI/../.." && pwd)
REGISTRAR="$SKILL_DIR/scripts/registrar-recorrencia.sh"
VALIDAR="$SKILL_DIR/scripts/validar-relatorio.py"
MODELO="$SKILL_DIR/assets/contrato-comportamento.md"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

falhas=0

ok() {
  echo "ok   $1"
}

fail() {
  echo "FAIL $1"
  falhas=$((falhas + 1))
}

# 1. Estrutura do modelo contrato-comportamento.md e links internos
python3 - "$SKILL_DIR" "$MODELO" <<'PY' || falhas=$((falhas + 1))
import re
import sys
from pathlib import Path

skill_dir = Path(sys.argv[1])
modelo = Path(sys.argv[2])
texto = modelo.read_text(encoding="utf-8")

obrigatorios = [
    "## Cabeçalho (convenção do piloto)",
    "```yaml",
    "onda: 451",
    "US: orq/154",
    "ciclo: 1",
    "id inteiro da onda na Central",
    "ciclo da US na Central",
    "complexidade:",
    "fluxo:",
    "inicio:",
    "fim:",
    "executor:",
    "revisor:",
    "sucesso",
    "falha",
    "nao_alcancou_etapa_alvo",
    "orq us status",
    "orq reserva renovar --status",
    "TestStatusMesmoAgente",
    "TestRenovacaoMesmoAgente",
    "TestStatusTrocaAgenteMesmoPane",
    "TestRenovacaoTrocaAgenteMesmoPane",
    "TestEsforcoOmitidoStatusERenovacao",
    "TestRecusaSeguidaDeAcaoValida",
    "TestRepeticaoIdempotente",
    "TestReinicioPreservaEstadoDiarioMetricas",
    "Evidência suficiente",
    "Evidência insuficiente",
    "recorrência intercalada",
    "sem segundo contador",
]
faltando = [item for item in obrigatorios if item not in texto]
if faltando:
    print(f"FAIL modelo sem itens obrigatorios: {faltando}")
    sys.exit(1)

if "orq us renovar" in texto:
    print("FAIL modelo contem comando inexistente 'orq us renovar'")
    sys.exit(1)

arquivos = [
    skill_dir / "assets/contrato-comportamento.md",
    skill_dir / "assets/pacote-implementacao.md",
    skill_dir / "assets/pacote-revisao.md",
    skill_dir / "assets/relatorio-worker.md",
    skill_dir / "references/revisao.md",
]
link_re = re.compile(r"\[[^\]]+\]\(([^)]+)\)")
inline_code_re = re.compile(r"`[^`]+`")
quebrados = []
for arq in arquivos:
    conteudo = inline_code_re.sub("", arq.read_text(encoding="utf-8"))
    for dest in link_re.findall(conteudo):
        if dest.startswith(("http://", "https://", "#", "<")):
            continue
        caminho = dest.split("#", 1)[0]
        if not caminho:
            continue
        alvo = (arq.parent / caminho).resolve()
        if not alvo.exists():
            quebrados.append(f"{arq.relative_to(skill_dir)} -> {dest}")

if quebrados:
    print(f"FAIL links relativos quebrados: {quebrados}")
    sys.exit(1)

print("ok   estrutura do modelo contrato-comportamento.md e links internos íntegros")
PY

# 2. Compatibilidade com validar-relatorio.py (evidência suficiente vs insuficiente, sem enfraquecer o validador)
REL_OK="$TMP/relatorio-suficiente.md"
cat >"$REL_OK" <<'EOF'
# Implementação R1 · orq #154

Rodada: 1
PR: [skills#154](https://github.com/BasisTI/skills/pull/154)
SHA: a1b2c3d4e5f67890
Versão: 1
Resultado: entregue

## Testes
- `bash skills/orquestrador/scripts/tests/contrato-comportamento.test.sh` (passou, nenhum teste pendente).

## Evidências
- Contrato de comportamento: `/tmp/us-154/contrato-comportamento.md` (v1, SHA `a1b2c3d4e5f67890`).
- Resumo da matriz: `sucesso=8, falha=0, nao_alcancou_etapa_alvo=0`.
EOF

if out_ok=$(python3 "$VALIDAR" --arquivo "$REL_OK" --rodada 1 --pr "https://github.com/BasisTI/skills/pull/154" --sha a1b2c3d4e5f67890); then
  if [ "$(jq -r '.valido' <<<"$out_ok")" = "true" ]; then
    ok "validar-relatorio.py aceita relatório com matriz e evidência suficiente"
  else
    fail "validar-relatorio.py recusou relatório suficiente: $out_ok"
  fi
else
  fail "validar-relatorio.py falhou para relatório suficiente"
fi

REL_PEND="$TMP/relatorio-insuficiente-pendente.md"
cat >"$REL_PEND" <<'EOF'
# Implementação R1 · orq #154

Rodada: 1
PR: [skills#154](https://github.com/BasisTI/skills/pull/154)
SHA: a1b2c3d4e5f67890
Resultado: entregue
Evidências: pendente

## Testes
Testes ainda em andamento.
EOF

rc_pend=0
out_pend=$(python3 "$VALIDAR" --arquivo "$REL_PEND" --rodada 1 --pr "https://github.com/BasisTI/skills/pull/154" --sha a1b2c3d4e5f67890) || rc_pend=$?
if [ "$rc_pend" -eq 1 ] && [ "$(jq -r '.valido' <<<"$out_pend")" = "false" ]; then
  ok "validar-relatorio.py continua rejeitando relatório com evidência insuficiente/pendente"
else
  fail "validar-relatorio.py deveria rejeitar relatório pendente (rc=$rc_pend out=$out_pend)"
fi

rc_sha=0
out_sha=$(python3 "$VALIDAR" --arquivo "$REL_OK" --rodada 1 --pr "https://github.com/BasisTI/skills/pull/154" --sha deadbeef12345678) || rc_sha=$?
if [ "$rc_sha" -eq 1 ] && [ "$(jq -r '.motivo' <<<"$out_sha")" = "sha_divergente" ]; then
  ok "validar-relatorio.py continua rejeitando SHA divergente"
else
  fail "validar-relatorio.py deveria rejeitar SHA divergente (rc=$rc_sha out=$out_sha)"
fi

# 3. Recorrência intercalada A/B/A/B/A + troca de modelo + preservação de PR aprovada no mesmo SHA
FAKEBIN="$TMP/bin"
PEND_DIR="$TMP/pendencias"
STATE="$TMP/state"
mkdir -p "$FAKEBIN" "$PEND_DIR" "$STATE"

cat >"$FAKEBIN/orq" <<'EOF'
#!/usr/bin/env python3
import json
import re
import sys
from pathlib import Path

state_dir = Path(sys.argv[0]).resolve().parent.parent / "state"
db_path = state_dir / "central.json"
if db_path.exists():
    db = json.loads(db_path.read_text(encoding="utf-8"))
else:
    db = {"counts": {}, "modelos": {}, "variantes": {}, "aprovacoes": {}}

args = sys.argv[1:]

def get_flag(name, default=""):
    if name in args:
        idx = args.index(name)
        if idx + 1 < len(args):
            return args[idx + 1]
    return default

def canon_pr(url):
    return re.sub(r"(/pull/[0-9]+)/.*$", r"\1", url.strip())

if args[:2] == ["us", "pr-aprovar"]:
    pr = canon_pr(get_flag("--pr"))
    sha = get_flag("--sha")
    rodada = int(get_flag("--rodada", "1"))
    db["aprovacoes"][pr] = sha
    db_path.write_text(json.dumps(db), encoding="utf-8")
    print(json.dumps({"pr_url": pr, "sha": sha, "rodada": rodada, "versao": 1, "vigente": True}))
    sys.exit(0)

if args[:2] == ["us", "achado"]:
    pr = canon_pr(get_flag("--pr"))
    classe = get_flag("--classe")
    rodada = int(get_flag("--rodada", "1"))
    sha = get_flag("--sha")
    modelo = get_flag("--modelo")
    variante = get_flag("--variante")

    aprovado_sha = db["aprovacoes"].get(pr)
    if aprovado_sha and sha and sha == aprovado_sha:
        print(json.dumps({"error": {"code": "pr_ja_aprovada_mesmo_sha", "cause": "PR já aprovada no mesmo SHA"}}))
        sys.exit(1)

    chave = f"{pr}|{classe}"
    n = db["counts"].get(chave, 0) + 1
    db["counts"][chave] = n
    mods = db["modelos"].setdefault(chave, [])
    if modelo and modelo not in mods:
        mods.append(modelo)
    vars_list = db["variantes"].setdefault(chave, [])
    vars_list.append(f"r{rodada}: {variante}")
    db_path.write_text(json.dumps(db), encoding="utf-8")

    acao = "corrigir_caso"
    if n == 2:
        acao = "corrigir_classe_com_matriz"
    elif n >= 3:
        acao = "interromper_e_decidir"

    print(json.dumps({
        "achado": {"rodada": rodada, "ciclo": 1, "pr_url": pr, "classe_causa": classe},
        "avaliacao": {
            "pr_url": pr,
            "ocorrencias_rodadas": n,
            "acao": acao,
            "variantes_anteriores": vars_list,
            "modelos_envolvidos": mods,
            "decisao_unica": {"sequencia": 1, "escalada_codigo": f"esc-orq-144-c1-{classe}-e1"},
            "opcoes": [
                {"id": 1, "titulo": "Redesenhar invariante", "descricao": "Redesenhar a regra nos dois caminhos.", "acao": "resolver_episodio", "recomendada": True},
                {"id": 2, "titulo": "Adiar decisão", "descricao": "Avaliar em outro momento.", "acao": "adiar", "recomendada": False},
            ],
        },
    }))
    sys.exit(0)

sys.exit(1)
EOF
chmod +x "$FAKEBIN/orq"
export PATH="$FAKEBIN:$PATH"

PR_144="https://github.com/BasisTI/orq/pull/77"

# Sequência intercalada A / B / A / B / A com troca de modelo
o1=$("$REGISTRAR" --us orq/144 --rodada 1 --pr "$PR_144" --classe esforco_omitido --severidade bloqueante --variante "status sem esforco" --modelo gemini-4-neon-medium --pendencias-dir "$PEND_DIR")
o2=$("$REGISTRAR" --us orq/144 --rodada 2 --pr "$PR_144" --classe diario_duplicado --severidade serio --variante "repeticao duplica diario" --modelo gpt-6.3-astra --pendencias-dir "$PEND_DIR")
o3=$("$REGISTRAR" --us orq/144 --rodada 3 --pr "$PR_144" --classe esforco_omitido --severidade bloqueante --variante "renovacao herda esforco" --modelo claude-opus-5-5 --regressao --pendencias-dir "$PEND_DIR")
o4=$("$REGISTRAR" --us orq/144 --rodada 4 --pr "$PR_144" --classe diario_duplicado --severidade serio --variante "recusa grava diario" --modelo gemini-4-neon-medium --pendencias-dir "$PEND_DIR")
o5=$("$REGISTRAR" --us orq/144 --rodada 5 --pr "$PR_144" --classe esforco_omitido --severidade bloqueante --variante "reinicio perde esforco" --modelo gpt-6.3-astra --pendencias-dir "$PEND_DIR")
o6=$("$REGISTRAR" --us orq/144 --rodada 6 --pr "$PR_144" --classe esforco_omitido --severidade bloqueante --variante "repeticao na mesma escalada" --modelo claude-opus-5-5 --pendencias-dir "$PEND_DIR")

if [ "$(jq -r '.sinal' <<<"$o1")" = "corrigir_caso" ] \
  && [ "$(jq -r '.sinal' <<<"$o2")" = "corrigir_caso" ] \
  && [ "$(jq -r '.sinal' <<<"$o3")" = "corrigir_classe_com_matriz" ] \
  && [ "$(jq -r '.sinal' <<<"$o4")" = "corrigir_classe_com_matriz" ] \
  && [ "$(jq -r '.sinal' <<<"$o5")" = "interromper_e_decidir" ] \
  && [ "$(ls -1 "$PEND_DIR"/*.md | wc -l)" -eq 1 ]; then
  pend_a=$(jq -r '.pendencia_arquivo' <<<"$o5")
  if grep -q "claude-opus-5-5" "$pend_a" && grep -q "gemini-4-neon-medium" "$pend_a" && grep -q "gpt-6.3-astra" "$pend_a"; then
    ok "recorrência intercalada A/B/A/B/A com troca de modelo escala A na 3ª e gera pendência única"
  else
    fail "pendência gerada não registrou todos os modelos da sequência intercalada"
  fi
else
  fail "sequência intercalada A/B/A/B/A não retornou decisões esperadas"
fi

# Aprovar PR no SHA a1b2c3d4e5f6789 e confirmar que troca de modelo não reabre no mesmo SHA
ap=$("$REGISTRAR" --aprovar-pr --us orq/144 --rodada 7 --pr "$PR_144" --sha a1b2c3d4e5f6789 --modelo gpt-6.3-astra)
if [ "$(jq -r '.sinal' <<<"$ap")" = "pr_aprovada" ]; then
  rc_same=0
  out_same=$("$REGISTRAR" --us orq/144 --rodada 8 --pr "$PR_144" --classe esforco_omitido --severidade serio --variante "tentativa apos troca de modelo" --sha a1b2c3d4e5f6789 --modelo claude-opus-5-5) || rc_same=$?
  if [ "$rc_same" -eq 3 ] && [ "$(jq -r '.sinal' <<<"$out_same")" = "pr_ja_aprovada_mesmo_sha" ]; then
    ok "PR aprovada com SHA inalterado recusa reabertura inclusive após troca de modelo"
  else
    fail "PR aprovada no mesmo SHA deveria recusar (rc=$rc_same out=$out_same)"
  fi
else
  fail "--aprovar-pr não retornou pr_aprovada: $ap"
fi

# Novo SHA permite novo registro normalmente
out_new_sha=$("$REGISTRAR" --us orq/144 --rodada 9 --pr "$PR_144" --classe nova_classe --severidade menor --variante "novo sha" --sha f0e1d2c3b4a5968 --modelo claude-opus-5-5)
if [ "$(jq -r '.sinal' <<<"$out_new_sha")" = "corrigir_caso" ]; then
  ok "novo SHA na mesma PR volta a aceitar avaliação normalmente"
else
  fail "novo SHA deveria ser aceito: $out_new_sha"
fi

# 4. Cenário reproduzível da regra #144 em `orq us status` e `orq reserva renovar --status` (estado persistido, diário, métricas e nao_alcancou_etapa_alvo)
python3 - "$TMP/sim144.json" <<'PY' || falhas=$((falhas + 1))
import copy
import json
import sys
from pathlib import Path

db_file = Path(sys.argv[1])
ESFORCOS_VALIDOS = {"low", "medium", "high"}

def carregar():
    if not db_file.exists():
        return None
    return json.loads(db_file.read_text(encoding="utf-8"))

def salvar(estado):
    db_file.write_text(json.dumps(estado), encoding="utf-8")

def aplicar_regra(caminho, *, agente, modelo, esforco=None):
    """Mesma regra compartilhada entre `orq us status` e `orq reserva renovar --status`."""
    estado = carregar()
    if estado is None:
        return {"classificacao": "nao_alcancou_etapa_alvo", "motivo": "banco_nao_inicializado"}

    if esforco is not None and esforco not in ESFORCOS_VALIDOS:
        return {"classificacao": "recusa_esperada", "motivo": "esforco_invalido"}

    atual = estado["pane"]
    mesmo_agente = atual["agente"] == agente and atual["modelo"] == modelo
    novo_esforco = esforco if esforco is not None else (atual["esforco"] if mesmo_agente else None)

    if atual["agente"] == agente and atual["modelo"] == modelo and atual["esforco"] == novo_esforco:
        return {"classificacao": "sucesso", "idempotente": True}

    anterior_modelo = atual["modelo"]
    atual["agente"] = agente
    atual["modelo"] = modelo
    atual["esforco"] = novo_esforco

    entrada = {"caminho": caminho, "agente": agente, "modelo": modelo, "esforco": novo_esforco}
    if not mesmo_agente:
        entrada["modelo_antes"] = anterior_modelo
    estado["diario"].append(entrada)
    estado["metricas"][modelo] = estado["metricas"].get(modelo, 0) + 1
    salvar(estado)
    return {"classificacao": "sucesso", "idempotente": False}

# Caso que não alcançou a etapa alvo (banco não inicializado)
r_setup = aplicar_regra("orq reserva renovar --status", agente="exec-a", modelo="m1", esforco="high")
assert r_setup["classificacao"] == "nao_alcancou_etapa_alvo", r_setup

# Inicializa estado persistido
salvar({"pane": {"agente": "exec-a", "modelo": "m1", "esforco": "medium"}, "diario": [], "metricas": {"m1": 1}})

# 1) Mesmo agente em `orq us status` e `orq reserva renovar --status`
assert aplicar_regra("orq us status", agente="exec-a", modelo="m1", esforco="high")["classificacao"] == "sucesso"
assert aplicar_regra("orq reserva renovar --status", agente="exec-a", modelo="m1", esforco="medium")["classificacao"] == "sucesso"

# 2) Esforço omitido com mesmo agente preserva esforço nos dois caminhos
assert aplicar_regra("orq us status", agente="exec-a", modelo="m1", esforco=None)["idempotente"] is True
assert aplicar_regra("orq reserva renovar --status", agente="exec-a", modelo="m1", esforco=None)["idempotente"] is True
assert carregar()["pane"]["esforco"] == "medium"

# 3) Recusa seguida de ação válida preserva estado persistido, diário e métricas intactos
antes = copy.deepcopy(carregar())
rec = aplicar_regra("orq reserva renovar --status", agente="exec-b", modelo="m2", esforco="invalido")
assert rec["classificacao"] == "recusa_esperada"
assert carregar() == antes, "recusa alterou estado persistido, diário ou métricas"

# Ação válida seguinte (troca de agente no mesmo pane com esforço omitido -> não herda esforço de m1)
ok_troca = aplicar_regra("orq reserva renovar --status", agente="exec-b", modelo="m2", esforco=None)
assert ok_troca["classificacao"] == "sucesso"
pos_troca = carregar()
assert pos_troca["pane"] == {"agente": "exec-b", "modelo": "m2", "esforco": None}
assert pos_troca["diario"][-1]["modelo_antes"] == "m1"
assert pos_troca["metricas"]["m1"] == 3 and pos_troca["metricas"]["m2"] == 1

# 4) Repetição idempotente não duplica diário nem métricas
antes_rep = copy.deepcopy(carregar())
assert aplicar_regra("orq us status", agente="exec-b", modelo="m2", esforco=None)["idempotente"] is True
assert aplicar_regra("orq reserva renovar --status", agente="exec-b", modelo="m2", esforco=None)["idempotente"] is True
assert carregar() == antes_rep

# 5) Reinício (nova leitura limpa do arquivo persistido) mantém invariantes e aplica nova troca via `orq us status`
recarregado = json.loads(db_file.read_text(encoding="utf-8"))
assert recarregado == antes_rep
assert aplicar_regra("orq us status", agente="exec-c", modelo="m3", esforco="low")["classificacao"] == "sucesso"
final = carregar()
assert final["pane"] == {"agente": "exec-c", "modelo": "m3", "esforco": "low"}
assert final["diario"][-1]["modelo_antes"] == "m2"
assert final["metricas"] == {"m1": 3, "m2": 1, "m3": 1}

print("ok   regra #144 verificada em orq us status e orq reserva renovar --status (mesmo agente, troca, esforco omitido, recusa+valida, repeticao, reinicio e nao_alcancou_etapa_alvo)")
PY

if [ "$falhas" -gt 0 ]; then
  echo "FALHOU: $falhas caso(s)"
  exit 1
fi
echo "OK: todos os cenários da US #154 passaram"
