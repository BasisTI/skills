#!/usr/bin/env python3
"""Valida o relatório de entrega de um worker por completude, data, rodada e SHA (US #145).

Uso:
  validar-relatorio.py --arquivo <caminho> [--sha <sha>] [--rodada <n>] [--inicio-epoch <ts>]

Saída: sempre um objeto JSON numa linha.
Códigos de saída:
  0  relatório válido para a rodada/SHA esperados
  1  relatório ausente, vazio, antigo, incompleto, de outra rodada ou de outro SHA
  2  uso inválido
"""

from __future__ import annotations

import argparse
import json
import os
import re
import sys
from pathlib import Path

SHA_RE = re.compile(r"\b([0-9a-fA-F]{7,40})\b")
RODADA_PATTERNS = [
    re.compile(r"(?im)^\s*(?:\*\*)?rodada(?:\*\*)?\s*[:=-]\s*r?([0-9]+)\b"),
    re.compile(r"(?im)\b(?:rodada|round)\s+r?([0-9]+)\b"),
    re.compile(r"(?im)^#+\s*.*\bR([0-9]+)\b"),
]
INCOMPLETO_MARKERS = (
    "em andamento",
    "todo:",
    "pendente de preenchimento",
    "[incompleto]",
    "aguardando testes",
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

    linhas = [ln.strip() for ln in texto.splitlines() if ln.strip()]
    if len(linhas) < 2:
        emit({"valido": False, "motivo": "incompleto", "detalhe": "conteúdo insuficiente"}, 1)

    baixo = texto.lower()
    for marcador in INCOMPLETO_MARKERS:
        if marcador in baixo:
            emit({"valido": False, "motivo": "incompleto", "detalhe": f"marcador encontrado: {marcador}"}, 1)

    rodadas_encontradas: list[int] = []
    for pat in RODADA_PATTERNS:
        for m in pat.finditer(texto):
            try:
                rodadas_encontradas.append(int(m.group(1)))
            except ValueError:
                pass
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

    shas_encontrados = [m.group(1).lower() for m in SHA_RE.finditer(texto)]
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
