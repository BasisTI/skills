#!/usr/bin/env python3
"""Valida o relatório de entrega de um worker por identidade de entrega (rodada, SHA, completude e data) (US #145).

Uso:
  validar-relatorio.py --arquivo <caminho> [--sha <sha>] [--rodada <n>] [--pr <pr>] [--repo <repo>] [--inicio-epoch <ts>]

Regras (S1):
- Extrai rodada apenas de cabeçalho/metadado explícito de entrega (`Rodada: N`, `- **Rodada:** N`,
  ou título H1 `# ... R<N>`), ignorando linhas de base ou histórico.
- Extrai SHA apenas de campos explícitos de entrega (`SHA:`, `SHA Head:`, `Commit:`) ou, em tabelas
  Markdown, EXCLUSIVAMENTE das colunas de entrega (`SHA`, `SHA Head`, `Commit`, `Head`), ignorando
  colunas de `Base` / `Anterior` / `Origin`. Quando `--pr` ou `--repo` é informado, vincula o SHA
  estritamente à linha da PR/repositório alvo (impedindo que o SHA de outra PR libere a entrega).
- Compara as declarações de PR/MR por identidade e versão em todo o documento.
  Aceita URLs, [org/]repo #num e [grupo/]repo !num, inclusive em links Markdown.
- Rejeita marcadores de incompleto (`aguardando testes`, `em andamento`, `pendente`, `rascunho`,
  `incompleto`, `todo`) em campos de entrega ou dentro de seções `## Testes`/`## Evidências`,
  respeitando negações explícitas de conclusão (`nenhum teste pendente`, `sem pendências`, `0 pendentes`).
- Exige evidência/conclusão efetivamente preenchida (campo com conteúdo real ou seção `## Testes`/
  `## Evidências`/`## Resultado`/`## Entregas` com pelo menos 1 linha de conteúdo real concluído).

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
    r"(?i)\b(aguardando testes|ainda em andamento|em andamento|incompleto|rascunho|pendente de preenchimento|pendente|todo|tbd)\b"
)
NEGACAO_INCOMPLETO_RE = re.compile(
    r"(?i)\b(?:nenhum|nenhuma|sem|zero|0)\s+(?:[a-zà-ÿ0-9_-]+\s+){0,2}(?:pendentes?|pend[êe]ncias?|incompletos?|em andamento|aguardando|todo|rascunhos?)\b"
)
LINHA_INCOMPLETA_RE = re.compile(
    r"(?im)^\s*(?:\[incompleto\]|todo:|pendente de preenchimento)\b"
)

Identidade = tuple[str, str, str, str]  # host, organização (inclusive subgrupos), repositório, número
VAZIA: Identidade = ("", "", "", "")
CAMINHO_REPO = r"(?P<org>(?:[\w.-]+/)*)(?P<repo>[\w.-]+)"
PR_URL_RE = re.compile(
    rf"https?://(?P<host>[^/\s]+)/{CAMINHO_REPO}/(?:pull|-/merge_requests)/(?P<num>[0-9]+)(?:[/?#][^\s]*)?",
    re.IGNORECASE,
)
REPO_RE = re.compile(CAMINHO_REPO)
PR_CURTA_RE = re.compile(rf"{CAMINHO_REPO}\s*[#!]\s*(?P<num>[0-9]+)")
NUMERO_PR_RE = re.compile(r"(?:pr|mr)?\s*[#!]?\s*(?P<num>[0-9]+)")
NOME_PR = r"(?:pr\s*/\s*mr|pr|mr|pull\s*request|merge\s*request)(?:\s+draft)?"
PR_FIELD_RE = re.compile(rf"^\s*{NOME_PR}\s*[:=-]\s*(.*)$", re.IGNORECASE)
VERSAO_FIELD_ANY_RE = re.compile(
    r"(?i)^\s*[-*]?\s*(?:\*\*)?(?:vers[ãa]o|version)(?:\*\*)?\s*[:=-]\s*(.+)$"
)
COL_SHA_RE = re.compile(
    r"(?i)^(?:sha|commit|head)(?:\s+(?:head|atual|da\s+entrega|da\s+rodada|de\s+entrega))?(?:\s*\([^)]*\))?$"
)
COL_VER_RE = re.compile(
    r"(?i)^(?:vers[ãa]o|version)(?:\s+(?:da\s+entrega|atual|de\s+entrega))?$"
)
COL_REPO_RE = re.compile(r"(?:reposit[oó]rio|repo|projeto)", re.IGNORECASE)
COL_ID_RE = re.compile(rf"(?:{COL_REPO_RE.pattern}|{NOME_PR}|repo\s*/\s*pr)", re.IGNORECASE)
CELULA_VERSAO_RE = re.compile(r"(?i)^v?([0-9]+)$")


def contem_marcador_incompleto(texto: str) -> bool:
    limpo = NEGACAO_INCOMPLETO_RE.sub(" ", texto)
    return bool(INCOMPLETO_VALOR_RE.search(limpo))


def canonicalizar_host(host: str) -> str:
    """S1/O10 R12: host da forja em minúsculas, sem a porta padrão (:443 ou :80)."""
    h = host.strip().lower()
    nome, sep, porta = h.rpartition(":")
    if sep and porta.isdigit():
        porta = porta.lstrip("0")
        sufixo = "" if porta in ("443", "80") else ":" + porta
        return nome.removesuffix(".") + sufixo
    return h.removesuffix(".")


def sem_marcadores(valor: str) -> str:
    # Remover ênfase delimitada sem alterar nomes como grupo__interno.
    texto = valor.replace("`", "").replace("*", "").strip()
    return re.sub(r"(?<!\w)(_{1,2})(\S.*?)\1(?!\w)", r"\2", texto)


def referencia(valor: str, *, coluna_repo: bool = False) -> Identidade | None:
    """Lê apenas uma referência inteira, dentro de um campo ou célula de identidade."""
    s = sem_marcadores(valor).lower()
    link = re.fullmatch(r"\[([^]]*)\]\(([^)]+)\)", s)
    if link:
        destino = referencia(link[2])
        rotulo = referencia(link[1], coluna_repo=coluna_repo)
        if not destino or (not rotulo and re.search(r"[#!]\s*\d", link[1])):
            return None
        return combinar([destino, rotulo]) if rotulo else destino

    s = re.sub(r"\s*/\s*", "/", s.removeprefix("<").removesuffix(">"))
    m = PR_URL_RE.fullmatch(s)
    if not coluna_repo:
        m = m or NUMERO_PR_RE.fullmatch(s)
    m = m or PR_CURTA_RE.fullmatch(s)
    if not m and coluna_repo:
        m = REPO_RE.fullmatch(s)
    if not m:
        return None
    partes = m.groupdict("")
    numero = partes.get("num", "").lstrip("0")
    if "num" in partes and not numero:
        return None
    return (
        canonicalizar_host(partes.get("host", "")),
        partes.get("org", "").rstrip("/"),
        partes.get("repo", ""),
        numero,
    )


def combinar(referencias: list[Identidade]) -> Identidade | None:
    """Uma coluna pode completar outra, nunca contradizê-la."""
    host, org, repo, num = VAZIA
    for ref in referencias:
        if prs_conflitam((host, org, repo, num), ref):
            return None
        host, org, repo, num = host or ref[0], org or ref[1], repo or ref[2], num or ref[3]
    return host, org, repo, num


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
    s = ln.strip().removeprefix("|").removesuffix("|")
    return [c.strip() for c in s.split("|")]


def prs_conflitam(a: Identidade, b: Identidade) -> bool:
    """Só há conflito entre componentes informados nas duas referências."""
    return any(x and y and x != y for x, y in zip(a, b, strict=True))


def extrair_shas_e_versao_entrega(
    linhas: list[str], alvo: Identidade = VAZIA,
) -> tuple[list[tuple[str, int | None]], int | None, bool, bool, str | None]:
    """Conserva a identidade de cada declaração até comparar o documento inteiro."""
    declaracoes: list[tuple[Identidade, str, int | None]] = []
    versoes_fallback: list[int] = []
    versao_invalida = False
    conflito: str | None = None
    encontrou_alvo = False
    outra_pr_textual = False

    def registrar(pr: Identidade | None, shas: list[str], valores: list[str]) -> None:
        nonlocal conflito, versao_invalida, encontrou_alvo
        if pr is None:
            if shas:
                conflito = "pr_ambigua"
            return
        if prs_conflitam(pr, alvo):
            return
        if pr != VAZIA and shas:
            encontrou_alvo = True
        versoes = []
        for valor in valores:
            m = CELULA_VERSAO_RE.fullmatch(valor)
            if not m or int(m[1]) < 1:
                versao_invalida = True
                continue
            versoes.append(int(m[1]))
        versoes_fallback.extend(versoes)
        for sha in shas:
            for versao in versoes or [None]:
                declaracoes.append((pr, sha.lower(), versao))

    # Em texto, uma nova declaração PR/MR sempre encerra a anterior. Vale
    # também para um campo ilegível, que não pode herdar a identidade anterior.
    corrente: Identidade | None = VAZIA
    campos: list[tuple[str, list[str]]] = []

    def campo(tipo: str, valores: list[str]) -> None:
        if not campos or campos[-1][0] != tipo:
            campos.append((tipo, []))
        campos[-1][1].extend(valores)

    def fechar_bloco() -> None:
        # Aceitar tanto SHA/versão como versão/SHA. Valores consecutivos
        # do mesmo campo são verificados juntos, sem escolher o primeiro.
        if len(campos) > 2 and len(campos) % 2:
            # Um último campo sem par também se aplica à última declaração.
            _, valores = campos.pop()
            campos[-2][1].extend(valores)
        for i in range(0, len(campos), 2):
            par = dict(campos[i:i + 2])
            registrar(corrente, par.get("sha", []), par.get("versao", []))
        campos.clear()

    colunas: list[str] = []
    for i, ln in enumerate(linhas):
        st = ln.strip()
        if "|" in st:
            celulas = [sem_marcadores(c) for c in split_celulas_tabela(st)]
            if all(re.fullmatch(r":?-+:?", c) for c in celulas):
                continue
            # Também há tabelas Markdown sem as barras externas.
            separador = i + 1 < len(linhas) and re.fullmatch(r"[\s:|-]+", linhas[i + 1])
            if (separador or (not colunas and st.startswith("|"))) and any(
                COL_SHA_RE.fullmatch(c) for c in celulas
            ):
                fechar_bloco()
                corrente = VAZIA
                colunas = celulas
                continue
            if colunas:
                shas, versoes, refs = [], [], []
                invalida = False
                for nome, valor in zip(colunas, celulas):
                    if COL_SHA_RE.fullmatch(nome):
                        shas.extend(SHA_HEX_RE.findall(valor))
                    elif COL_VER_RE.fullmatch(nome) and valor.lower() not in ("", "-", "—", "n/a"):
                        versoes.append(valor)
                    elif COL_ID_RE.fullmatch(nome):
                        ref = referencia(valor, coluna_repo=bool(COL_REPO_RE.fullmatch(nome)))
                        if ref:
                            refs.append(ref)
                        elif valor:
                            invalida = True
                if not refs and any(COL_ID_RE.fullmatch(c) for c in colunas):
                    invalida = True
                registrar(None if invalida else combinar(refs), shas, versoes)
                continue
        colunas = []

        texto = sem_marcadores(st.removeprefix("-").removeprefix("+"))
        m_pr = PR_FIELD_RE.fullmatch(texto)
        if m_pr:
            fechar_bloco()
            corrente = referencia(m_pr[1])
            if corrente and prs_conflitam(corrente, alvo):
                outra_pr_textual = True
        elif BASE_OU_HISTORICO_RE.search(ln):
            continue
        elif m_ver := VERSAO_FIELD_ANY_RE.fullmatch(texto):
            campo("versao", [m_ver[1].strip()])
        elif m_sha := SHA_FIELD_RE.fullmatch(texto):
            campo("sha", SHA_HEX_RE.findall(m_sha[1]))
    fechar_bloco()

    # O SHA esperado não pode desambiguar um alvo curto que corresponde
    # a duas organizações ou forjas diferentes.
    if alvo[3] and combinar([pr for pr, _, _ in declaracoes]) is None:
        conflito = "pr_ambigua"

    por_versao: dict[int | None, list[tuple[Identidade, str]]] = {}
    for identidade, sha, versao in declaracoes:
        grupo = por_versao.setdefault(versao, [])
        for outra, anterior in grupo:
            if not prs_conflitam(identidade, outra) and not sha_match(sha, [anterior]):
                conflito = conflito or "sha_ambiguo"
                break
        grupo.append((identidade, sha))

    # Sem versão, o SHA precisa concordar com alguma entrega da mesma PR.
    for identidade, sha in por_versao.get(None, []):
        versionados = [s for outra, s, v in declaracoes if v is not None and not prs_conflitam(identidade, outra)]
        if versionados and not sha_match(sha, versionados):
            conflito = conflito or "sha_ambiguo"

    pares = [(sha, versao) for _, sha, versao in declaracoes]
    versao_final = versoes_fallback[0] if versoes_fallback else None
    return pares, versao_final, outra_pr_textual and not encontrou_alvo, versao_invalida, conflito


def tem_evidencia_preenchida(linhas: list[str]) -> bool:
    # 1. Campo explícito preenchido com valor real concluído (não vazio nem placeholder/em andamento)
    for ln in linhas:
        m = CAMPO_EVIDENCIA_RE.match(ln)
        if m:
            val = m.group(1).strip(" `*-_")
            if val and not contem_marcador_incompleto(val):
                return True
    # 2. Seção ## Evidências / ## Testes / ... com pelo menos 1 linha de conteúdo real concluído
    # (incluindo conteúdo dentro de subseções ### pertencentes à mesma seção).
    # S1 R4: texto de execução em andamento ("Testes ainda em andamento.") NÃO conta como evidência concluída!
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
        if nivel_secao > 0 and st and not st.startswith("<!--") and not contem_marcador_incompleto(st):
            return True
    return False


def main() -> None:
    p = argparse.ArgumentParser(add_help=True)
    p.add_argument("--arquivo", required=True, help="caminho do relatório")
    p.add_argument("--sha", default="", help="SHA esperado da rodada (7 a 40 hex)")
    p.add_argument("--rodada", type=int, default=0, help="número da rodada esperada (>= 1)")
    p.add_argument("--pr", help="PR/MR alvo (URL, [org/]repo#num ou [grupo/]repo!num)")
    p.add_argument("--repo", default="", help="repositório alvo (ex.: orq) para vincular SHA na tabela")
    p.add_argument("--inicio-epoch", type=int, default=0, help="epoch mínimo de modificação do relatório")
    try:
        args = p.parse_args()
    except SystemExit as exc:
        if exc.code == 0:
            sys.exit(0)
        emit({"valido": False, "motivo": "uso_invalido"}, 2)

    alvo = referencia(args.pr) if args.pr is not None else VAZIA
    if args.pr is not None and (not alvo or not alvo[2] or not alvo[3]):
        emit({"valido": False, "motivo": "pr_esperada_invalida"}, 2)
    if args.repo:
        repo = referencia(args.repo, coluna_repo=True)
        if not repo or repo[3] or prs_conflitam(alvo, repo):
            emit({"valido": False, "motivo": "repo_esperado_invalido"}, 2)
        alvo = combinar([alvo, repo])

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
    except (OSError, UnicodeError) as exc:
        emit({"valido": False, "motivo": "ilegivel", "erro": str(exc)}, 1)

    linhas_raw = texto.splitlines()
    linhas = [ln.strip() for ln in linhas_raw if ln.strip()]
    if len(linhas) < 3:
        emit({"valido": False, "motivo": "incompleto", "detalhe": "conteúdo insuficiente"}, 1)

    if LINHA_INCOMPLETA_RE.search(texto):
        emit({"valido": False, "motivo": "incompleto", "detalhe": "marcador de incompleto encontrado"}, 1)

    for m in CAMPO_INCOMPLETO_RE.finditer(texto):
        val = m.group(1).strip()
        if not val or contem_marcador_incompleto(val):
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

    pares_encontrados, versao_fallback, pr_textual_divergente, versao_invalida, conflito_identidade = extrair_shas_e_versao_entrega(
        linhas_raw, alvo
    )
    shas_encontrados = [s for s, _ in pares_encontrados]
    if conflito_identidade:
        emit(
            {
                "valido": False,
                "motivo": conflito_identidade,
                "pr_esperada": args.pr or args.repo,
                "sha_esperado": args.sha,
            },
            1,
        )
    if pr_textual_divergente:
        emit(
            {
                "valido": False,
                "motivo": "pr_divergente",
                "pr_esperada": args.pr or args.repo,
            },
            1,
        )
    if versao_invalida:
        emit(
            {
                "valido": False,
                "motivo": "versao_invalida",
                "detalhe": "versão explícita inválida (deve ser inteiro >= 1)",
            },
            1,
        )
    if (args.pr or args.sha) and not shas_encontrados:
        emit({"valido": False, "motivo": "sha_ausente", "sha_esperado": args.sha}, 1)
    sha_ok = None
    versao_encontrada = versao_fallback
    if args.sha:
        esp = args.sha.strip().lower()
        casados_pares: list[tuple[str, int | None]] = []
        for cand_sha, cand_ver in pares_encontrados:
            cl = cand_sha.lower()
            if cl == esp or cl.startswith(esp) or esp.startswith(cl):
                casados_pares.append((cl, cand_ver))
        if not casados_pares:
            emit(
                {
                    "valido": False,
                    "motivo": "sha_divergente",
                    "sha_esperado": args.sha,
                    "shas_encontrados": sorted(set(shas_encontrados))[:5],
                },
                1,
            )
        # S1 R8: resolução independente de ordem — se o mesmo (PR, SHA) aparece com versões
        # conflitantes (ex.: v1 e v3), rejeita como ambíguo em vez de escolher a 1ª linha!
        versoes_distintas = sorted({v for _, v in casados_pares if v is not None})
        tem_sem_versao = any(v is None for _, v in casados_pares)
        if len(versoes_distintas) > 1 or (len(versoes_distintas) == 1 and tem_sem_versao):
            emit(
                {
                    "valido": False,
                    "motivo": "versao_ambigua",
                    "sha_esperado": args.sha,
                    "versoes_encontradas": versoes_distintas,
                },
                1,
            )
        sha_ok = casados_pares[0][0]
        versao_encontrada = versoes_distintas[0] if versoes_distintas else None
    elif pares_encontrados:
        versoes_distintas = sorted({v for _, v in pares_encontrados if v is not None})
        if len(versoes_distintas) > 1:
            emit(
                {
                    "valido": False,
                    "motivo": "versao_ambigua",
                    "versoes_encontradas": versoes_distintas,
                },
                1,
            )
        versao_encontrada = versoes_distintas[0] if versoes_distintas else versao_fallback

    payload_ok: dict = {
        "valido": True,
        "motivo": "ok",
        "arquivo": str(arq),
        "sha_encontrado": sha_ok or (shas_encontrados[0] if shas_encontrados else None),
        "rodada_encontrada": args.rodada if args.rodada > 0 else (rodadas_encontradas[0] if rodadas_encontradas else None),
    }
    if versao_encontrada is not None:
        payload_ok["versao_encontrada"] = versao_encontrada
    emit(payload_ok, 0)


if __name__ == "__main__":
    main()
