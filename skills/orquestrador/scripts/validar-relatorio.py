#!/usr/bin/env python3
"""Valida o relatório de entrega de um worker por identidade de entrega (rodada, SHA, completude e data) (US #145).

Uso:
  validar-relatorio.py --arquivo <caminho> [--sha <sha>] [--rodada <n>] [--inicio-epoch <ts>]

Regras (S1):
- Extrai rodada apenas de cabeçalho/metadado explícito de entrega (ex.: `Rodada: 6`, `- **Rodada:** 6`,
  ou título H1 `# Relatório ... R6`), ignorando referências a base ou histórico (ex.: `Base da rodada R9`).
- Extrai SHA apenas de campos explícitos de entrega (`SHA:`, `SHA Head:`, `Commit:`, ou tabela de PRs/SHAs),
  ignorando explicitamente linhas de base/histórico (`base`, `origin/main`, `merge-base`, `anterior`).
- Exige conclusão explícita / evidências de entrega (não aceita rascunho de 2 linhas sem evidências).
- Marcadores de incompleto são checados em linhas de status/cabeçalho/pendência, nunca em trechos narrativos
  ou exemplos de teste documentados no relatório.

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

# Cabeçalhos explícitos de rodada de entrega
RODADA_HEADER_PATS = [
    re.compile(r"(?i)^\s*[-*]?\s*(?:\*\*)?rodada(?:\*\*)?\s*[:=-]\s*r?([0-9]+)\b"),
    re.compile(r"(?i)^#\s+.*\bR([0-9]+)\b"),
]

# Campos explícitos de SHA de entrega
SHA_FIELD_RE = re.compile(
    r"(?i)^\s*[-*]?\s*(?:\*\*)?(?:sha(?:\s+head)?|commit(?:\s+head)?|head)(?:\*\*)?\s*[:=-]\s*(.+)$"
)

# Seções ou campos que demonstram conclusão / evidências de entrega
EVIDENCIA_RE = re.compile(
    r"(?im)(?:^#+\s*.*(?:evid[êe]ncias|testes|entregas|resumo|veredito|resultado|crit[ée]rios)|^\s*[-*]?\s*(?:\*\*)?(?:evid[êe]ncias|testes|veredito|resultado|status)(?:\*\*)?\s*:)"
)

# Marcadores de incompleto apenas em campos de status/pendência/título
STATUS_INCOMPLETO_RE = re.compile(
    r"(?im)^\s*(?:[-*]\s*)?(?:\*\*)?(?:status|estado|situa[çc][ãa]o)(?:\*\*)?\s*[:=-]\s*.*(?:em andamento|incompleto|rascunho|aguardando testes|pendente de preenchimento)"
)
LINHA_INCOMPLETA_RE = re.compile(
    r"(?im)^\s*(?:\[incompleto\]|todo:|pendente de preenchimento)\b"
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
    # Considera apenas o cabeçalho (primeiras 40 linhas) para identidade da rodada de entrega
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


def extrair_shas_entrega(linhas: list[str]) -> list[str]:
    encontrados: list[str] = []
    em_tabela_entrega = False
    for idx, ln in enumerate(linhas):
        low = ln.lower()
        # Detecta tabela markdown de PRs/SHAs de entrega
        if "|" in ln and ("sha" in low or "commit" in low) and ("pr" in low or "reposit" in low or "branch" in low):
            em_tabela_entrega = True
            continue
        if em_tabela_entrega:
            if not ln.strip().startswith("|"):
                em_tabela_entrega = False
            else:
                if set(ln.replace("|", "").replace("-", "").replace(":", "").strip()) == set():
                    continue
                if not BASE_OU_HISTORICO_RE.search(ln):
                    for m in SHA_HEX_RE.finditer(ln):
                        encontrados.append(m.group(1).lower())
                continue

        if BASE_OU_HISTORICO_RE.search(ln):
            continue
        m_field = SHA_FIELD_RE.match(ln)
        if m_field:
            for m in SHA_HEX_RE.finditer(m_field.group(1)):
                encontrados.append(m.group(1).lower())
    return encontrados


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

    if STATUS_INCOMPLETO_RE.search(texto) or LINHA_INCOMPLETA_RE.search(texto):
        emit({"valido": False, "motivo": "incompleto", "detalhe": "status ou marcador de incompleto"}, 1)

    if not EVIDENCIA_RE.search(texto):
        emit({"valido": False, "motivo": "incompleto", "detalhe": "sem seção ou campo de evidências/conclusão"}, 1)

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
