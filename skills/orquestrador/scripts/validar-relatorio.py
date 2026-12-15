#!/usr/bin/env python3
"""Valida o relatório de entrega de um worker por identidade de entrega (rodada, SHA, completude e data) (US #145).

Uso:
  validar-relatorio.py --arquivo <caminho> [--sha <sha>] [--rodada <n>] [--inicio-epoch <ts>]

Regras (S1 — R3):
- Extrai rodada apenas de cabeçalho/metadado explícito de entrega (`Rodada: N`, `- **Rodada:** N`,
  ou título H1 `# ... R<N>`), ignorando linhas de base ou histórico.
- Extrai SHA apenas de campos explícitos de entrega (`SHA:`, `SHA Head:`, `Commit:`) ou, em tabelas
  Markdown, EXCLUSIVAMENTE das colunas de entrega (`SHA`, `SHA Head`, `Commit`, `Head`), ignorando
  colunas de `Base` / `Anterior` / `Origin`.
- Rejeita marcadores de incompleto (`aguardando testes`, `em andamento`, `pendente`, `rascunho`,
  `incompleto`, `todo`) em qualquer campo de `status`, `estado`, `situação`, `testes`, `evidências`,
  `resultado`, `veredito` ou `conclusão`, preservando menções narrativas em documentação/bullets.
- Exige evidência/conclusão efetivamente preenchida (campo com conteúdo real ou seção `## Testes`/
  `## Evidências`/`## Resultado`/`## Entregas` com pelo menos 1 linha de conteúdo real).

Saída: sempre um objeto JSON numa linha.
Códigos de saída:
  0  relatório válido para a rodada/SHA esperados
  1  relatório ausente, vazio, antigo, incompleto, de outra rodada ou de outro SHA
  2  uso inválido
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

SHA_HEX_RE = re.compile(r"\b([0-9a-fA-F]{7,40})\b")
BASE_OU_HISTORICO_RE = re.compile(
    r"(?i)\b(base|merge-base|origin/main|anterior|hist[oó]rico|linha de base|devolvida em)\b"
)

RODADA_HEADER_PATS = [
    re.compile(r"(?i)^\s*[-*]?\s*(?:\*\*)?rodada(?:\*\*)?\s*[:=-]\s*r?([0-9]+)\b"),
    re.compile(r"(?i)^#\s+.*\bR([0-9]+)\b"),
]

SHA_FIELD_RE = re.compile(
    r"(?i)^\s*[-*]?\s*(?:\*\*)?(?:sha(?:\s+head)?|commit(?:\s+head)?|head)(?:\*\*)?\s*[:=-]\s*(.+)$"
)

# Campos de status/evidência/testes/resultado com marcador de incompleto
CAMPO_INCOMPLETO_RE = re.compile(
    r"(?im)^\s*(?:[-*]\s*)?(?:\*\*)?(?:status|estado|situa[çc][ãa]o|testes|evid[êe]ncias|resultado|veredito|conclus[ãa]o)(?:\*\*)?\s*[:=-]\s*(.*)$"
)
INCOMPLETO_VALOR_RE = re.compile(
    r"(?i)\b(aguardando testes|em andamento|incompleto|rascunho|pendente de preenchimento|pendente|todo)\b"
)
LINHA_INCOMPLETA_RE = re.compile(
    r"(?im)^\s*(?:\[incompleto\]|todo:|pendente de preenchimento)\b"
)

SECAO_EVIDENCIA_RE = re.compile(
    r"(?i)^#+\s*.*(?:evid[êe]ncias|testes|entregas|resumo|veredito|resultado|crit[ée]rios|corre[çc][õo]es)"
)
CAMPO_EVIDENCIA_RE = re.compile(
    r"(?i)^\s*(?:[-*]\s*)?(?:\*\*)?(?:evid[êe]ncias|testes|veredito|resultado|status)(?:\*\*)?\s*[:=-]\s*(.+)$"
)


def emit(payload: dict, code: int) -> None:
    print(json.dumps(payload, ensure_ascii=False))
    sys.exit(code)


def sha_match(esperado: str, candidatos: list[str]) -> str | None:
    esp = esperado.strip().lower()
    for c in candidatos:
        cl = c.lower()
        if cl == esp or cl.startswith(esp) or esp.startswith(cl):
            return cl
    return None


def extrair_rodadas_entrega(linhas: list[str]) -> list[int]:
    encontradas: list[int] = []
    for ln in linhas[:40]:
        if BASE_OU_HISTORICO_RE.search(ln):
            continue
        for pat in RODADA_HEADER_PATS:
            m = pat.search(ln)
            if m:
                try:
                    encontradas.append(int(m.group(1)))
                except ValueError:
                    pass
    return encontradas


def split_celulas_tabela(ln: str) -> list[str]:
    s = ln.strip()
    if s.startswith("|"):
        s = s[1:]
    if s.endswith("|"):
        s = s[:-1]
    return [c.strip() for c in s.split("|")]


def extrair_shas_entrega(linhas: list[str]) -> list[str]:
    encontrados: list[str] = []
    cols_sha: list[int] | None = None
    for ln in linhas:
        st = ln.strip()
        if "|" in st and st.startswith("|"):
            celulas = split_celulas_tabela(st)
            # Linha separadora | --- | --- |
            if all(set(c.replace("-", "").replace(":", "").strip()) == set() for c in celulas if c):
                continue
            if cols_sha is None:
                # Verifica se é cabeçalho de tabela com coluna de SHA/Commit de entrega (excluindo Base)
                indices = []
                for idx, col in enumerate(celulas):
                    cl = col.lower()
                    if any(b in cl for b in ("base", "anterior", "origin", "merge-base")):
                        continue
                    if any(k in cl for k in ("sha", "commit", "head")):
                        indices.append(idx)
                if indices:
                    cols_sha = indices
                continue
            # Linha de dados da tabela: extrai SOMENTE das colunas de SHA Head/Commit!
            for idx in cols_sha:
                if idx < len(celulas):
                    for m in SHA_HEX_RE.finditer(celulas[idx]):
                        encontrados.append(m.group(1).lower())
            continue
        else:
            cols_sha = None

        if BASE_OU_HISTORICO_RE.search(ln):
            continue
        m_field = SHA_FIELD_RE.match(ln)
        if m_field:
            for m in SHA_HEX_RE.finditer(m_field.group(1)):
                encontrados.append(m.group(1).lower())
    return encontrados


def tem_evidencia_preenchida(linhas: list[str]) -> bool:
    # 1. Campo explícito preenchido com valor real (não vazio nem placeholder)
    for ln in linhas:
        m = CAMPO_EVIDENCIA_RE.match(ln)
        if m:
            val = m.group(1).strip(" `*-_")
            if val and not INCOMPLETO_VALOR_RE.search(val):
                return True
    # 2. Seção ## Evidências / ## Testes / ... com pelo menos 1 linha de conteúdo real
    # (incluindo conteúdo dentro de subseções ### pertencentes à mesma seção)
    nivel_secao = 0
    for ln in linhas:
        st = ln.strip()
        if st.startswith("#"):
            nivel = len(st) - len(st.lstrip("#"))
            if SECAO_EVIDENCIA_RE.match(st):
                nivel_secao = nivel
            elif nivel_secao > 0 and nivel <= nivel_secao:
                nivel_secao = 0
            continue
        if nivel_secao > 0 and st and not st.startswith("<!--"):
            if not INCOMPLETO_VALOR_RE.fullmatch(st.strip(" -*`")):
                return True
    return False


def main() -> None:
    p = argparse.ArgumentParser(add_help=True)
    p.add_argument("--arquivo", required=True, help="caminho do relatório")
    p.add_argument("--sha", default="", help="SHA esperado da rodada (7 a 40 hex)")
    p.add_argument("--rodada", type=int, default=0, help="número da rodada esperada (>= 1)")
    p.add_argument("--inicio-epoch", type=int, default=0, help="epoch mínimo de modificação do relatório")
    try:
        args = p.parse_args()
    except SystemExit as exc:
        if exc.code == 0:
            sys.exit(0)
        emit({"valido": False, "motivo": "uso_invalido"}, 2)

    if args.sha:
        s = args.sha.strip().lower()
        if not re.fullmatch(r"[0-9a-f]{7,40}", s):
            emit({"valido": False, "motivo": "sha_esperado_invalido"}, 2)
        args.sha = s

    if args.rodada < 0:
        emit({"valido": False, "motivo": "rodada_esperada_invalida"}, 2)

    arq = Path(args.arquivo)
    if not arq.exists():
        emit({"valido": False, "motivo": "ausente", "arquivo": str(arq)}, 1)
    if not arq.is_file():
        emit({"valido": False, "motivo": "nao_e_arquivo", "arquivo": str(arq)}, 1)

    st = arq.stat()
    if st.st_size == 0:
        emit({"valido": False, "motivo": "vazio", "arquivo": str(arq)}, 1)

    if args.inicio_epoch > 0 and int(st.st_mtime) < args.inicio_epoch:
        emit(
            {
                "valido": False,
                "motivo": "antigo",
                "arquivo": str(arq),
                "mtime": int(st.st_mtime),
                "inicio_epoch": args.inicio_epoch,
            },
            1,
        )

    try:
        texto = arq.read_text(encoding="utf-8")
    except Exception as exc:
        emit({"valido": False, "motivo": "ilegivel", "erro": str(exc)}, 1)

    linhas_raw = texto.splitlines()
    linhas = [ln.strip() for ln in linhas_raw if ln.strip()]
    if len(linhas) < 3:
        emit({"valido": False, "motivo": "incompleto", "detalhe": "conteúdo insuficiente"}, 1)

    if LINHA_INCOMPLETA_RE.search(texto):
        emit({"valido": False, "motivo": "incompleto", "detalhe": "marcador de incompleto encontrado"}, 1)

    for m in CAMPO_INCOMPLETO_RE.finditer(texto):
        val = m.group(1).strip()
        if not val or INCOMPLETO_VALOR_RE.search(val):
            emit({"valido": False, "motivo": "incompleto", "detalhe": f"campo de entrega incompleto: {val or 'vazio'}"}, 1)

    if not tem_evidencia_preenchida(linhas_raw):
        emit({"valido": False, "motivo": "incompleto", "detalhe": "seção ou campo de evidências/testes ausente ou vazio"}, 1)

    rodadas_encontradas = extrair_rodadas_entrega(linhas_raw)
    if args.rodada > 0:
        if not rodadas_encontradas:
            emit({"valido": False, "motivo": "rodada_ausente", "rodada_esperada": args.rodada}, 1)
        if args.rodada not in rodadas_encontradas:
            emit(
                {
                    "valido": False,
                    "motivo": "rodada_divergente",
                    "rodada_esperada": args.rodada,
                    "rodadas_encontradas": sorted(set(rodadas_encontradas)),
                },
                1,
            )

    shas_encontrados = extrair_shas_entrega(linhas_raw)
    sha_ok = None
    if args.sha:
        if not shas_encontrados:
            emit({"valido": False, "motivo": "sha_ausente", "sha_esperado": args.sha}, 1)
        sha_ok = sha_match(args.sha, shas_encontrados)
        if not sha_ok:
            emit(
                {
                    "valido": False,
                    "motivo": "sha_divergente",
                    "sha_esperado": args.sha,
                    "shas_encontrados": sorted(set(shas_encontrados))[:5],
                },
                1,
            )

    emit(
        {
            "valido": True,
            "motivo": "ok",
            "arquivo": str(arq),
            "sha_encontrado": sha_ok or (shas_encontrados[0] if shas_encontrados else None),
            "rodada_encontrada": args.rodada if args.rodada > 0 else (rodadas_encontradas[0] if rodadas_encontradas else None),
        },
        0,
    )


if __name__ == "__main__":
    main()
