#!/usr/bin/env python3
"""Valida o relatório de entrega de um worker por identidade de entrega (rodada, SHA, completude e data) (US #145).

Uso:
  validar-relatorio.py --arquivo <caminho> [--sha <sha>] [--rodada <n>] [--pr <pr>] [--repo <repo>] [--inicio-epoch <ts>]

Regras (S1 — R4):
- Extrai rodada apenas de cabeçalho/metadado explícito de entrega (`Rodada: N`, `- **Rodada:** N`,
  ou título H1 `# ... R<N>`), ignorando linhas de base ou histórico.
- Extrai SHA apenas de campos explícitos de entrega (`SHA:`, `SHA Head:`, `Commit:`) ou, em tabelas
  Markdown, EXCLUSIVAMENTE das colunas de entrega (`SHA`, `SHA Head`, `Commit`, `Head`), ignorando
  colunas de `Base` / `Anterior` / `Origin`. Quando `--pr` ou `--repo` é informado, vincula o SHA
  estritamente à linha da PR/repositório alvo (impedindo que o SHA de outra PR libere a entrega).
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

PR_URL_RE = re.compile(
    r"(?i)https?://([^/\s]+)/((?:[^/\s]+/)*)([^/\s]+)/(?:pull|-/merge_requests)/([0-9]+)"
)
PR_CURTA_RE = re.compile(r"(?i)(?:^|[^a-z0-9_/-])([a-z0-9_.-]+)#([0-9]+)\b")
PR_FIELD_RE = re.compile(
    r"(?i)^\s*[-*]?\s*(?:\*\*)?(?:pr|mr|pull\s*request|merge\s*request)(?:\*\*)?\s*[:=-]\s*(.+)$"
)
VERSAO_FIELD_ANY_RE = re.compile(
    r"(?i)^\s*[-*]?\s*(?:\*\*)?(?:vers[ãa]o|version)(?:\*\*)?\s*[:=-]\s*(.+)$"
)
VERSAO_FIELD_RE = re.compile(
    r"(?i)^\s*[-*]?\s*(?:\*\*)?(?:vers[ãa]o|version)(?:\*\*)?\s*[:=-]\s*v?([0-9]+)\s*$"
)
COL_SHA_RE = re.compile(
    r"(?i)^(?:sha|commit|head)(?:\s+(?:head|atual|da\s+entrega|da\s+rodada|de\s+entrega))?(?:\s*\([^)]*\))?$"
)
COL_VER_RE = re.compile(
    r"(?i)^(?:vers[ãa]o|version)(?:\s+(?:da\s+entrega|atual|de\s+entrega))?$"
)
COL_ID_RE = re.compile(
    r"(?i)^(?:reposit[oó]rio|repo|pr|mr|pull\s*request|merge\s*request|projeto|pr/mr|repo/pr)$"
)
CELULA_VERSAO_RE = re.compile(r"(?i)^v?([0-9]+)$")


def contem_marcador_incompleto(texto: str) -> bool:
    limpo = NEGACAO_INCOMPLETO_RE.sub(" ", texto)
    return bool(INCOMPLETO_VALOR_RE.search(limpo))


def canonicalizar_host(host: str) -> str:
    """S1/O10 R12: host da forja em minúsculas, sem a porta padrão (:443 ou :80)."""
    h = host.strip().lower()
    for porta in (":443", ":80"):
        if h.endswith(porta):
            h = h[: -len(porta)]
    return h


NUMERO_PR_CELULA_RE = re.compile(r"^#?([0-9]+)$")


def extrair_pr_alvo(pr_spec: str) -> tuple[str, str, str, str]:
    """Retorna (host, org, repo, num) normalizados em minúsculas."""
    s = pr_spec.strip().lower()
    if not s:
        return ("", "", "", "")
    m = PR_URL_RE.search(s)
    if m:
        host = canonicalizar_host(m.group(1))
        org = m.group(2).strip("/").lower()
        return (host, org, m.group(3).lower(), m.group(4))
    m2 = PR_CURTA_RE.search(s)
    if m2:
        return ("", "", m2.group(1).lower(), m2.group(2))
    return ("", "", "", "")


def pr_casa(cand: tuple[str, str, str, str], alvo: tuple[str, str, str, str]) -> bool:
    c_host, c_org, c_repo, c_num = cand
    a_host, a_org, a_repo, a_num = alvo
    if not c_repo and c_num and a_num and not c_host and not c_org:
        # S1 R12: célula só com o número ("#76" ou "76") casa apenas pelo número; o conflito com
        # outra coluna de identidade da mesma linha é tratado à parte (pr_ambigua).
        return c_num == a_num
    if not c_repo or not c_num or not a_repo or not a_num:
        return False
    if c_repo != a_repo or c_num != a_num:
        return False
    if a_host and c_host and c_host != a_host:
        return False
    if a_org and c_org and c_org != a_org:
        return False
    return True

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


def prs_conflitam(a: tuple[str, str, str, str], b: tuple[str, str, str, str]) -> bool:
    """Retorna True se duas identidades de PR/repositório na mesma linha são incompatíveis."""
    h1, o1, r1, n1 = a
    h2, o2, r2, n2 = b
    if h1 and h2 and h1 != h2:
        return True
    if o1 and o2 and o1 != o2:
        return True
    if r1 and r2 and r1 != r2:
        return True
    if n1 and n2 and n1 != n2:
        return True
    return False


def shas_conflitam(shas: list[str]) -> bool:
    """Retorna True se uma mesma linha declara dois SHAs incompatíveis (nenhum é prefixo do outro)."""
    unicos: list[str] = []
    for s in shas:
        sl = s.lower()
        if sl not in unicos:
            unicos.append(sl)
    for i in range(len(unicos)):
        for j in range(i + 1, len(unicos)):
            a, b = unicos[i], unicos[j]
            if not (a.startswith(b) or b.startswith(a)):
                return True
    return False


def extrair_shas_e_versao_entrega(
    linhas: list[str], pr_alvo: str = "", repo_alvo: str = ""
) -> tuple[list[tuple[str, int | None]], int | None, bool, bool, str | None]:
    """Retorna (pares_(sha, versao), versao_fallback, pr_textual_divergente, versao_invalida, conflito_identidade)."""
    alvo_tuple = extrair_pr_alvo(pr_alvo)
    alvo_host, alvo_org, alvo_repo, alvo_num = alvo_tuple
    if not alvo_repo and repo_alvo:
        alvo_repo = repo_alvo.strip().lower()

    encontrados_pares: list[tuple[str, int | None]] = []
    versoes_fallback: list[int] = []
    versao_invalida = False
    conflito_identidade: str | None = None
    prs_textuais: list[tuple[str, str, str, str]] = []
    pr_corrente: tuple[str, str, str, str] | None = None
    ver_corrente: int | None = None
    versoes_bloco: list[int] = []
    shas_bloco: dict[int | None, list[str]] = {}
    ultimo_idx_bloco: int = -1

    cols_sha: list[int] | None = None
    cols_id: list[int] = []
    cols_ver: list[int] = []
    # Cada linha: (id_cands, id_txt, pr_conflito_ln, shas_ln, sha_conflito_ln, vers_ln, ver_inv)
    linhas_tabela_atual: list[tuple[list[tuple[str, str, str, str]], str, bool, list[str], bool, list[int], bool]] = []

    def pr_bloco_casa_alvo(pr_cand: tuple[str, str, str, str] | None) -> bool:
        if not (alvo_repo or alvo_num):
            return True
        if pr_cand is None:
            return True
        if alvo_repo and alvo_num:
            return pr_casa(pr_cand, (alvo_host, alvo_org, alvo_repo, alvo_num))
        if alvo_repo:
            return pr_cand[2] == alvo_repo
        return True

    def finalizar_tabela() -> None:
        nonlocal linhas_tabela_atual, versao_invalida, conflito_identidade
        if not linhas_tabela_atual:
            return
        if alvo_repo or alvo_num:
            casadas: list[tuple[str, int | None]] = []
            versoes_casadas: list[int] = []
            alguma_linha_identificada = False
            invalida_casada = False
            for id_cands, id_txt, pr_conflito_ln, shas_ln, sha_conflito_ln, vers_ln, ver_inv in linhas_tabela_atual:
                id_lower = id_txt.lower()
                if id_cands:
                    alguma_linha_identificada = True
                linha_casa = False
                if alvo_repo and alvo_num:
                    if any(pr_casa(c, (alvo_host, alvo_org, alvo_repo, alvo_num)) for c in id_cands):
                        linha_casa = True
                    elif not id_cands:
                        cand = extrair_pr_alvo(id_lower)
                        if cand[2] or cand[3]:
                            alguma_linha_identificada = True
                        if pr_casa(cand, (alvo_host, alvo_org, alvo_repo, alvo_num)):
                            linha_casa = True
                elif alvo_repo:
                    if any(c[2] == alvo_repo for c in id_cands) or re.search(
                        rf"(?i)(?:^|[^a-z0-9_-]){re.escape(alvo_repo)}(?:$|[^a-z0-9_-])", id_lower
                    ):
                        linha_casa = True
                        alguma_linha_identificada = True
                if linha_casa:
                    if pr_conflito_ln:
                        conflito_identidade = conflito_identidade or "pr_ambigua"
                        continue
                    if sha_conflito_ln:
                        conflito_identidade = conflito_identidade or "sha_ambiguo"
                        continue
                    for s in shas_ln:
                        if vers_ln:
                            for vv in vers_ln:
                                casadas.append((s, vv))
                        else:
                            casadas.append((s, None))
                    versoes_casadas.extend(vers_ln)
                    if ver_inv:
                        invalida_casada = True
            if alguma_linha_identificada:
                encontrados_pares.extend(casadas)
                versoes_fallback.extend(versoes_casadas)
                if invalida_casada:
                    versao_invalida = True
            else:
                for _, _, pr_conflito_ln, shas_ln, sha_conflito_ln, vers_ln, ver_inv in linhas_tabela_atual:
                    if pr_conflito_ln:
                        conflito_identidade = conflito_identidade or "pr_ambigua"
                        continue
                    if sha_conflito_ln:
                        conflito_identidade = conflito_identidade or "sha_ambiguo"
                        continue
                    for s in shas_ln:
                        if vers_ln:
                            for vv in vers_ln:
                                encontrados_pares.append((s, vv))
                        else:
                            encontrados_pares.append((s, None))
                    versoes_fallback.extend(vers_ln)
                    if ver_inv:
                        versao_invalida = True
        else:
            for _, _, pr_conflito_ln, shas_ln, sha_conflito_ln, vers_ln, ver_inv in linhas_tabela_atual:
                if pr_conflito_ln:
                    conflito_identidade = conflito_identidade or "pr_ambigua"
                    continue
                if sha_conflito_ln:
                    conflito_identidade = conflito_identidade or "sha_ambiguo"
                    continue
                for s in shas_ln:
                    if vers_ln:
                        for vv in vers_ln:
                            encontrados_pares.append((s, vv))
                    else:
                        encontrados_pares.append((s, None))
                versoes_fallback.extend(vers_ln)
                if ver_inv:
                    versao_invalida = True
        linhas_tabela_atual = []

    for ln in linhas:
        st = ln.strip()
        if "|" in st and st.startswith("|"):
            celulas = split_celulas_tabela(st)
            if all(set(c.replace("-", "").replace(":", "").strip()) == set() for c in celulas if c):
                continue
            if cols_sha is None:
                indices = []
                id_indices = []
                ver_indices = []
                for idx, col in enumerate(celulas):
                    cl = col.strip("`* ").lower()
                    if any(b in cl for b in ("base", "anterior", "origin", "merge-base")):
                        continue
                    if len(cl) <= 25 and COL_SHA_RE.fullmatch(cl):
                        indices.append(idx)
                    elif len(cl) <= 20 and COL_VER_RE.fullmatch(cl):
                        ver_indices.append(idx)
                    elif len(cl) <= 25 and COL_ID_RE.fullmatch(cl):
                        id_indices.append(idx)
                if indices:
                    cols_sha = indices
                    cols_id = id_indices
                    cols_ver = ver_indices
                continue
            shas_ln: list[str] = []
            for idx in cols_sha:
                if idx < len(celulas):
                    for m in SHA_HEX_RE.finditer(celulas[idx]):
                        shas_ln.append(m.group(1).lower())
            # S1 R10: coleta TODAS as colunas equivalentes de versão na linha (ex.: Versão e Version)
            # sem interromper no primeiro valor, detectando conflitos (1/3 ou 3/1) independentemente da ordem!
            vers_ln: list[int] = []
            ver_inv = False
            for idx in cols_ver:
                if idx < len(celulas):
                    cel_limpa = celulas[idx].strip("`* ")
                    if not cel_limpa or cel_limpa in ("-", "—", "n/a", "N/A"):
                        continue
                    mv = CELULA_VERSAO_RE.fullmatch(cel_limpa)
                    if mv:
                        try:
                            v_int = int(mv.group(1))
                            if v_int >= 1:
                                vers_ln.append(v_int)
                            else:
                                ver_inv = True
                        except ValueError:
                            ver_inv = True
                    else:
                        ver_inv = True
            # S1 R11: extrai identidades por coluna separadamente (ex.: PR | Pull Request)
            # e detecta conflito entre colunas equivalentes de PR ou SHA independentemente da ordem!
            id_cands: list[tuple[str, str, str, str]] = []
            for idx in cols_id:
                if idx < len(celulas):
                    cel_id = celulas[idx].strip("`* ")
                    if not cel_id:
                        continue
                    m_num = NUMERO_PR_CELULA_RE.fullmatch(cel_id)
                    if m_num:
                        # S1 R12: número isolado ("#77" ou "77") numa coluna de PR é identidade comparável.
                        id_cands.append(("", "", "", m_num.group(1)))
                        continue
                    cand_cel = extrair_pr_alvo(cel_id)
                    if cand_cel[2] or cand_cel[3]:
                        id_cands.append(cand_cel)
                    else:
                        # Coluna "Repositório" (ex.: BasisTI/orq ou orq) sem número de PR
                        m_repo = re.fullmatch(r"(?:([a-zA-Z0-9_.-]+)/)?([a-zA-Z0-9_.-]+)", cel_id)
                        if m_repo:
                            org_c = (m_repo.group(1) or "").lower()
                            repo_c = m_repo.group(2).lower()
                            if repo_c not in ("-", "n/a", "draft", "open"):
                                id_cands.append(("", org_c, repo_c, ""))
            pr_conflito_ln = False
            for i_c in range(len(id_cands)):
                for j_c in range(i_c + 1, len(id_cands)):
                    if prs_conflitam(id_cands[i_c], id_cands[j_c]):
                        pr_conflito_ln = True
                        break
                if pr_conflito_ln:
                    break
            sha_conflito_ln = shas_conflitam(shas_ln)
            id_txt = " ".join(celulas[i] for i in cols_id if i < len(celulas))
            linhas_tabela_atual.append((id_cands, id_txt, pr_conflito_ln, shas_ln, sha_conflito_ln, vers_ln, ver_inv))
            continue
        else:
            if cols_sha is not None:
                finalizar_tabela()
            cols_sha = None
            cols_id = []
            cols_ver = []

        if BASE_OU_HISTORICO_RE.search(ln):
            continue
        m_pr = PR_FIELD_RE.match(ln)
        if m_pr:
            cand_txt = extrair_pr_alvo(m_pr.group(1))
            if cand_txt[2] and cand_txt[3]:
                prs_textuais.append(cand_txt)
                pr_corrente = cand_txt
                ver_corrente = None
                versoes_bloco = []
                shas_bloco = {}
                ultimo_idx_bloco = -1
        m_ver_any = VERSAO_FIELD_ANY_RE.match(ln)
        if m_ver_any:
            m_ver = VERSAO_FIELD_RE.match(ln)
            if m_ver:
                v_int = int(m_ver.group(1))
                if v_int >= 1:
                    ver_corrente = v_int
                    if pr_bloco_casa_alvo(pr_corrente):
                        versoes_bloco.append(v_int)
                        versoes_fallback.append(v_int)
                        if ultimo_idx_bloco >= 0:
                            s_ant, v_ant = encontrados_pares[ultimo_idx_bloco]
                            if v_ant is None:
                                encontrados_pares[ultimo_idx_bloco] = (s_ant, v_int)
                            elif v_ant != v_int:
                                # S1 R9: registra o conflito no bloco textual (independente da ordem 1/3 ou 3/1)!
                                encontrados_pares.append((s_ant, v_int))
                elif pr_bloco_casa_alvo(pr_corrente):
                    versao_invalida = True
            elif pr_bloco_casa_alvo(pr_corrente):
                versao_invalida = True
        m_field = SHA_FIELD_RE.match(ln)
        if m_field:
            if pr_bloco_casa_alvo(pr_corrente):
                # S1 R12: dois SHAs incompatíveis no mesmo bloco textual da mesma PR (na mesma linha ou em
                # linhas "SHA:" diferentes) tornam a identidade da entrega ambígua, em qualquer ordem.
                # Linhas com versões distintas no mesmo bloco (histórico versionado) não conflitam entre si.
                shas_linha = [m.group(1).lower() for m in SHA_HEX_RE.finditer(m_field.group(1))]
                ja_na_versao = shas_bloco.setdefault(ver_corrente, [])
                if shas_conflitam(ja_na_versao + shas_linha):
                    conflito_identidade = conflito_identidade or "sha_ambiguo"
                ja_na_versao.extend(shas_linha)
                for m in SHA_HEX_RE.finditer(m_field.group(1)):
                    sha_val = m.group(1).lower()
                    if len(set(versoes_bloco)) > 1:
                        for vb in sorted(set(versoes_bloco)):
                            encontrados_pares.append((sha_val, vb))
                    else:
                        encontrados_pares.append((sha_val, ver_corrente))
                    ultimo_idx_bloco = len(encontrados_pares) - 1

    if cols_sha is not None:
        finalizar_tabela()

    # S1 R6/R7/R8: se o relatório textual declara explicitamente PR(s) e --pr/--repo alvo foi informado,
    # mas NENHUMA das PRs declaradas corresponde ao alvo (incluindo host/org/repo/num), rejeita por pr_divergente!
    pr_textual_divergente = False
    if prs_textuais and (alvo_repo or alvo_num):
        if alvo_repo and alvo_num:
            if not any(pr_casa(c, (alvo_host, alvo_org, alvo_repo, alvo_num)) for c in prs_textuais):
                pr_textual_divergente = True
        elif alvo_repo:
            if not any(c[2] == alvo_repo for c in prs_textuais):
                pr_textual_divergente = True

    # S1 R12: com PR/repositório alvo, um SHA declarado sem versão (tabela sem coluna de versão ou bloco
    # textual sem "Versão:") que contradiz outro SHA da mesma PR, em qualquer fonte e ordem, é ambíguo.
    # Linhas versionadas distintas (v1 e v2 em linhas próprias) continuam sendo histórico válido.
    if (alvo_repo or alvo_num) and not conflito_identidade:
        sem_versao = [sv for sv, vv in encontrados_pares if vv is None]
        com_versao = [sv for sv, vv in encontrados_pares if vv is not None]
        if shas_conflitam(sem_versao):
            conflito_identidade = "sha_ambiguo"
        elif sem_versao and com_versao:
            for sv in sem_versao:
                if all(shas_conflitam([sv, w]) for w in com_versao):
                    conflito_identidade = "sha_ambiguo"
                    break

    versao_final = versoes_fallback[0] if versoes_fallback else None
    return (encontrados_pares, versao_final, pr_textual_divergente, versao_invalida, conflito_identidade)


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
        if nivel_secao > 0 and st and not st.startswith("<!--"):
            if not contem_marcador_incompleto(st):
                return True
    return False


def main() -> None:
    p = argparse.ArgumentParser(add_help=True)
    p.add_argument("--arquivo", required=True, help="caminho do relatório")
    p.add_argument("--sha", default="", help="SHA esperado da rodada (7 a 40 hex)")
    p.add_argument("--rodada", type=int, default=0, help="número da rodada esperada (>= 1)")
    p.add_argument("--pr", default="", help="PR/MR alvo (URL ou repo#num) para vincular SHA na tabela")
    p.add_argument("--repo", default="", help="repositório alvo (ex.: orq) para vincular SHA na tabela")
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
        linhas_raw, pr_alvo=args.pr, repo_alvo=args.repo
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
    sha_ok = None
    versao_encontrada = versao_fallback
    if args.sha:
        if not shas_encontrados:
            emit({"valido": False, "motivo": "sha_ausente", "sha_esperado": args.sha}, 1)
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
