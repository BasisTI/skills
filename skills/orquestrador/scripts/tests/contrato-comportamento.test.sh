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
    "contrato_divergente",
    "divergencia=FALSE",
    "resolvido_em=NULL",
    "us.despacho_divergencia",
    "reserva.renovar",
    "despacho.go:693-722,759-792,937-955",
    "store.go:188-217",
    "us.go:511-539",
    "despacho_test.go:292-301",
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

if args[:1] == ["version"]:
    print(json.dumps({"versao": "2026.12.26", "api": 25, "api_min": 18}))
    sys.exit(0)

if args[:2] == ["pend", "avisos-entrega"]:
    print("[]")
    sys.exit(0)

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
    natureza = get_flag("--natureza", "decisao_humana")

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
    estagio = ""
    if n == 2:
        acao = "corrigir_classe_com_matriz"
    elif n >= 3:
        if natureza == "tecnica":
            acao = "redesenhar_tecnico"
            estagio = "redesenho_tecnico"
        else:
            acao = "interromper_e_decidir"
            estagio = "aguardando_decisao"

    print(json.dumps({
        "achado": {"rodada": rodada, "ciclo": 1, "pr_url": pr, "classe_causa": classe},
        "avaliacao": {
            "natureza": natureza,
            "estagio": estagio,
            "pr_url": pr,
            "ocorrencias_rodadas": n,
            "acao": acao,
            "variantes_anteriores": vars_list,
            "modelos_envolvidos": mods,
            "decisao_unica": {"sequencia": 1, "escalada_codigo": f"esc-orq-144-c1-{classe}-e1"},
        },
    }))
    sys.exit(0)

sys.exit(1)
EOF
chmod +x "$FAKEBIN/orq"
export PATH="$FAKEBIN:$PATH"

PR_144="https://github.com/BasisTI/orq/pull/77"

o1=$("$REGISTRAR" --us orq/144 --rodada 1 --pr "$PR_144" --classe esforco_omitido --severidade bloqueante --variante "status sem esforco" --justificativa "esforço omitido em status" --modelo gemini-4-neon-medium --pendencias-dir "$PEND_DIR")
o2=$("$REGISTRAR" --us orq/144 --rodada 2 --pr "$PR_144" --classe diario_duplicado --severidade serio --variante "repeticao duplica diario" --justificativa "diário duplicado em replay" --modelo gpt-6.3-astra --pendencias-dir "$PEND_DIR")
o3=$("$REGISTRAR" --us orq/144 --rodada 3 --pr "$PR_144" --classe esforco_omitido --severidade bloqueante --variante "renovacao herda esforco" --justificativa "esforço herdado indevidamente" --modelo claude-opus-5-5 --regressao --pendencias-dir "$PEND_DIR")
o4=$("$REGISTRAR" --us orq/144 --rodada 4 --pr "$PR_144" --classe diario_duplicado --severidade serio --variante "recusa grava diario" --justificativa "recusa grava evento indevido" --modelo gemini-4-neon-medium --pendencias-dir "$PEND_DIR")
o5=$("$REGISTRAR" --us orq/144 --rodada 5 --pr "$PR_144" --classe esforco_omitido --severidade bloqueante --variante "reinicio perde esforco" --justificativa "reinício perde esforço" --modelo gpt-6.3-astra --pendencias-dir "$PEND_DIR")
o6=$("$REGISTRAR" --us orq/144 --rodada 6 --pr "$PR_144" --classe esforco_omitido --severidade bloqueante --variante "repeticao na mesma escalada" --justificativa "repetição na mesma escalada" --modelo claude-opus-5-5 --pendencias-dir "$PEND_DIR")

if [ "$(jq -r '.sinal' <<<"$o1")" = "corrigir_caso" ] \
  && [ "$(jq -r '.sinal' <<<"$o2")" = "corrigir_caso" ] \
  && [ "$(jq -r '.sinal' <<<"$o3")" = "corrigir_classe_com_matriz" ] \
  && [ "$(jq -r '.sinal' <<<"$o4")" = "corrigir_classe_com_matriz" ] \
  && [ "$(jq -r '.sinal' <<<"$o5")" = "redesenhar_tecnico" ] \
  && [ "$(jq -r '.natureza' <<<"$o5")" = "tecnica" ] \
  && [ "$(ls -A "$PEND_DIR" | wc -l)" -eq 0 ]; then
  mods_o5=$(jq -r '.resultado.avaliacao.modelos_envolvidos | join(",")' <<<"$o5")
  if [[ "$mods_o5" == *"claude-opus-5-5"* ]] && [[ "$mods_o5" == *"gemini-4-neon-medium"* ]] && [[ "$mods_o5" == *"gpt-6.3-astra"* ]]; then
    ok "recorrência intercalada A/B/A/B/A com troca de modelo escala A na 3ª técnica para redesenhar_tecnico com zero pendências humanas (fixture orq)"
  else
    fail "avaliação da 3ª ocorrência não registrou todos os modelos da sequência intercalada: $mods_o5"
  fi
else
  fail "sequência intercalada A/B/A/B/A não retornou decisões esperadas: $o5"
fi

ap=$("$REGISTRAR" --aprovar-pr --us orq/144 --rodada 7 --pr "$PR_144" --sha a1b2c3d4e5f6789 --modelo gpt-6.3-astra)
if [ "$(jq -r '.sinal' <<<"$ap")" = "pr_aprovada" ]; then
  rc_same=0
  out_same=$("$REGISTRAR" --us orq/144 --rodada 8 --pr "$PR_144" --classe esforco_omitido --severidade serio --variante "tentativa apos troca de modelo" --justificativa "reabertura no mesmo sha" --sha a1b2c3d4e5f6789 --modelo claude-opus-5-5) || rc_same=$?
  if [ "$rc_same" -eq 3 ] && [ "$(jq -r '.sinal' <<<"$out_same")" = "pr_ja_aprovada_mesmo_sha" ]; then
    ok "PR aprovada com SHA inalterado recusa reabertura inclusive após troca de modelo (fixture orq)"
  else
    fail "PR aprovada no mesmo SHA deveria recusar (rc=$rc_same out=$out_same)"
  fi
else
  fail "--aprovar-pr não retornou pr_aprovada: $ap"
fi

out_new_sha=$("$REGISTRAR" --us orq/144 --rodada 9 --pr "$PR_144" --classe nova_classe --severidade menor --variante "novo sha" --justificativa "nova avaliação em sha distinto" --sha f0e1d2c3b4a5968 --modelo claude-opus-5-5)
if [ "$(jq -r '.sinal' <<<"$out_new_sha")" = "corrigir_caso" ]; then
  ok "novo SHA na mesma PR volta a aceitar avaliação normalmente (fixture orq)"
else
  fail "novo SHA deveria ser aceito: $out_new_sha"
fi

# 4. Fixtures pequenas ancoradas nos testes Go reais (despacho.go, reserva.go, us.go, despacho_test.go, despacho_r17_test.go) + controles negativos S1/S2/M1
python3 - "$TMP/sim144" <<'PY' || falhas=$((falhas + 1))
import copy
import json
import sys
from pathlib import Path

base_dir = Path(sys.argv[1])
base_dir.mkdir(parents=True, exist_ok=True)


class FixtureCentral144:
    """Fixture JSON enxuta alinhada aos contratos Go do consumidor (não substitui PostgreSQL nem a Central real)."""

    def __init__(self, path: Path):
        self.path = path

    def carregar(self):
        if not self.path.exists():
            return None
        return json.loads(self.path.read_text(encoding="utf-8"))

    def salvar(self, st):
        self.path.write_text(json.dumps(st), encoding="utf-8")

    def inicializar_apos_r1_liberada(self):
        st = {
            "clock": 100,
            "us_ref": "orq/144",
            "ciclo": 1,
            "us": {
                "status": "exec",
                "rodada": 1,
                "pane": "w1:p31",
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
            "metricas_por_modelo": {"gpt-6.3-astra-medium|medium": 1},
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
        # resolverIdentidadeTentativaTx (despacho.go:1999-2036)
        mod, esf = mod_decl, esf_decl
        if papel == "revisao" and rodada >= 1:
            dec = st["revisao_rodada"].get(f"{st['ciclo']}:{rodada}")
            if dec and dec["reserva_id"] == reserva_id and dec["geracao"] == geracao:
                mod = dec["modelo"] if mod is None else mod
                esf = dec["esforco"] if esf is None else esf
        dc = st["despacho_controle"].get(str(reserva_id))
        if dc and not dc["divergencia"]:
            mod = dc["modelo_observado"] if mod is None else mod
            esf = dc["esforco_observado"] if esf is None else esf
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

        if contrato is not None:
            # Escopo da renovação vs contrato (reserva.go:1225-1230)
            if (papel and contrato["papel"] != papel) or (rodada and contrato["rodada"] != rodada):
                return {"classificacao": "recusa_escopo", "caminho": "orq reserva renovar --status", "motivo": "contrato_divergente"}

            # Contrato vinculado é imutável na mesma reserva (despacho.go:693-722, despacho_test.go:292-301)
            existente = st["despacho_controle"].get(str(reserva_id))
            if existente is not None:
                mesmo = (
                    existente["papel"] == contrato["papel"]
                    and existente["rodada"] == contrato["rodada"]
                    and existente["esperado_modelo"] == contrato["modelo"]
                    and existente["esperado_esforco"] == (contrato.get("esforco") or "")
                )
                if not mesmo:
                    return {"classificacao": "recusa_contrato_imutavel", "caminho": "orq reserva renovar --status", "motivo": "contrato_divergente"}

            obs = observado or {}
            divergente = False
            motivo = ""
            if obs.get("modelo") != contrato["modelo"]:
                divergente, motivo = True, "modelo_divergente"
            elif contrato.get("esforco"):
                if not obs.get("esforco"):
                    divergente, motivo = True, "esforco_ausente"
                elif obs.get("esforco") != contrato["esforco"]:
                    divergente, motivo = True, "esforco_divergente"

            # Persiste contrato esperado + resultado da conferência (despacho.go:750-810, reserva.go:1235-1243)
            st["despacho_controle"][str(reserva_id)] = {
                "us": st["us_ref"],
                "reserva_id": reserva_id,
                "geracao": geracao,
                "papel": contrato["papel"],
                "rodada": contrato["rodada"],
                "esperado_modelo": contrato["modelo"],
                "esperado_esforco": contrato.get("esforco") or "",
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

            # Resolução por escopo (projeto, ref, onda_id, ciclo, papel) (despacho.go:783-792)
            st["clock"] += 1
            for dc in st["despacho_controle"].values():
                if (
                    dc["reserva_id"] != reserva_id
                    and dc["us"] == st["us_ref"]
                    and dc["papel"] == contrato["papel"]
                    and dc["divergencia"]
                    and dc["resolvido_em"] is None
                ):
                    dc["resolvido_em"] = st["clock"]
            st["diario"].append({"tipo": "us.despacho_conferido", "reserva_id": reserva_id, "geracao": geracao})

        if status_us is not None:
            # Bloqueio por US inteira: qualquer divergência aberta na mesma US bloqueia e reverte a transação (despacho.go:937-955, store.go:188-217)
            for dc in st["despacho_controle"].values():
                if dc["us"] == st["us_ref"] and dc["divergencia"] and dc["resolvido_em"] is None:
                    return {"classificacao": "bloqueado_divergencia", "caminho": "orq reserva renovar --status", "motivo": "divergencia_modelo"}

            mod, esf = self._resolver_identidade(
                st,
                papel=papel or res["papel"],
                rodada=rodada or st["us"]["rodada"],
                reserva_id=reserva_id,
                geracao=geracao,
                mod_decl=(observado or {}).get("modelo"),
                esf_decl=(observado or {}).get("esforco") or None,
            )
            st["us"].update({
                "status": status_us,
                "rodada": rodada or st["us"]["rodada"],
                "pane": pane,
                "modelo_revisor": mod,
                "esforco_revisor": esf,
                "modelo": mod,
                "esforco": esf,
            })
            st["diario"].append({"tipo": "us.status", "caminho": "orq reserva renovar --status", "reserva_id": reserva_id, "geracao": geracao, "modelo": mod, "esforco": esf})

        # Relógio monotônico persistido no JSON (não reinicia após releitura)
        st["clock"] += 1
        res["pane"] = pane
        res["renovada_em"] = st["clock"]
        res["vence_em"] = st["clock"] + 300
        st["diario"].append({"tipo": "reserva.renovar", "reserva_id": reserva_id, "geracao": geracao, "vence_em": res["vence_em"]})
        self.salvar(st)
        return {"classificacao": "sucesso", "caminho": "orq reserva renovar --status"}

    def executar_us_status(self, *, status, rodada, reserva_id, geracao, pane, papel="revisao", modelo=None, esforco=None):
        st = self.carregar()
        if st is None:
            return {"classificacao": "nao_alcancou_etapa_alvo", "caminho": "orq us status", "motivo": "armazenamento_ausente"}

        res = st["reservas"].get(str(reserva_id))
        dc = st["despacho_controle"].get(str(reserva_id))
        if not res or res["geracao"] != geracao or not dc or dc["rodada"] != rodada or dc["papel"] != papel:
            return {"classificacao": "recusa_escopo", "caminho": "orq us status", "motivo": "escopo_divergente"}
        for outro in st["despacho_controle"].values():
            if outro["us"] == st["us_ref"] and outro["divergencia"] and outro["resolvido_em"] is None:
                return {"classificacao": "bloqueado_divergencia", "caminho": "orq us status", "motivo": "divergencia_modelo"}

        mod, esf = self._resolver_identidade(
            st, papel=papel, rodada=rodada, reserva_id=reserva_id, geracao=geracao, mod_decl=modelo, esf_decl=esforco
        )
        novo_us = dict(st["us"])
        novo_us.update({
            "status": status,
            "rodada": rodada,
            "pane": pane,
            "modelo_revisor": mod,
            "esforco_revisor": esf,
            "modelo": mod,
            "esforco": esf,
        })
        # Sem mudança efetiva -> inerte, sem novo evento no diário (us.go:511-539, despacho_r17_test.go:213-218)
        if novo_us == st["us"]:
            return {"classificacao": "sucesso", "caminho": "orq us status", "alterada": False}

        st["us"] = novo_us
        st["diario"].append({"tipo": "us.status", "caminho": "orq us status", "reserva_id": reserva_id, "geracao": geracao, "pane": pane, "modelo": mod, "esforco": esf})
        self.salvar(st)
        return {"classificacao": "sucesso", "caminho": "orq us status", "alterada": True}


def executar_bateria(caminhos_ativos):
    """Executa fixtures pequenas e independentes por cenário/caminho e retorna cobertura observada."""
    cobertura = set()

    # Caso 0: nao_alcancou_etapa_alvo nos dois caminhos
    fx_vazio = FixtureCentral144(base_dir / "ausente.json")
    if "orq reserva renovar --status" in caminhos_ativos:
        assert fx_vazio.executar_renovar_reserva(reserva_id=2, geracao=2, pane="w1:p32", status_us="rev")["classificacao"] == "nao_alcancou_etapa_alvo"
    if "orq us status" in caminhos_ativos:
        assert fx_vazio.executar_us_status(status="rev", rodada=2, reserva_id=2, geracao=2, pane="w1:p32")["classificacao"] == "nao_alcancou_etapa_alvo"

    # Caminho 1: `orq reserva renovar --status`
    if "orq reserva renovar --status" in caminhos_ativos:
        # Fixture 1A: recusa de escopo + contrato imutável + separação entre alcance da resolução (papel) e bloqueio (US inteira)
        p_rec = base_dir / "renovar-reconferencia.json"
        p_rec.unlink(missing_ok=True)
        fx_rec = FixtureCentral144(p_rec)
        fx_rec.inicializar_apos_r1_liberada()
        # Semeia três registros divergentes adicionais:
        # - reserva 10: mesma US (orq/144), mesmo papel (revisao) -> recebe resolvido_em na reconferência positiva da reserva 2
        # - reserva 11: mesma US (orq/144), outro papel (implementacao) -> fica intacta na reconferência e BLOQUEIA avanço de status da US
        # - reserva 12: outra US (orq/999), papel revisao -> fica intacta na reconferência e NÃO bloqueia avanço de status de orq/144
        st_seed = fx_rec.carregar()
        st_seed["despacho_controle"]["10"] = {
            "us": "orq/144", "reserva_id": 10, "geracao": 1, "papel": "revisao", "rodada": 2,
            "esperado_modelo": "gpt-6.3-astra-high", "esperado_esforco": "medium",
            "divergencia": True, "resolvido_em": None, "pane_observado": "w1:p30",
            "modelo_observado": "gpt-6.3-astra-high", "esforco_observado": None, "motivo": "esforco_ausente",
        }
        st_seed["despacho_controle"]["11"] = {
            "us": "orq/144", "reserva_id": 11, "geracao": 1, "papel": "implementacao", "rodada": 2,
            "esperado_modelo": "gemini-4-neon-medium", "esperado_esforco": "medium",
            "divergencia": True, "resolvido_em": None, "pane_observado": "w1:p10",
            "modelo_observado": "gemini-4-neon-medium", "esforco_observado": None, "motivo": "esforco_ausente",
        }
        st_seed["despacho_controle"]["12"] = {
            "us": "orq/999", "reserva_id": 12, "geracao": 1, "papel": "revisao", "rodada": 2,
            "esperado_modelo": "gpt-6.3-astra-high", "esperado_esforco": "medium",
            "divergencia": True, "resolvido_em": None, "pane_observado": "w1:p99",
            "modelo_observado": "gpt-6.3-astra-high", "esforco_observado": None, "motivo": "esforco_ausente",
        }
        fx_rec.salvar(st_seed)

        c2_medium = {"papel": "revisao", "rodada": 2, "modelo": "gpt-6.3-astra-high", "esforco": "medium"}
        c2_sem_esf = {"papel": "revisao", "rodada": 2, "modelo": "gpt-6.3-astra-high", "esforco": ""}

        # Recusa de escopo sem efeitos (papel divergente)
        antes_esc = copy.deepcopy(fx_rec.carregar())
        r_esc = fx_rec.executar_renovar_reserva(reserva_id=2, geracao=2, pane="w1:p31", status_us="rev", papel="implementacao", rodada=2, contrato=c2_medium, observado={"modelo": "gpt-6.3-astra-high", "esforco": "medium"})
        assert r_esc["classificacao"] == "recusa_escopo" and fx_rec.carregar() == antes_esc

        # Omissão inválida em contrato que exige medium -> divergencia_modelo persistida + us.despacho_divergencia
        antes_div = copy.deepcopy(fx_rec.carregar())
        r_div = fx_rec.executar_renovar_reserva(reserva_id=2, geracao=2, pane="w1:p31", status_us="rev", papel="revisao", rodada=2, contrato=c2_medium, observado={"modelo": "gpt-6.3-astra-high"})
        assert r_div["classificacao"] == "divergencia_persistida"
        pos_div = fx_rec.carregar()
        assert pos_div["despacho_controle"]["2"]["divergencia"] is True
        assert pos_div["despacho_controle"]["2"]["resolvido_em"] is None
        assert pos_div["despacho_controle"]["2"]["esperado_esforco"] == "medium"
        assert pos_div["diario"][-1]["tipo"] == "us.despacho_divergencia"
        assert pos_div["us"] == antes_div["us"] and pos_div["revisao_rodada"] == antes_div["revisao_rodada"]

        # Controle negativo S1-A (recusa sem troca): tentar trocar contrato na mesma reserva falha com contrato_divergente e preserva todos os registros
        r_troca_c = fx_rec.executar_renovar_reserva(reserva_id=2, geracao=2, pane="w1:p31", status_us="rev", papel="revisao", rodada=2, contrato=c2_sem_esf, observado={"modelo": "gpt-6.3-astra-high"})
        assert r_troca_c["classificacao"] == "recusa_contrato_imutavel" and r_troca_c["motivo"] == "contrato_divergente"
        assert fx_rec.carregar() == pos_div

        # Passo 1 (bloqueio por US com rollback atômico): tentar reconferir reserva 2 COM --status rev enquanto reserva 11 (implementacao, mesma US)
        # segue divergente DEVE falhar com bloqueado_divergencia e NÃO gravar nenhum sucesso parcial (estado e diário idênticos a pos_div!)
        r_bloq_atom = fx_rec.executar_renovar_reserva(reserva_id=2, geracao=2, pane="w1:p31", status_us="rev", papel="revisao", rodada=2, contrato=c2_medium, observado={"modelo": "gpt-6.3-astra-high", "esforco": "medium"})
        assert r_bloq_atom["classificacao"] == "bloqueado_divergencia" and r_bloq_atom["motivo"] == "divergencia_modelo"
        assert fx_rec.carregar() == pos_div

        # Passo 2 (reconferência positiva isolada SEM --status): grava par false/null na reserva 2, data na 10 e preserva 11 e 12 intactas
        antes_reconf = copy.deepcopy(fx_rec.carregar())
        r_reconf = fx_rec.executar_renovar_reserva(reserva_id=2, geracao=2, pane="w1:p31", status_us=None, papel="revisao", rodada=2, contrato=c2_medium, observado={"modelo": "gpt-6.3-astra-high", "esforco": "medium"})
        assert r_reconf["classificacao"] == "sucesso"
        st_reconf = fx_rec.carregar()
        assert [e["tipo"] for e in st_reconf["diario"][len(antes_reconf["diario"]):]] == ["us.despacho_conferido", "reserva.renovar"]
        assert st_reconf["us"] == antes_reconf["us"]

        def verificar_invariante_reconferencia(estado, *, propria_id, mesmo_escopo_id, outro_papel_id, outra_us_id):
            erros = []
            dc_p = estado["despacho_controle"][str(propria_id)]
            dc_m = estado["despacho_controle"][str(mesmo_escopo_id)]
            dc_op = estado["despacho_controle"][str(outro_papel_id)]
            dc_ou = estado["despacho_controle"][str(outra_us_id)]
            if dc_p["divergencia"] is not False or dc_p["resolvido_em"] is not None:
                erros.append("propria_reserva_deve_ter_divergencia_false_e_resolvido_em_nulo")
            if dc_m["divergencia"] is not True or dc_m["resolvido_em"] is None:
                erros.append("outro_registro_mesmo_escopo_deve_receber_resolvido_em")
            if dc_op["divergencia"] is not True or dc_op["resolvido_em"] is not None:
                erros.append("outro_papel_deve_permanecer_intacto")
            if dc_ou["divergencia"] is not True or dc_ou["resolvido_em"] is not None:
                erros.append("outra_us_deve_permanecer_intacta")
            return erros

        # Invariante P1 satisfeita na reconferência isolada:
        assert verificar_invariante_reconferencia(st_reconf, propria_id=2, mesmo_escopo_id=10, outro_papel_id=11, outra_us_id=12) == []

        # Controle negativo P1-A: exigir data (resolvido_em != None) na própria reserva 2 DEVE falhar!
        assert not (st_reconf["despacho_controle"]["2"]["resolvido_em"] is not None), "propria reserva nao deve ter resolvido_em preenchido"
        st_mut_propria = copy.deepcopy(st_reconf)
        st_mut_propria["despacho_controle"]["2"]["resolvido_em"] = 999
        assert "propria_reserva_deve_ter_divergencia_false_e_resolvido_em_nulo" in verificar_invariante_reconferencia(
            st_mut_propria, propria_id=2, mesmo_escopo_id=10, outro_papel_id=11, outra_us_id=12
        )

        # Controle negativo P1-B: ausência de data na 10 ou vazamento para 11/12 DEVE falhar!
        st_mut_escopo = copy.deepcopy(st_reconf)
        st_mut_escopo["despacho_controle"]["10"]["resolvido_em"] = None
        st_mut_escopo["despacho_controle"]["11"]["resolvido_em"] = 999
        st_mut_escopo["despacho_controle"]["12"]["resolvido_em"] = 999
        erros_mut = verificar_invariante_reconferencia(st_mut_escopo, propria_id=2, mesmo_escopo_id=10, outro_papel_id=11, outra_us_id=12)
        assert "outro_registro_mesmo_escopo_deve_receber_resolvido_em" in erros_mut
        assert "outro_papel_deve_permanecer_intacto" in erros_mut
        assert "outra_us_deve_permanecer_intacta" in erros_mut

        # Passo 3a: com reserva 11 (implementacao, mesma US) ainda aberta, mudança de status segue bloqueada nos dois caminhos sem alterar estado/diário
        r_bloq_ren = fx_rec.executar_renovar_reserva(reserva_id=2, geracao=2, pane="w1:p31", status_us="rev", papel="revisao", rodada=2)
        assert r_bloq_ren["classificacao"] == "bloqueado_divergencia" and fx_rec.carregar() == st_reconf
        r_bloq_st = fx_rec.executar_us_status(status="rev", rodada=2, reserva_id=2, geracao=2, pane="w1:p31")
        assert r_bloq_st["classificacao"] == "bloqueado_divergencia" and fx_rec.carregar() == st_reconf

        # Passo 3b: após resolver a divergência restante da reserva 11 (mantendo reserva 12 de OUTRA US orq/999 divergente!), o avanço com --status rev PASSA
        st_res11 = fx_rec.carregar()
        st_res11["despacho_controle"]["11"]["resolvido_em"] = st_res11["clock"] + 1
        fx_rec.salvar(st_res11)
        r_ok = fx_rec.executar_renovar_reserva(reserva_id=2, geracao=2, pane="w1:p31", status_us="rev", papel="revisao", rodada=2)
        assert r_ok["classificacao"] == "sucesso"
        st_ok = fx_rec.carregar()
        assert st_ok["us"]["status"] == "rev"
        assert st_ok["us"]["modelo_revisor"] == "gpt-6.3-astra-high" and st_ok["us"]["esforco_revisor"] == "medium"
        assert st_ok["despacho_controle"]["12"]["divergencia"] is True and st_ok["despacho_controle"]["12"]["resolvido_em"] is None

        # Fixture 1B (caso independente): troca de produtor no mesmo pane w1:p31 com contrato sem esforço + preservação de decisão high + repetição + releitura com relógio crescente
        p_troca = base_dir / "renovar-troca.json"
        p_troca.unlink(missing_ok=True)
        fx_tr = FixtureCentral144(p_troca)
        fx_tr.inicializar_apos_r1_liberada()
        r_tr = fx_tr.executar_renovar_reserva(reserva_id=2, geracao=2, pane="w1:p31", status_us="rev", papel="revisao", rodada=2, contrato=c2_sem_esf, observado={"modelo": "gpt-6.3-astra-high"})
        assert r_tr["classificacao"] == "sucesso"
        st_tr = fx_tr.carregar()
        assert st_tr["us"]["modelo_revisor"] == "gpt-6.3-astra-high" and st_tr["us"]["esforco_revisor"] is None
        assert st_tr["us"]["modelo_executor"] == "gemini-4-neon-medium"

        # Decisão high do mesmo produtor (2,2) preservada ao renovar omitindo esforço
        fx_tr.registrar_revisao(rodada=2, reserva_id=2, geracao=2, modelo="gpt-6.3-astra-high", esforco="high")
        v1 = fx_tr.carregar()["reservas"]["2"]["vence_em"]
        assert fx_tr.executar_renovar_reserva(reserva_id=2, geracao=2, pane="w1:p31", status_us="rev", papel="revisao", rodada=2, contrato=c2_sem_esf, observado={"modelo": "gpt-6.3-astra-high"})["classificacao"] == "sucesso"
        v2 = fx_tr.carregar()["reservas"]["2"]["vence_em"]
        assert v2 > v1 and fx_tr.carregar()["us"]["esforco_revisor"] == "high"

        # Repetição de renovar --status: emite us.status + reserva.renovar e avança vence_em, mantendo autoria/esforco/revisao_rodada/métricas intactos
        antes_rep = copy.deepcopy(fx_tr.carregar())
        assert fx_tr.executar_renovar_reserva(reserva_id=2, geracao=2, pane="w1:p31", status_us="rev", papel="revisao", rodada=2)["classificacao"] == "sucesso"
        pos_rep = fx_tr.carregar()
        v3 = pos_rep["reservas"]["2"]["vence_em"]
        assert v3 > v2
        assert [e["tipo"] for e in pos_rep["diario"][len(antes_rep["diario"]):]] == ["us.status", "reserva.renovar"]
        assert pos_rep["us"] == antes_rep["us"] and pos_rep["revisao_rodada"] == antes_rep["revisao_rodada"] and pos_rep["metricas_por_modelo"] == antes_rep["metricas_por_modelo"]

        # Releitura do JSON após reinício: relógio continua crescente (v4 > v3), emite eventos próprios e preserva histórico/invariantes
        fx_pos = FixtureCentral144(p_troca)
        antes_rein = copy.deepcopy(fx_pos.carregar())
        assert fx_pos.executar_renovar_reserva(reserva_id=2, geracao=2, pane="w1:p31", status_us="rev", papel="revisao", rodada=2)["classificacao"] == "sucesso"
        pos_rein = fx_pos.carregar()
        v4 = pos_rein["reservas"]["2"]["vence_em"]
        assert v4 > v3, f"validade encurtou apos releitura: {v3} -> {v4}"
        assert [e["tipo"] for e in pos_rein["diario"][len(antes_rein["diario"]):]] == ["us.status", "reserva.renovar"]
        assert pos_rein["us"] == antes_rein["us"] and pos_rein["revisao_rodada"] == antes_rein["revisao_rodada"]
        cobertura.add("orq reserva renovar --status")

    # Caminho 2: `orq us status` identificado (--reserva --geracao)
    if "orq us status" in caminhos_ativos:
        p_st = base_dir / "status.json"
        p_st.unlink(missing_ok=True)
        fx = FixtureCentral144(p_st)
        fx.inicializar_apos_r1_liberada()
        c2_sem_esf = {"papel": "revisao", "rodada": 2, "modelo": "gpt-6.3-astra-high", "esforco": ""}
        assert fx.executar_renovar_reserva(reserva_id=2, geracao=2, pane="w1:p31", contrato=c2_sem_esf, observado={"modelo": "gpt-6.3-astra-high"})["classificacao"] == "sucesso"

        # Recusa de escopo sem efeitos
        antes_esc = copy.deepcopy(fx.carregar())
        assert fx.executar_us_status(status="rev", rodada=99, reserva_id=2, geracao=2, pane="w1:p31")["classificacao"] == "recusa_escopo"
        assert fx.carregar() == antes_esc

        # Troca de produtor no mesmo pane w1:p31 sem herdar medium de (1,1) e sem mexer em reserva.vence_em
        vence_antes = fx.carregar()["reservas"]["2"]["vence_em"]
        r_tr = fx.executar_us_status(status="rev", rodada=2, reserva_id=2, geracao=2, pane="w1:p31")
        assert r_tr["classificacao"] == "sucesso" and r_tr["alterada"] is True
        st_tr = fx.carregar()
        assert st_tr["us"]["modelo_revisor"] == "gpt-6.3-astra-high" and st_tr["us"]["esforco_revisor"] is None
        assert st_tr["us"]["modelo_executor"] == "gemini-4-neon-medium"
        assert st_tr["reservas"]["2"]["vence_em"] == vence_antes
        assert st_tr["diario"][-1]["tipo"] == "us.status"

        # Decisão high do mesmo produtor (2,2) -> status identificado projeta high
        fx.registrar_revisao(rodada=2, reserva_id=2, geracao=2, modelo="gpt-6.3-astra-high", esforco="high")
        r_pr = fx.executar_us_status(status="rev", rodada=2, reserva_id=2, geracao=2, pane="w1:p31")
        assert r_pr["classificacao"] == "sucesso" and r_pr["alterada"] is True
        assert fx.carregar()["us"]["esforco_revisor"] == "high"

        # Repetição de status idêntico -> TOTALMENTE INERTE (inclusive diário intacto: us.go:511-539)
        antes_rep = copy.deepcopy(fx.carregar())
        r_rep = fx.executar_us_status(status="rev", rodada=2, reserva_id=2, geracao=2, pane="w1:p31")
        assert r_rep["classificacao"] == "sucesso" and r_rep["alterada"] is False
        assert fx.carregar() == antes_rep

        # Releitura do JSON após reinício -> status idêntico continua TOTALMENTE INERTE (inclusive diário intacto)
        fx_pos = FixtureCentral144(p_st)
        r_rein = fx_pos.executar_us_status(status="rev", rodada=2, reserva_id=2, geracao=2, pane="w1:p31")
        assert r_rein["classificacao"] == "sucesso" and r_rein["alterada"] is False
        assert fx_pos.carregar() == antes_rep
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

print("ok   fixtures JSON #144 cobriram contrato imutável, reconferência no mesmo contrato, troca independente, status idêntico inerte, renovação com validade crescente pós-releitura e controles negativos S1/S2")
PY

if [ "$falhas" -gt 0 ]; then
  echo "FALHOU: $falhas caso(s)"
  exit 1
fi
echo "OK: todos os cenários da US #154 passaram"
