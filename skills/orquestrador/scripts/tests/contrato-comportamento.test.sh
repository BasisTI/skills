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

# 1. Estrutura do modelo contrato-comportamento.md, links internos (preservando rótulos com crases) e controle negativo M2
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
    "--reserva",
    "--geracao",
    "divergencia_modelo",
    "us.despacho_divergencia",
    "reserva.renovar",
    "PostgreSQL",
    "TestCLIR17RenovarEsforcoEMesmoPane",
    "TestAchadosR17RenovarPreservaEsforcoDaDecisao",
    "TestAchadosR17TrocaDeProdutorMesmoPane",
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

if "reabertura do SQLite" in texto:
    print("FAIL modelo afirma reabertura de SQLite sem evidencia")
    sys.exit(1)

arquivos = [
    skill_dir / "assets/contrato-comportamento.md",
    skill_dir / "assets/pacote-implementacao.md",
    skill_dir / "assets/pacote-revisao.md",
    skill_dir / "assets/relatorio-worker.md",
    skill_dir / "references/revisao.md",
]

# Remove apenas blocos cercados e código inline que envolve o link inteiro (ex.: `[repo!1](url)`),
# preservando rótulos com crases como [`contrato-comportamento.md`](contrato-comportamento.md).
fenced_re = re.compile(r"```.*?```", re.DOTALL)
inline_link_code_re = re.compile(r"`[^`\n]*\[[^\]]+\]\([^)]+\)[^`\n]*`")
link_re = re.compile(r"\[[^\]]+\]\(([^)]+)\)")

def verificar_links(mapa_conteudos):
    quebrados = []
    for arq, conteudo in mapa_conteudos.items():
        limpo = fenced_re.sub("", conteudo)
        limpo = inline_link_code_re.sub("", limpo)
        for dest in link_re.findall(limpo):
            if dest.startswith(("http://", "https://", "#", "<")):
                continue
            caminho = dest.split("#", 1)[0]
            if not caminho:
                continue
            alvo = (arq.parent / caminho).resolve()
            if not alvo.exists():
                quebrados.append(f"{arq.relative_to(skill_dir)} -> {dest}")
    return quebrados

conteudos_reais = {arq: arq.read_text(encoding="utf-8") for arq in arquivos}
quebrados = verificar_links(conteudos_reais)
if quebrados:
    print(f"FAIL links relativos quebrados: {quebrados}")
    sys.exit(1)

# Controle negativo M2: alterar destino de link com crases no rótulo em pacote-revisao.md deve falhar
pacote_rev = skill_dir / "assets/pacote-revisao.md"
assert "[`contrato-comportamento.md`](contrato-comportamento.md)" in conteudos_reais[pacote_rev]
conteudos_neg = dict(conteudos_reais)
conteudos_neg[pacote_rev] = conteudos_neg[pacote_rev].replace(
    "[`contrato-comportamento.md`](contrato-comportamento.md)",
    "[`contrato-comportamento.md`](ausente.md)",
    1,
)
quebrados_neg = verificar_links(conteudos_neg)
if "assets/pacote-revisao.md -> ausente.md" not in quebrados_neg:
    print(f"FAIL controle negativo M2 nao detectou link quebrado com crases no rotulo: {quebrados_neg}")
    sys.exit(1)

# Uniformidade M1: US simples em contrato-comportamento.md e pacote-implementacao.md
pacote_impl = (skill_dir / "assets/pacote-implementacao.md").read_text(encoding="utf-8")
if "regra crítica com múltiplos caminhos" not in pacote_impl:
    print("FAIL M1: pacote-implementacao.md nao alinha excecao de regra critica com multiplos caminhos em US simples")
    sys.exit(1)

print("ok   estrutura do modelo, M1 alinhado, links internos íntegros e controle negativo M2 detecta quebra")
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

# 3. Recorrência intercalada A/B/A/B/A + troca de modelo + preservação de PR aprovada no mesmo SHA (stub local de orq)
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
    ok "recorrência intercalada A/B/A/B/A com troca de modelo escala A na 3ª e gera pendência única (fixture orq)"
  else
    fail "pendência gerada não registrou todos os modelos da sequência intercalada"
  fi
else
  fail "sequência intercalada A/B/A/B/A não retornou decisões esperadas"
fi

ap=$("$REGISTRAR" --aprovar-pr --us orq/144 --rodada 7 --pr "$PR_144" --sha a1b2c3d4e5f6789 --modelo gpt-6.3-astra)
if [ "$(jq -r '.sinal' <<<"$ap")" = "pr_aprovada" ]; then
  rc_same=0
  out_same=$("$REGISTRAR" --us orq/144 --rodada 8 --pr "$PR_144" --classe esforco_omitido --severidade serio --variante "tentativa apos troca de modelo" --sha a1b2c3d4e5f6789 --modelo claude-opus-5-5) || rc_same=$?
  if [ "$rc_same" -eq 3 ] && [ "$(jq -r '.sinal' <<<"$out_same")" = "pr_ja_aprovada_mesmo_sha" ]; then
    ok "PR aprovada com SHA inalterado recusa reabertura inclusive após troca de modelo (fixture orq)"
  else
    fail "PR aprovada no mesmo SHA deveria recusar (rc=$rc_same out=$out_same)"
  fi
else
  fail "--aprovar-pr não retornou pr_aprovada: $ap"
fi

out_new_sha=$("$REGISTRAR" --us orq/144 --rodada 9 --pr "$PR_144" --classe nova_classe --severidade menor --variante "novo sha" --sha f0e1d2c3b4a5968 --modelo claude-opus-5-5)
if [ "$(jq -r '.sinal' <<<"$out_new_sha")" = "corrigir_caso" ]; then
  ok "novo SHA na mesma PR volta a aceitar avaliação normalmente (fixture orq)"
else
  fail "novo SHA deveria ser aceito: $out_new_sha"
fi

# 4. Simulação reproduzível (fixture JSON alinhada a orq/internal/central) cobrindo caminhos distintos + controles negativos S2
python3 - "$TMP/sim144" <<'PY' || falhas=$((falhas + 1))
import copy
import json
import sys
from pathlib import Path

base_dir = Path(sys.argv[1])
base_dir.mkdir(parents=True, exist_ok=True)


class FixtureCentral144:
    """Simulação em JSON alinhada a despacho.go/reserva.go (não substitui PostgreSQL nem a Central real)."""

    def __init__(self, path: Path):
        self.path = path
        self.tick = 100

    def carregar(self):
        if not self.path.exists():
            return None
        return json.loads(self.path.read_text(encoding="utf-8"))

    def salvar(self, st):
        self.path.write_text(json.dumps(st), encoding="utf-8")

    def inicializar_apos_r1_liberada(self):
        st = {
            "ciclo": 1,
            "us": {
                "status": "exec",
                "rodada": 1,
                "modelo_executor": "gemini-4-neon-medium",
                "esforco_executor": "medium",
                "modelo_revisor": "gpt-6.3-astra-medium",
                "esforco_revisor": "medium",
                "modelo": "gpt-6.3-astra-medium",
                "esforco": "medium",
            },
            "reservas": {
                "1": {"id": 1, "geracao": 1, "ativa": False, "pane": "w1:p31", "papel": "revisao", "renovada_em": 10, "vence_em": 20},
                "2": {"id": 2, "geracao": 2, "ativa": True, "pane": None, "papel": "revisao", "renovada_em": 30, "vence_em": 40},
            },
            "despacho_controle": {},
            "revisao_rodada": {
                "1:1": {"reserva_id": 1, "geracao": 1, "modelo": "gpt-6.3-astra-medium", "esforco": "medium", "resultado": "devolvida"}
            },
            "diario": [],
            "metricas_por_modelo": {
                "gpt-6.3-astra-medium|medium": 1,
            },
        }
        self.salvar(st)

    def registrar_revisao(self, *, rodada, reserva_id, geracao, modelo, esforco, resultado="aprovada"):
        st = self.carregar()
        st["revisao_rodada"][f"{st['ciclo']}:{rodada}"] = {
            "reserva_id": reserva_id,
            "geracao": geracao,
            "modelo": modelo,
            "esforco": esforco,
            "resultado": resultado,
        }
        chave = f"{modelo}|{esforco or ''}"
        st["metricas_por_modelo"][chave] = st["metricas_por_modelo"].get(chave, 0) + 1
        self.salvar(st)

    def _resolver_identidade(self, st, *, papel, rodada, reserva_id, geracao, mod_decl, esf_decl):
        # Ordem de resolverIdentidadeTentativaTx (despacho.go:1999-2036)
        mod, esf = mod_decl, esf_decl
        if papel == "revisao" and rodada >= 1:
            dec = st["revisao_rodada"].get(f"{st['ciclo']}:{rodada}")
            if dec and dec["reserva_id"] == reserva_id and dec["geracao"] == geracao:
                if mod is None:
                    mod = dec["modelo"]
                if esf is None:
                    esf = dec["esforco"]
        dc = st["despacho_controle"].get(str(reserva_id))
        if dc and not dc["divergencia"]:
            if mod is None:
                mod = dc["modelo_observado"]
            if esf is None:
                esf = dc["esforco_observado"]
        return mod, esf

    def executar_renovar_reserva(
        self,
        *,
        reserva_id,
        geracao,
        pane,
        status_us=None,
        papel=None,
        rodada=None,
        contrato=None,
        observado=None,
    ):
        st = self.carregar()
        if st is None:
            return {"classificacao": "nao_alcancou_etapa_alvo", "caminho": "orq reserva renovar --status", "motivo": "armazenamento_ausente"}

        res = st["reservas"].get(str(reserva_id))
        if not res or not res["ativa"] or res["geracao"] != geracao:
            return {"classificacao": "recusa_escopo", "caminho": "orq reserva renovar --status", "motivo": "reserva_invalida"}

        # Recusa de escopo sem efeitos (reserva.go:1225-1230)
        if contrato is not None:
            if papel and contrato["papel"] != papel:
                return {"classificacao": "recusa_escopo", "caminho": "orq reserva renovar --status", "motivo": "contrato_divergente"}
            if rodada and contrato["rodada"] != rodada:
                return {"classificacao": "recusa_escopo", "caminho": "orq reserva renovar --status", "motivo": "contrato_divergente"}

            obs = observado or {}
            divergente = False
            motivo = ""
            if obs.get("modelo") != contrato["modelo"]:
                divergente = True
                motivo = "modelo_divergente"
            elif contrato.get("esforco"):
                if not obs.get("esforco"):
                    divergente = True
                    motivo = "esforco_ausente"
                elif obs.get("esforco") != contrato["esforco"]:
                    divergente = True
                    motivo = "esforco_divergente"

            # Conferência persiste em despacho_controle e grava evento (despacho.go:750-810, reserva.go:1235-1243)
            st["despacho_controle"][str(reserva_id)] = {
                "reserva_id": reserva_id,
                "geracao": geracao,
                "papel": contrato["papel"],
                "rodada": contrato["rodada"],
                "divergencia": divergente,
                "resolvido_em": None,
                "pane_observado": pane,
                "modelo_observado": obs.get("modelo"),
                "esforco_observado": obs.get("esforco") or None,
                "motivo": motivo,
            }
            if divergente:
                st["diario"].append({"tipo": "us.despacho_divergencia", "reserva_id": reserva_id, "geracao": geracao, "motivo": motivo})
                self.salvar(st)
                return {"classificacao": "divergencia_persistida", "caminho": "orq reserva renovar --status", "motivo": "divergencia_modelo"}
            else:
                # Conferência positiva resolve divergências abertas do mesmo papel (despacho.go:783-792)
                for dc in st["despacho_controle"].values():
                    if dc["papel"] == contrato["papel"] and dc["divergencia"] and dc["resolvido_em"] is None:
                        dc["resolvido_em"] = self.tick
                st["diario"].append({"tipo": "us.despacho_conferido", "reserva_id": reserva_id, "geracao": geracao})

        # Bloqueio por divergência aberta antes de transitar status (reserva.go:1254)
        if status_us is not None:
            for dc in st["despacho_controle"].values():
                if dc["divergencia"] and dc["resolvido_em"] is None:
                    return {"classificacao": "bloqueado_divergencia", "caminho": "orq reserva renovar --status", "motivo": "divergencia_aberta"}

            mod, esf = self._resolver_identidade(
                st,
                papel=papel or res["papel"],
                rodada=rodada or st["us"]["rodada"],
                reserva_id=reserva_id,
                geracao=geracao,
                mod_decl=(observado or {}).get("modelo"),
                esf_decl=(observado or {}).get("esforco") or None,
            )
            st["us"]["status"] = status_us
            if rodada:
                st["us"]["rodada"] = rodada
            st["us"]["modelo_revisor"] = mod
            st["us"]["esforco_revisor"] = esf
            st["us"]["modelo"] = mod
            st["us"]["esforco"] = esf
            st["diario"].append({"tipo": "us.status", "caminho": "orq reserva renovar --status", "reserva_id": reserva_id, "geracao": geracao, "modelo": mod, "esforco": esf})

        self.tick += 1
        res["pane"] = pane
        res["renovada_em"] = self.tick
        res["vence_em"] = self.tick + 300
        st["diario"].append({"tipo": "reserva.renovar", "reserva_id": reserva_id, "geracao": geracao, "vence_em": res["vence_em"]})
        self.salvar(st)
        return {"classificacao": "sucesso", "caminho": "orq reserva renovar --status"}

    def executar_us_status(
        self,
        *,
        status,
        rodada,
        reserva_id,
        geracao,
        pane,
        papel="revisao",
        modelo=None,
        esforco=None,
    ):
        st = self.carregar()
        if st is None:
            return {"classificacao": "nao_alcancou_etapa_alvo", "caminho": "orq us status", "motivo": "armazenamento_ausente"}

        res = st["reservas"].get(str(reserva_id))
        dc = st["despacho_controle"].get(str(reserva_id))
        # Recusa de escopo antes de mutar (despacho.go:2038+)
        if not res or res["geracao"] != geracao or not dc or dc["rodada"] != rodada or dc["papel"] != papel:
            return {"classificacao": "recusa_escopo", "caminho": "orq us status", "motivo": "escopo_divergente"}
        if dc["divergencia"] and dc["resolvido_em"] is None:
            return {"classificacao": "bloqueado_divergencia", "caminho": "orq us status", "motivo": "divergencia_aberta"}

        mod, esf = self._resolver_identidade(
            st,
            papel=papel,
            rodada=rodada,
            reserva_id=reserva_id,
            geracao=geracao,
            mod_decl=modelo,
            esf_decl=esforco,
        )
        st["us"]["status"] = status
        st["us"]["rodada"] = rodada
        st["us"]["modelo_revisor"] = mod
        st["us"]["esforco_revisor"] = esf
        st["us"]["modelo"] = mod
        st["us"]["esforco"] = esf
        st["diario"].append({"tipo": "us.status", "caminho": "orq us status", "reserva_id": reserva_id, "geracao": geracao, "pane": pane, "modelo": mod, "esforco": esf})
        self.salvar(st)
        return {"classificacao": "sucesso", "caminho": "orq us status"}


def executar_bateria(caminhos_ativos):
    """Executa cenários independentes por caminho e retorna cobertura observada."""
    cobertura = set()

    # 1. Caso nao_alcancou_etapa_alvo (armazenamento ausente) nos dois caminhos
    fx_vazio = FixtureCentral144(base_dir / "ausente.json")
    if "orq reserva renovar --status" in caminhos_ativos:
        assert fx_vazio.executar_renovar_reserva(reserva_id=2, geracao=2, pane="w1:p32", status_us="rev")["classificacao"] == "nao_alcancou_etapa_alvo"
    if "orq us status" in caminhos_ativos:
        assert fx_vazio.executar_us_status(status="rev", rodada=2, reserva_id=2, geracao=2, pane="w1:p32")["classificacao"] == "nao_alcancou_etapa_alvo"

    # 2. Caminho `orq reserva renovar --status` (S1 + S2 + omissão inválida/válida + recusa escopo + repetição + reinício JSON)
    if "orq reserva renovar --status" in caminhos_ativos:
        p_ren = base_dir / "renovar.json"
        p_ren.unlink(missing_ok=True)
        fx = FixtureCentral144(p_ren)
        fx.inicializar_apos_r1_liberada()
        c2_sem_esf = {"papel": "revisao", "rodada": 2, "modelo": "gpt-6.3-astra-high", "esforco": ""}
        c2_com_esf = {"papel": "revisao", "rodada": 2, "modelo": "gpt-6.3-astra-high", "esforco": "medium"}

        # Recusa de escopo sem efeitos (contrato_divergente)
        antes_esc = copy.deepcopy(fx.carregar())
        r_esc = fx.executar_renovar_reserva(reserva_id=2, geracao=2, pane="w1:p31", status_us="rev", papel="implementacao", rodada=2, contrato=c2_sem_esf, observado={"modelo": "gpt-6.3-astra-high"})
        assert r_esc["classificacao"] == "recusa_escopo"
        assert fx.carregar() == antes_esc

        # Omissão inválida (contrato exige medium, observado omite) -> divergencia_modelo persistida + us.despacho_divergencia
        antes_div = copy.deepcopy(fx.carregar())
        r_div = fx.executar_renovar_reserva(reserva_id=2, geracao=2, pane="w1:p31", status_us="rev", papel="revisao", rodada=2, contrato=c2_com_esf, observado={"modelo": "gpt-6.3-astra-high"})
        assert r_div["classificacao"] == "divergencia_persistida"
        pos_div = fx.carregar()
        assert pos_div["despacho_controle"]["2"]["divergencia"] is True
        assert pos_div["diario"][-1]["tipo"] == "us.despacho_divergencia"
        assert pos_div["us"] == antes_div["us"] and pos_div["revisao_rodada"] == antes_div["revisao_rodada"]

        # Troca de produtor reutilizando w1:p31 com contrato sem esforço (reconferência positiva resolve divergência e NÃO herda medium de R1)
        r_troca = fx.executar_renovar_reserva(reserva_id=2, geracao=2, pane="w1:p31", status_us="rev", papel="revisao", rodada=2, contrato=c2_sem_esf, observado={"modelo": "gpt-6.3-astra-high"})
        assert r_troca["classificacao"] == "sucesso"
        st_troca = fx.carregar()
        assert st_troca["us"]["modelo_revisor"] == "gpt-6.3-astra-high"
        assert st_troca["us"]["esforco_revisor"] is None
        assert st_troca["us"]["modelo_executor"] == "gemini-4-neon-medium"

        # Mesmo produtor (2,2) grava decisão com high -> renovar --status omitindo esforço preserva high
        fx.registrar_revisao(rodada=2, reserva_id=2, geracao=2, modelo="gpt-6.3-astra-high", esforco="high")
        r_pres = fx.executar_renovar_reserva(reserva_id=2, geracao=2, pane="w1:p31", status_us="rev", papel="revisao", rodada=2, contrato=c2_sem_esf, observado={"modelo": "gpt-6.3-astra-high"})
        assert r_pres["classificacao"] == "sucesso"
        st_pres = fx.carregar()
        assert st_pres["us"]["esforco_revisor"] == "high" and st_pres["us"]["esforco"] == "high"

        # Repetição de renovar --status: emite us.status + reserva.renovar e atualiza vence_em, mantendo autoria/esforco/revisao_rodada/métricas intactos
        antes_rep = copy.deepcopy(fx.carregar())
        vence_antes = antes_rep["reservas"]["2"]["vence_em"]
        r_rep = fx.executar_renovar_reserva(reserva_id=2, geracao=2, pane="w1:p31", status_us="rev", papel="revisao", rodada=2)
        assert r_rep["classificacao"] == "sucesso"
        pos_rep = fx.carregar()
        assert pos_rep["reservas"]["2"]["vence_em"] > vence_antes
        novos_tipos = [e["tipo"] for e in pos_rep["diario"][len(antes_rep["diario"]):]]
        assert novos_tipos == ["us.status", "reserva.renovar"], novos_tipos
        assert pos_rep["us"] == antes_rep["us"]
        assert pos_rep["revisao_rodada"] == antes_rep["revisao_rodada"]
        assert pos_rep["metricas_por_modelo"] == antes_rep["metricas_por_modelo"]

        # Reinício (nova instância relendo JSON do disco) executa renovar --status novamente preservando invariantes
        fx_pos = FixtureCentral144(p_ren)
        r_rein = fx_pos.executar_renovar_reserva(reserva_id=2, geracao=2, pane="w1:p31", status_us="rev", papel="revisao", rodada=2)
        assert r_rein["classificacao"] == "sucesso"
        assert fx_pos.carregar()["us"]["esforco_revisor"] == "high"
        cobertura.add("orq reserva renovar --status")

    # 3. Caminho `orq us status` identificado (--reserva --geracao): troca no mesmo pane, esforço omitido, recusa de escopo + válida, repetição e reinício JSON
    if "orq us status" in caminhos_ativos:
        p_st = base_dir / "status.json"
        p_st.unlink(missing_ok=True)
        fx = FixtureCentral144(p_st)
        fx.inicializar_apos_r1_liberada()
        c2_sem_esf = {"papel": "revisao", "rodada": 2, "modelo": "gpt-6.3-astra-high", "esforco": ""}
        # Confere reserva (2,2) sem --status (preparo para us status identificado)
        assert fx.executar_renovar_reserva(reserva_id=2, geracao=2, pane="w1:p31", contrato=c2_sem_esf, observado={"modelo": "gpt-6.3-astra-high"})["classificacao"] == "sucesso"

        # Recusa de escopo em `orq us status` (rodada divergente) -> zero efeitos
        antes_esc = copy.deepcopy(fx.carregar())
        r_esc = fx.executar_us_status(status="rev", rodada=99, reserva_id=2, geracao=2, pane="w1:p31")
        assert r_esc["classificacao"] == "recusa_escopo"
        assert fx.carregar() == antes_esc

        # Troca de produtor no mesmo pane w1:p31 via `orq us status --reserva 2 --geracao 2` omitindo esforço -> NÃO herda medium de (1,1)
        vence_antes = fx.carregar()["reservas"]["2"]["vence_em"]
        r_troca = fx.executar_us_status(status="rev", rodada=2, reserva_id=2, geracao=2, pane="w1:p31")
        assert r_troca["classificacao"] == "sucesso"
        st_troca = fx.carregar()
        assert st_troca["us"]["modelo_revisor"] == "gpt-6.3-astra-high"
        assert st_troca["us"]["esforco_revisor"] is None
        assert st_troca["us"]["modelo_executor"] == "gemini-4-neon-medium"
        assert st_troca["reservas"]["2"]["vence_em"] == vence_antes
        assert st_troca["diario"][-1]["tipo"] == "us.status"

        # Mesmo produtor (2,2) com decisão high -> `orq us status` omitindo esforço preserva high
        fx.registrar_revisao(rodada=2, reserva_id=2, geracao=2, modelo="gpt-6.3-astra-high", esforco="high")
        r_pres = fx.executar_us_status(status="rev", rodada=2, reserva_id=2, geracao=2, pane="w1:p31")
        assert r_pres["classificacao"] == "sucesso"
        assert fx.carregar()["us"]["esforco_revisor"] == "high"

        # Repetição em `orq us status` preserva autoria, esforço, revisao_rodada, métricas e reserva.vence_em
        antes_rep = copy.deepcopy(fx.carregar())
        r_rep = fx.executar_us_status(status="rev", rodada=2, reserva_id=2, geracao=2, pane="w1:p31")
        assert r_rep["classificacao"] == "sucesso"
        pos_rep = fx.carregar()
        assert pos_rep["us"] == antes_rep["us"]
        assert pos_rep["revisao_rodada"] == antes_rep["revisao_rodada"]
        assert pos_rep["metricas_por_modelo"] == antes_rep["metricas_por_modelo"]
        assert pos_rep["reservas"]["2"]["vence_em"] == antes_rep["reservas"]["2"]["vence_em"]

        # Reinício (nova instância relendo JSON do disco) executa `orq us status` novamente preservando invariantes
        fx_pos = FixtureCentral144(p_st)
        r_rein = fx_pos.executar_us_status(status="rev", rodada=2, reserva_id=2, geracao=2, pane="w1:p31")
        assert r_rein["classificacao"] == "sucesso"
        assert fx_pos.carregar()["us"]["esforco_revisor"] == "high"
        cobertura.add("orq us status")

    return cobertura


def validar_cobertura_obrigatoria(cobertura):
    esperados = {"orq us status", "orq reserva renovar --status"}
    faltando = sorted(esperados - cobertura)
    return (len(faltando) == 0), faltando


# Controle positivo: ambos os caminhos exercitados
cob_completa = executar_bateria({"orq us status", "orq reserva renovar --status"})
ok_comp, falt_comp = validar_cobertura_obrigatoria(cob_completa)
assert ok_comp, f"cobertura completa falhou: {falt_comp}"

# Controle negativo S2-A: remover `orq reserva renovar --status` DEVE falhar
cob_sem_renovar = executar_bateria({"orq us status"})
ok_sr, falt_sr = validar_cobertura_obrigatoria(cob_sem_renovar)
assert not ok_sr and falt_sr == ["orq reserva renovar --status"], f"controle negativo sem renovar nao falhou: {falt_sr}"

# Controle negativo S2-B: remover `orq us status` DEVE falhar
cob_sem_status = executar_bateria({"orq reserva renovar --status"})
ok_ss, falt_ss = validar_cobertura_obrigatoria(cob_sem_status)
assert not ok_ss and falt_ss == ["orq us status"], f"controle negativo sem status nao falhou: {falt_ss}"

print("ok   simulação JSON #144 cobriu ambos caminhos distintos (reserva/geração, divergência persistida, repetição e releitura) e controles negativos S2 falham quando falta qualquer caminho")
PY

if [ "$falhas" -gt 0 ]; then
  echo "FALHOU: $falhas caso(s)"
  exit 1
fi
echo "OK: todos os cenários da US #154 passaram"
