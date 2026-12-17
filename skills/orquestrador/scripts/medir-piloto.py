#!/usr/bin/env python3
"""Mede tempo, rodadas, devoluções, recorrências e qualidade no piloto de revisão antecipada (US orq #155).

Ferramenta de leitura independente. Não altera a API nem o banco da Central (`orq`).
Lê saídas JSON de `orq metricas`, `orq us recorrencia` e `orq diario` (de arquivos ou por
consulta exclusivamente de leitura via CLI `orq`) e combina com registros complementares
(JSON estruturado e/ou cabeçalho delimitado de `contrato-comportamento.md`).

Uso:
  medir-piloto.py --metricas <arq.json> [...] [--diario <arq.json> ...] [--recorrencia <arq.json> ...]
                  [--complemento <arq.json> ...] [--contrato-comportamento <arq.md> ...]
                  [--onda <id> ...] [--us <projeto/ref> ...] [--projeto <slug> ...]
                  [--fluxo <direto|roteiro|antecipado>] [--complexidade <simples|media|alta>]
                  [--formato markdown|json] [--saida-md <arq>] [--saida-json <arq>]
                  [--coletar-orq] [--orq-bin <caminho>]

Códigos de saída:
  0  medição gerada com sucesso
  2  erro de uso ou entrada inválida (ex.: timestamp sem fuso, valor fora do domínio)
  3  erro ao consultar a CLI `orq` em modo somente leitura
"""

from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import statistics
import subprocess
import sys
import unicodedata
from datetime import datetime, timezone
from pathlib import Path
from typing import Any
from urllib.parse import urlsplit

COMPLEXIDADES_VALIDAS = ("simples", "media", "alta")
FLUXOS_VALIDOS = ("direto", "roteiro", "antecipado")
META_AMOSTRA_PILOTO = 5
HIPOTESE_MEDIANA_MAX_RODADAS = 4

RFC3339_RE = re.compile(
    r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?(?:Z|[+-]\d{2}:\d{2})$"
)
US_PAR_RE = re.compile(
    r"^\s*([a-z0-9][a-z0-9._-]*)\s*(?:/|#|\s+#)\s*(?:tg-)?([0-9]+)\s*$", re.IGNORECASE
)
CAMPO_CONTRATO_RE = re.compile(
    r"^\s*(?:[-*]\s*)?(?:\*\*)?([^:*#][^:]*?)(?:\*\*)?\s*:\s*(?:\*\*)?\s*(.*?)\s*$"
)
CERCA_YAML_INICIO_RE = re.compile(r"^\s*```(?:ya?ml)?\s*$", re.IGNORECASE)
CERCA_FIM_RE = re.compile(r"^\s*```\s*$")
PR_URL_EXTRATOR_RE = re.compile(r"https?://[^\s)\]>\"'`]+", re.IGNORECASE)

CHAVES_CONTRATO_MAPA = {
    "onda": "onda",
    "us": "us",
    "story": "us",
    "ciclo": "ciclo",
    "complexidade": "complexidade",
    "fluxo": "fluxo",
    "inicio": "inicio",
    "inicio analise": "inicio",
    "inicio da analise": "inicio",
    "inicio analise antecipada": "inicio",
    "inicio da analise antecipada": "inicio",
    "fim": "fim",
    "fim analise": "fim",
    "fim da analise": "fim",
    "fim analise antecipada": "fim",
    "fim da analise antecipada": "fim",
    "executor": "executor",
    "revisor": "revisor",
    "pr": "pr",
    "mr": "pr",
    "prs": "pr",
    "mrs": "pr",
    "pull request": "pr",
    "merge request": "pr",
}


class ErroEntrada(ValueError):
    """Erro de validação de entrada ou contrato."""


def normalizar_chave(texto: str) -> str:
    sem_acento = "".join(
        c for c in unicodedata.normalize("NFKD", texto) if not unicodedata.combining(c)
    )
    return re.sub(r"\s+", " ", sem_acento.strip().lower())


def normalizar_complexidade(valor: str | None) -> str | None:
    if valor is None:
        return None
    norm = normalizar_chave(str(valor))
    if not norm or norm == "desconhecida":
        return None
    if norm not in COMPLEXIDADES_VALIDAS:
        raise ErroEntrada(
            f"complexidade inválida {valor!r}: use {', '.join(COMPLEXIDADES_VALIDAS)}"
        )
    return norm


def normalizar_fluxo(valor: str | None) -> str | None:
    if valor is None:
        return None
    norm = normalizar_chave(str(valor))
    if not norm or norm == "desconhecido":
        return None
    if norm not in FLUXOS_VALIDOS:
        raise ErroEntrada(f"fluxo inválido {valor!r}: use {', '.join(FLUXOS_VALIDOS)}")
    return norm


def normalizar_us(valor: str, projeto_padrao: str | None = None) -> str:
    bruto = valor.strip().strip("`")
    m = US_PAR_RE.match(bruto)
    if m:
        return f"{m.group(1).lower()}/{int(m.group(2))}"
    if projeto_padrao:
        m_num = re.match(r"^(?:tg-|#)?([0-9]+)$", bruto, re.IGNORECASE)
        if m_num:
            return f"{projeto_padrao.strip().lower()}/{int(m_num.group(1))}"
    raise ErroEntrada(
        f"identificador de US inválido {valor!r}: use '<projeto>/<ref>' ou '<projeto> #<ref>'"
    )


def parse_rfc3339(valor: str, campo: str) -> datetime:
    texto = valor.strip().strip("`")
    if not RFC3339_RE.match(texto):
        raise ErroEntrada(
            f"campo {campo!r} com data/hora inválida {valor!r}: exija RFC3339 com fuso (ex.: 2026-12-17T10:00:00-03:00 ou ...Z)"
        )
    iso = texto[:-1] + "+00:00" if texto.endswith("Z") else texto
    dt = datetime.fromisoformat(iso)
    if dt.tzinfo is None:
        raise ErroEntrada(f"campo {campo!r} sem fuso horário: {valor!r}")
    return dt


def canonicalizar_pr_url(url: str) -> str:
    bruto = url.strip().strip("<>`")
    if not bruto:
        return ""
    partes = urlsplit(bruto)
    if not partes.scheme or not partes.netloc:
        return bruto.lower().rstrip("/")
    host = partes.hostname.lower().rstrip(".") if partes.hostname else ""
    porta = partes.port
    if porta and porta not in (80, 443):
        netloc = f"{host}:{porta}"
    else:
        netloc = host
    caminho = partes.path.rstrip("/").lower()
    return f"https://{netloc}{caminho}"


def extrair_prs_texto(valor: str) -> list[str]:
    urls: list[str] = []
    vistos: set[str] = set()
    for bruto in PR_URL_EXTRATOR_RE.findall(valor):
        c = canonicalizar_pr_url(bruto.rstrip(".,;"))
        if c and c not in vistos:
            vistos.add(c)
            urls.append(c)
    return urls


def uniao_intervalos_segundos(intervalos: list[tuple[datetime, datetime]]) -> int | None:
    if not intervalos:
        return None
    normalizados = []
    for inicio, fim in intervalos:
        ini_utc = inicio.astimezone(timezone.utc)
        fim_utc = fim.astimezone(timezone.utc)
        if fim_utc < ini_utc:
            raise ErroEntrada(
                f"intervalo inválido: fim ({fim.isoformat()}) anterior ao início ({inicio.isoformat()})"
            )
        normalizados.append((ini_utc, fim_utc))
    normalizados.sort(key=lambda par: (par[0], par[1]))
    mesclados: list[tuple[datetime, datetime]] = [normalizados[0]]
    for ini, fim in normalizados[1:]:
        ult_ini, ult_fim = mesclados[-1]
        if ini <= ult_fim:
            if fim > ult_fim:
                mesclados[-1] = (ult_ini, fim)
        else:
            mesclados.append((ini, fim))
    total = sum((fim - ini).total_seconds() for ini, fim in mesclados)
    return int(round(total))


def mediana_numerica(valores: list[int | float]) -> int | float | None:
    if not valores:
        return None
    med = statistics.median(valores)
    if isinstance(med, float) and med.is_integer():
        return int(med)
    if isinstance(med, float):
        return round(med, 2)
    return med


def ler_json(caminho: Path) -> Any:
    try:
        return json.loads(caminho.read_text(encoding="utf-8"))
    except FileNotFoundError as exc:
        raise ErroEntrada(f"arquivo não encontrado: {caminho}") from exc
    except json.JSONDecodeError as exc:
        raise ErroEntrada(f"JSON inválido em {caminho}: {exc}") from exc


def limpar_valor_contrato(bruto: str) -> str:
    val = bruto.strip()
    if len(val) >= 2 and val[0] == val[-1] and val[0] in ("'", '"', "`"):
        val = val[1:-1].strip()
    else:
        val = val.strip("`").strip()
    if val.lower() in ("null", "~"):
        return ""
    return val


def extrair_campos_linhas(linhas: list[str], caminho: Path) -> dict[str, str]:
    campos: dict[str, str] = {}
    for linha in linhas:
        strip = linha.strip()
        if not strip or strip.startswith("#"):
            continue
        m = CAMPO_CONTRATO_RE.match(linha)
        if not m:
            continue
        chave_norm = normalizar_chave(m.group(1))
        destino = CHAVES_CONTRATO_MAPA.get(chave_norm)
        if not destino:
            continue
        if destino in campos:
            raise ErroEntrada(f"campo {destino!r} repetido em {caminho}")
        campos[destino] = limpar_valor_contrato(m.group(2))
    return campos


def ler_contrato_comportamento(caminho: Path) -> dict[str, Any]:
    """Lê apenas o cabeçalho chave-valor da convenção `contrato-comportamento.md`.

    Não implementa parser genérico de Markdown nem varre o corpo do documento:
    1) aceita linhas `Chave: valor` antes da primeira seção `## `; ou
    2) se não houver campos antes da primeira seção `## `, lê exclusivamente a seção
       `## Cabeçalho...` (incluindo bloco cercado `yaml` delimitado) e para ao sair dela.
    Valida domínios fechados, exige RFC3339 com fuso em início/fim e aceita `fim` vazio
    para ciclo aberto sem inventar duração. Também lê URLs do campo `pr`/`mr` no cabeçalho.
    """
    try:
        linhas = caminho.read_text(encoding="utf-8").splitlines()
    except FileNotFoundError as exc:
        raise ErroEntrada(f"contrato-comportamento não encontrado: {caminho}") from exc

    linhas_topo: list[str] = []
    idx_h2_cabecalho: int | None = None
    for idx, linha in enumerate(linhas):
        strip = linha.strip()
        if strip.startswith("## "):
            if normalizar_chave(strip[3:]).startswith("cabecalho"):
                idx_h2_cabecalho = idx
            break
        if strip.startswith("# "):
            continue
        linhas_topo.append(linha)

    campos = extrair_campos_linhas(linhas_topo, caminho)

    if not campos:
        if idx_h2_cabecalho is None:
            for idx, linha in enumerate(linhas):
                strip = linha.strip()
                if strip.startswith("## ") and normalizar_chave(strip[3:]).startswith("cabecalho"):
                    idx_h2_cabecalho = idx
                    break
        if idx_h2_cabecalho is not None:
            bloco_secao: list[str] = []
            bloco_yaml: list[str] = []
            em_yaml = False
            viu_yaml = False
            for linha in linhas[idx_h2_cabecalho + 1 :]:
                strip = linha.strip()
                if not em_yaml and strip.startswith("## "):
                    break
                if not em_yaml and CERCA_YAML_INICIO_RE.match(linha):
                    em_yaml = True
                    viu_yaml = True
                    continue
                if em_yaml:
                    if CERCA_FIM_RE.match(linha):
                        break
                    bloco_yaml.append(linha)
                else:
                    bloco_secao.append(linha)
            campos = extrair_campos_linhas(
                bloco_yaml if viu_yaml else bloco_secao, caminho
            )

    obrigatorios = ("onda", "us", "ciclo", "complexidade", "fluxo")
    faltando = [k for k in obrigatorios if not campos.get(k)]
    if faltando:
        raise ErroEntrada(
            f"contrato-comportamento {caminho} sem campos obrigatórios: {', '.join(faltando)}"
        )

    try:
        onda_id = int(campos["onda"])
        ciclo = int(campos["ciclo"])
    except ValueError as exc:
        raise ErroEntrada(
            f"onda/ciclo devem ser inteiros em {caminho}: onda={campos['onda']!r}, ciclo={campos['ciclo']!r}"
        ) from exc
    if onda_id <= 0 or ciclo <= 0:
        raise ErroEntrada(f"onda/ciclo devem ser positivos em {caminho}")

    us = normalizar_us(campos["us"])
    complexidade = normalizar_complexidade(campos["complexidade"])
    fluxo = normalizar_fluxo(campos["fluxo"])

    inicio_raw = campos.get("inicio") or ""
    fim_raw = campos.get("fim") or ""
    analise_intervalo = None
    if fim_raw and not inicio_raw:
        raise ErroEntrada(
            f"contrato-comportamento {caminho}: fim informado sem início (com fuso RFC3339)"
        )
    if inicio_raw:
        dt_ini = parse_rfc3339(inicio_raw, "inicio")
        if fim_raw:
            dt_fim = parse_rfc3339(fim_raw, "fim")
            if dt_fim < dt_ini:
                raise ErroEntrada(
                    f"contrato-comportamento {caminho}: fim anterior ao início"
                )
            analise_intervalo = {"inicio": inicio_raw, "fim": fim_raw}
        else:
            analise_intervalo = {"inicio": inicio_raw, "fim": None}

    registro: dict[str, Any] = {
        "onda_id": onda_id,
        "us": us,
        "ciclo": ciclo,
        "complexidade": complexidade,
        "fluxo": fluxo,
        "origem": str(caminho),
    }
    if analise_intervalo:
        registro["analise_antecipada"] = analise_intervalo
    papeis: dict[str, str] = {}
    if campos.get("executor"):
        papeis["executor"] = campos["executor"]
    if campos.get("revisor"):
        papeis["revisor"] = campos["revisor"]
    if papeis:
        registro["papeis"] = papeis
    if campos.get("pr"):
        prs = extrair_prs_texto(campos["pr"])
        if prs:
            registro["prs"] = prs
    return registro


def parse_intervalos_lista(itens: Any, campo: str) -> list[tuple[datetime, datetime]]:
    if not itens:
        return []
    if not isinstance(itens, list):
        raise ErroEntrada(f"campo {campo!r} deve ser uma lista de intervalos {{inicio, fim}}")
    saida: list[tuple[datetime, datetime]] = []
    for idx, item in enumerate(itens):
        if not isinstance(item, dict) or "inicio" not in item or "fim" not in item:
            raise ErroEntrada(f"item {idx} de {campo!r} precisa de 'inicio' e 'fim'")
        ini = parse_rfc3339(str(item["inicio"]), f"{campo}[{idx}].inicio")
        fim = parse_rfc3339(str(item["fim"]), f"{campo}[{idx}].fim")
        if fim < ini:
            raise ErroEntrada(f"item {idx} de {campo!r}: fim anterior ao início")
        saida.append((ini, fim))
    return saida


def executar_orq_leitura(orq_bin: str, args: list[str]) -> Any:
    cmd = [orq_bin, *args, "--output", "json"]
    try:
        proc = subprocess.run(cmd, check=False, capture_output=True, text=True)
    except FileNotFoundError as exc:
        raise RuntimeError(f"binário orq não encontrado: {orq_bin}") from exc
    if proc.returncode != 0:
        detalhe = proc.stderr.strip() or proc.stdout.strip() or f"exit {proc.returncode}"
        raise RuntimeError(f"falha em {' '.join(cmd)}: {detalhe}")
    try:
        return json.loads(proc.stdout)
    except json.JSONDecodeError as exc:
        raise RuntimeError(f"saída JSON inválida de {' '.join(cmd)}: {exc}") from exc


def eh_retry_ci_puro(revisao: dict[str, Any]) -> bool:
    if revisao.get("resultado") != "devolvida":
        return False
    if revisao.get("causa_retorno") != "ci":
        return False
    achados = revisao.get("achados")
    if isinstance(achados, dict):
        total = (
            int(achados.get("bloqueante", 0))
            + int(achados.get("serio", 0))
            + int(achados.get("menor", 0))
        )
        return total == 0
    return False


def chave_ordenacao_revisao(rev: dict[str, Any]) -> tuple[str, str, int]:
    return (
        str(rev.get("atualizada_em") or ""),
        str(rev.get("registrada_em") or ""),
        int(rev.get("id") or 0),
    )


def carregar_complementos(
    arquivos_json: list[Path], arquivos_contrato: list[Path]
) -> dict[tuple[str, int], dict[str, Any]]:
    mapa: dict[tuple[str, int], dict[str, Any]] = {}

    def mesclar(item: dict[str, Any]) -> None:
        if "us" not in item:
            raise ErroEntrada("registro complementar sem campo 'us'")
        us = normalizar_us(str(item["us"]), item.get("projeto"))
        ciclo = int(item.get("ciclo", 1))
        if ciclo <= 0:
            raise ErroEntrada(f"ciclo inválido para {us}: {ciclo}")
        chave = (us, ciclo)
        atual = mapa.setdefault(
            chave,
            {
                "us": us,
                "ciclo": ciclo,
                "onda_id": None,
                "complexidade": None,
                "fluxo": None,
                "analise_antecipada": None,
                "papeis": {},
                "intervalos": {
                    "tempo_decorrido": [],
                    "planejamento": [],
                    "execucao": [],
                    "revisao": [],
                    "ci": [],
                    "espera_humana": [],
                    "cota": [],
                },
                "tempos_s": {},
                "defeitos_pos_aprovacao": None,
                "pos_aprovacao_verificada": False,
                "recorrencia_verificada": None,
                "regressoes_extra": 0,
                "prs_complemento": set(),
                "observacoes": [],
                "fontes": [],
            },
        )
        if item.get("onda_id") is not None:
            atual["onda_id"] = int(item["onda_id"])
        elif item.get("onda") is not None:
            atual["onda_id"] = int(item["onda"])

        if item.get("complexidade") is not None:
            atual["complexidade"] = normalizar_complexidade(item["complexidade"])
        if item.get("fluxo") is not None:
            atual["fluxo"] = normalizar_fluxo(item["fluxo"])

        analise = item.get("analise_antecipada")
        if isinstance(analise, dict) and (analise.get("inicio") or analise.get("fim")):
            ini_str = str(analise.get("inicio") or "").strip()
            fim_str = str(analise.get("fim") or "").strip()
            if fim_str and not ini_str:
                raise ErroEntrada(
                    f"analise_antecipada inválida para {us} c{ciclo}: fim informado sem inicio"
                )
            ini = parse_rfc3339(ini_str, "analise_antecipada.inicio")
            if fim_str:
                fim = parse_rfc3339(fim_str, "analise_antecipada.fim")
                if fim < ini:
                    raise ErroEntrada(
                        f"analise_antecipada com fim anterior ao início em {us} c{ciclo}"
                    )
                atual["analise_antecipada"] = {"inicio": ini_str, "fim": fim_str}
                atual["intervalos"]["planejamento"].append((ini, fim))
            else:
                atual["analise_antecipada"] = {"inicio": ini_str, "fim": None}

        papeis = item.get("papeis")
        if isinstance(papeis, dict):
            for papel_k, papel_v in papeis.items():
                if papel_v:
                    atual["papeis"][str(papel_k)] = str(papel_v)
        for papel_direto in ("executor", "revisor", "coordenador", "planejador"):
            if item.get(papel_direto):
                atual["papeis"][papel_direto] = str(item[papel_direto])

        intervalos_obj = item.get("intervalos")
        if isinstance(intervalos_obj, dict):
            for fase in atual["intervalos"]:
                if fase in intervalos_obj:
                    atual["intervalos"][fase].extend(
                        parse_intervalos_lista(intervalos_obj[fase], f"intervalos.{fase}")
                    )

        tempos_obj = item.get("tempos_s")
        if isinstance(tempos_obj, dict):
            for fase, seg in tempos_obj.items():
                if seg is not None:
                    val = int(seg)
                    if val < 0:
                        raise ErroEntrada(f"tempo negativo em tempos_s.{fase}: {val}")
                    atual["tempos_s"][str(fase)] = val

        if item.get("defeitos_pos_aprovacao") is not None:
            val_def = int(item["defeitos_pos_aprovacao"])
            if val_def < 0:
                raise ErroEntrada(f"defeitos_pos_aprovacao negativo em {us} c{ciclo}")
            atual["defeitos_pos_aprovacao"] = (
                (atual["defeitos_pos_aprovacao"] or 0) + val_def
            )
            atual["pos_aprovacao_verificada"] = True
        if item.get("pos_aprovacao_verificada") is True:
            atual["pos_aprovacao_verificada"] = True
        if isinstance(item.get("recorrencia_verificada"), bool):
            atual["recorrencia_verificada"] = item["recorrencia_verificada"]
        if item.get("regressoes_extra") is not None:
            val_reg = int(item["regressoes_extra"])
            if val_reg < 0:
                raise ErroEntrada(f"regressoes_extra negativo em {us} c{ciclo}")
            atual["regressoes_extra"] += val_reg
        if isinstance(item.get("prs"), list):
            for pr in item["prs"]:
                for c in extrair_prs_texto(str(pr)) or [canonicalizar_pr_url(str(pr))]:
                    if c:
                        atual["prs_complemento"].add(c)
        if item.get("observacao"):
            atual["observacoes"].append(str(item["observacao"]))
        if item.get("origem"):
            atual["fontes"].append(str(item["origem"]))

    for arq in arquivos_json:
        dado = ler_json(arq)
        if isinstance(dado, dict) and isinstance(dado.get("registros"), list):
            itens = dado["registros"]
        elif isinstance(dado, list):
            itens = dado
        elif isinstance(dado, dict):
            itens = [dado]
        else:
            raise ErroEntrada(f"formato de complemento inválido em {arq}")
        for it in itens:
            if not isinstance(it, dict):
                raise ErroEntrada(f"item inválido em complemento {arq}")
            copia = dict(it)
            copia.setdefault("origem", str(arq))
            mesclar(copia)

    for arq_md in arquivos_contrato:
        mesclar(ler_contrato_comportamento(arq_md))

    return mapa


def classificar_cobertura_recorrencia(
    revs: list[dict[str, Any]],
    rodadas_totais: int,
    devolucoes: int,
    achados_por_rodada: dict[int, int],
    rodadas_em_avaliacoes: set[int],
    tem_registro_recorrencia: bool,
    recorrencia_verificada: bool | None,
    regressoes_extra: int,
) -> tuple[str, bool]:
    """Invariante única de `cobertura_recorrencia` por (US, ciclo).

    Separa evidência observada (`tem_evidencia_observada`) e completude (`status`):
    - `completa`: cobertura comprovada em todas as rodadas com achados (ou 0/0/0 confirmado, ou
      `recorrencia_verificada=True` explícito no complemento). Único estado que comprova zero.
    - `parcial`: há evidência observada (achados/avaliações/decisões em `us recorrencia` ou
      `regressoes_extra > 0`), mas falta o resumo das revisões ou há rodadas sem cobertura
      correspondente (ou `recorrencia_verificada=False` explícito). Preserva contagens comprovadas;
      nunca regride para `ausente`.
    - `ausente`: sem completude comprovada e sem nenhuma evidência observada -> desconhecido (`None`).
    """
    tem_evidencia_observada = bool(tem_registro_recorrencia or regressoes_extra > 0)
    rodadas_rec_obs = {r for r in achados_por_rodada if r > 0} | {
        r for r in rodadas_em_avaliacoes if r > 0
    }

    if recorrencia_verificada is True:
        return "completa", True

    if revs:
        rodadas_revs: set[int] = set()
        rodadas_exigem_rec = 0
        rodadas_rec_completas = 0
        rodadas_rec_parciais = 0
        contradicao_zero = False
        for r in revs:
            r_num = int(r.get("rodada") or 0)
            if r_num > 0:
                rodadas_revs.add(r_num)
            ach_obj = r.get("achados")
            reg_n = achados_por_rodada.get(r_num, 0)
            em_av = r_num in rodadas_em_avaliacoes
            if isinstance(ach_obj, dict):
                esperados = (
                    int(ach_obj.get("bloqueante", 0))
                    + int(ach_obj.get("serio", 0))
                    + int(ach_obj.get("menor", 0))
                )
                if esperados == 0:
                    if reg_n > 0 or em_av:
                        contradicao_zero = True
                    continue
                rodadas_exigem_rec += 1
                if reg_n >= esperados or (reg_n == 0 and em_av):
                    rodadas_rec_completas += 1
                elif reg_n > 0:
                    rodadas_rec_parciais += 1
            else:
                rodadas_exigem_rec += 1
                if reg_n > 0 or em_av:
                    rodadas_rec_completas += 1

        rodadas_rec_sem_resumo = rodadas_rec_obs - rodadas_revs
        if (
            recorrencia_verificada is not False
            and not rodadas_rec_sem_resumo
            and not contradicao_zero
            and (rodadas_exigem_rec == 0 or rodadas_rec_completas == rodadas_exigem_rec)
        ):
            return "completa", True
        if tem_evidencia_observada or rodadas_rec_completas > 0 or rodadas_rec_parciais > 0:
            return "parcial", True
        return "ausente", False

    if rodadas_totais > 0:
        rodadas_rec_acima_metricas = any(r > rodadas_totais for r in rodadas_rec_obs)
        if recorrencia_verificada is not False and not rodadas_rec_acima_metricas:
            if devolucoes == 0 and not rodadas_rec_obs:
                return "completa", True
            if tem_registro_recorrencia and devolucoes > 0 and len(rodadas_rec_obs) >= devolucoes:
                return "completa", True
        if tem_evidencia_observada:
            return "parcial", True
        return "ausente", False

    # Sem métricas (ex.: exportação individual de `orq us recorrencia` ou recorte misto):
    if tem_evidencia_observada:
        return "parcial", True
    return "ausente", False


def resumir_cobertura_recorrencia(itens: list[dict[str, Any]]) -> dict[str, Any]:
    """Agrega cobertura de recorrência com partição inequívoca: completa + parcial + ausente == total."""
    completas = [x for x in itens if x["cobertura_recorrencia_status"] == "completa"]
    parciais = [x for x in itens if x["cobertura_recorrencia_status"] == "parcial"]
    ausentes = [x for x in itens if x["cobertura_recorrencia_status"] == "ausente"]
    observados = completas + parciais
    return {
        "ciclos_recorrencia_completa": len(completas),
        "ciclos_com_cobertura_recorrencia": len(completas),
        "ciclos_recorrencia_parcial": len(parciais),
        "ciclos_recorrencia_ausente": len(ausentes),
        "ciclos_sem_cobertura_recorrencia": len(ausentes),
        "total_classes_recorrentes": (
            sum(x["classes_recorrentes"] for x in observados) if observados else None
        ),
        "total_regressoes": (
            sum(x["regressoes"] for x in observados) if observados else None
        ),
    }


def extrair_decorrido_diario(
    eventos: list[dict[str, Any]],
    ciclos_conhecidos: dict[str, set[int]] | None = None,
) -> dict[tuple[str, int], int]:
    """Calcula tempo decorrido wall-clock por `(us, ciclo)` a partir de `us.status` no diário.

    Regras (matriz S3):
    - Respeita `detalhe.ciclo` explícito (emitido na reabertura e na mudança de onda com outro limite),
      descartando qualquer início pendente ao mudar de ciclo para evitar vazamento entre ciclos.
    - Sem `detalhe.ciclo`, só infere ciclo 1 quando há âncora confiável (`de == "wait"` ou início
      explícito da rodada 1) e a US não pertence exclusivamente a ciclos > 1 nas métricas.
    - Quando um ciclo encerra em `done`, descarta o estado corrente e exige nova âncora (`detalhe.ciclo`
      ou `de == "done"`) antes de atribuir novos eventos a outro ciclo.
    """
    por_us: dict[str, list[tuple[datetime, int, dict[str, Any]]]] = {}
    for ev in eventos:
        if ev.get("tipo") != "us.status":
            continue
        us_raw = ev.get("us")
        ts_raw = ev.get("ts")
        if not us_raw or not ts_raw:
            continue
        try:
            us = normalizar_us(str(us_raw))
            dt = parse_rfc3339(str(ts_raw), "diario.ts")
        except ErroEntrada:
            continue
        por_us.setdefault(us, []).append((dt, int(ev.get("id") or 0), ev))

    resultado: dict[tuple[str, int], int] = {}
    for us, lista in por_us.items():
        lista.sort(key=lambda item: (item[0], item[1]))
        conhecidos = (ciclos_conhecidos or {}).get(us, set())
        somente_ciclos_maiores = bool(conhecidos) and min(conhecidos) > 1

        ciclo_atual: int | None = None
        ultimo_ciclo_fechado: int | None = None
        inicio_ciclo: datetime | None = None

        for dt, _, ev in lista:
            det = ev.get("detalhe") if isinstance(ev.get("detalhe"), dict) else {}
            para = str(det.get("para") or det.get("status") or "").strip().lower()
            de = str(det.get("de") or "").strip().lower()
            ciclo_exp_raw = det.get("ciclo")
            ciclo_exp: int | None = None
            if isinstance(ciclo_exp_raw, int) and ciclo_exp_raw > 0:
                ciclo_exp = ciclo_exp_raw

            if ciclo_exp is not None:
                if ciclo_exp != ciclo_atual:
                    ciclo_atual = ciclo_exp
                    inicio_ciclo = None
                if para in ("plan", "exec", "rev") and inicio_ciclo is None:
                    inicio_ciclo = dt
                elif para == "done":
                    if inicio_ciclo is not None and dt >= inicio_ciclo:
                        resultado[(us, ciclo_atual)] = int(
                            round((dt - inicio_ciclo).total_seconds())
                        )
                    ultimo_ciclo_fechado = ciclo_atual
                    ciclo_atual = None
                    inicio_ciclo = None
                continue

            # Sem detalhe.ciclo explícito:
            if de == "done" and para != "done":
                # Reabertura sem detalhe.ciclo: só incrementa se já fechamos um ciclo conhecido
                if ultimo_ciclo_fechado is not None:
                    ciclo_atual = ultimo_ciclo_fechado + 1
                    inicio_ciclo = dt if para in ("plan", "exec", "rev") else None
                else:
                    ciclo_atual = None
                    inicio_ciclo = None
                continue

            if ciclo_atual is None:
                # Só infere ciclo 1 com âncora confiável de início e sem histórico exclusivo de ciclo > 1
                eh_ancora_c1 = (
                    ultimo_ciclo_fechado is None
                    and not somente_ciclos_maiores
                    and (
                        (de == "wait" and para in ("plan", "exec", "rev"))
                        or (de == "" and para in ("plan", "exec") and det.get("rodada") in (None, 1))
                    )
                )
                if eh_ancora_c1:
                    ciclo_atual = 1
                    inicio_ciclo = dt
                continue

            if para in ("plan", "exec", "rev") or (de == "wait" and para and para != "wait"):
                if inicio_ciclo is None:
                    inicio_ciclo = dt
            elif para == "done":
                if inicio_ciclo is not None and dt >= inicio_ciclo:
                    resultado[(us, ciclo_atual)] = int(
                        round((dt - inicio_ciclo).total_seconds())
                    )
                ultimo_ciclo_fechado = ciclo_atual
                ciclo_atual = None
                inicio_ciclo = None
    return resultado


def consolidar_medicao(
    metricas_lista: list[dict[str, Any]],
    recorrencias_lista: list[dict[str, Any]],
    diarios_lista: list[list[dict[str, Any]]],
    complementos: dict[tuple[str, int], dict[str, Any]],
    filtro_us: set[str],
    filtro_projetos: set[str],
    filtro_ondas: set[int],
    filtro_fluxo: str | None,
    filtro_complexidade: str | None,
) -> dict[str, Any]:
    # 1. Consolidar revisões deduplicando por (us, ciclo, rodada)
    revisoes_por_chave: dict[tuple[str, int, int], dict[str, Any]] = {}
    ondas_por_ciclo: dict[tuple[str, int], int] = {}
    us_rodadas_fallback: dict[tuple[str, int], dict[str, Any]] = {}
    ciclos_central: dict[tuple[str, int], dict[str, Any]] = {}

    for met in metricas_lista:
        for rev in met.get("revisoes") or []:
            us = normalizar_us(str(rev.get("us") or f"{rev.get('projeto')}/{rev.get('ref')}"))
            ciclo = int(rev.get("ciclo") or 1)
            rodada = int(rev.get("rodada") or 0)
            if rodada <= 0:
                continue
            if rev.get("onda_id"):
                ondas_por_ciclo[(us, ciclo)] = int(rev["onda_id"])
            chave = (us, ciclo, rodada)
            existente = revisoes_por_chave.get(chave)
            if existente is None or chave_ordenacao_revisao(rev) >= chave_ordenacao_revisao(
                existente
            ):
                revisoes_por_chave[chave] = dict(rev, us=us, ciclo=ciclo, rodada=rodada)

        for ur in met.get("us_rodadas") or []:
            us = normalizar_us(str(ur.get("us") or f"{ur.get('projeto')}/{ur.get('ref')}"))
            ciclo = int(ur.get("ciclo") or 1)
            us_rodadas_fallback[(us, ciclo)] = dict(ur, us=us, ciclo=ciclo)

        for cyc in met.get("ciclos") or []:
            us = normalizar_us(str(cyc.get("us") or f"{cyc.get('projeto')}/{cyc.get('ref')}"))
            ciclo = int(cyc.get("ciclo") or 1)
            existente = ciclos_central.get((us, ciclo))
            if existente is None or (
                bool(cyc.get("ciclo_completo")),
                int(cyc.get("eventos") or 0),
            ) >= (
                bool(existente.get("ciclo_completo")),
                int(existente.get("eventos") or 0),
            ):
                ciclos_central[(us, ciclo)] = dict(cyc, us=us, ciclo=ciclo)

    # 2. Consolidar recorrências (achados, avaliações, prs_aprovadas, decisões) com deduplicação
    achados_unicos: dict[tuple[str, int, int, str, str, str], dict[str, Any]] = {}
    avaliacoes_por_chave: dict[tuple[str, int, str, str], dict[str, Any]] = {}
    prs_aprovadas_por_ciclo: dict[tuple[str, int], dict[str, dict[str, Any]]] = {}
    prs_observadas_por_ciclo: dict[tuple[str, int], set[str]] = {}
    decisoes_por_ciclo: dict[tuple[str, int], set[tuple[str, str, int]]] = {}
    ciclos_com_registro_recorrencia: set[tuple[str, int]] = set()

    for rec in recorrencias_lista:
        for ach in rec.get("achados") or []:
            us = normalizar_us(str(ach.get("us") or f"{ach.get('projeto')}/{ach.get('ref')}"))
            ciclo = int(ach.get("ciclo") or 1)
            rodada = int(ach.get("rodada") or 0)
            pr = canonicalizar_pr_url(str(ach.get("pr_url") or ""))
            classe = str(ach.get("classe_causa") or "").strip().lower()
            variante = str(ach.get("variante") or "").strip().lower()
            if ach.get("onda_id"):
                ondas_por_ciclo.setdefault((us, ciclo), int(ach["onda_id"]))
            if pr:
                prs_observadas_por_ciclo.setdefault((us, ciclo), set()).add(pr)
            ciclos_com_registro_recorrencia.add((us, ciclo))
            chave_ach = (us, ciclo, rodada, pr, classe, variante)
            achados_unicos[chave_ach] = dict(
                ach, us=us, ciclo=ciclo, rodada=rodada, pr_url=pr, classe_causa=classe
            )

        for av in rec.get("avaliacoes") or []:
            us_raw = av.get("us")
            if not us_raw:
                continue
            us = normalizar_us(str(us_raw))
            ciclo = int(av.get("ciclo") or 1)
            pr = canonicalizar_pr_url(str(av.get("pr_url") or ""))
            classe = str(av.get("classe_causa") or "").strip().lower()
            if pr:
                prs_observadas_por_ciclo.setdefault((us, ciclo), set()).add(pr)
            ciclos_com_registro_recorrencia.add((us, ciclo))
            chave_av = (us, ciclo, pr, classe)
            prev = avaliacoes_por_chave.get(chave_av)
            if prev is None or int(av.get("ocorrencias_rodadas") or 0) >= int(
                prev.get("ocorrencias_rodadas") or 0
            ):
                avaliacoes_por_chave[chave_av] = dict(
                    av, us=us, ciclo=ciclo, pr_url=pr, classe_causa=classe
                )

        for pa in rec.get("prs_aprovadas") or []:
            us = normalizar_us(str(pa.get("us") or f"{pa.get('projeto')}/{pa.get('ref')}"))
            ciclo = int(pa.get("ciclo") or 1)
            pr = canonicalizar_pr_url(str(pa.get("pr_url") or ""))
            if not pr:
                continue
            if pa.get("onda_id"):
                ondas_por_ciclo.setdefault((us, ciclo), int(pa["onda_id"]))
            prs_observadas_por_ciclo.setdefault((us, ciclo), set()).add(pr)
            if pa.get("vigente", True):
                mapa_pr = prs_aprovadas_por_ciclo.setdefault((us, ciclo), {})
                prev = mapa_pr.get(pr)
                if prev is None or int(pa.get("rodada") or 0) >= int(prev.get("rodada") or 0):
                    mapa_pr[pr] = dict(pa, us=us, ciclo=ciclo, pr_url=pr)

        for dec in rec.get("decisoes") or []:
            us = normalizar_us(str(dec.get("us") or f"{dec.get('projeto')}/{dec.get('ref')}"))
            ciclo = int(dec.get("ciclo") or 1)
            pr = canonicalizar_pr_url(str(dec.get("pr_url") or ""))
            classe = str(dec.get("classe_causa") or "").strip().lower()
            seq = int(dec.get("sequencia") or 1)
            if pr:
                prs_observadas_por_ciclo.setdefault((us, ciclo), set()).add(pr)
            ciclos_com_registro_recorrencia.add((us, ciclo))
            decisoes_por_ciclo.setdefault((us, ciclo), set()).add((pr, classe, seq))

    # 3. Consolidar diário deduplicado por (id, ts, us, tipo)
    eventos_diario_unicos: dict[tuple[Any, ...], dict[str, Any]] = {}
    for lista_ev in diarios_lista:
        for ev in lista_ev or []:
            chave_ev = (ev.get("id"), ev.get("ts"), ev.get("us"), ev.get("tipo"))
            eventos_diario_unicos[chave_ev] = ev

    diario_retries_ci: dict[str, int] = {}
    diario_cota_eventos: dict[str, list[dict[str, Any]]] = {}
    diario_papeis: dict[str, dict[str, str]] = {}
    diario_ondas: dict[str, int] = {}
    ciclos_conhecidos_por_us: dict[str, set[int]] = {}
    for us_k, cyc_k, _ in revisoes_por_chave:
        ciclos_conhecidos_por_us.setdefault(us_k, set()).add(cyc_k)
    for us_k, cyc_k in us_rodadas_fallback:
        ciclos_conhecidos_por_us.setdefault(us_k, set()).add(cyc_k)
    for us_k, cyc_k in ciclos_central:
        ciclos_conhecidos_por_us.setdefault(us_k, set()).add(cyc_k)
    for us_k, cyc_k in complementos:
        ciclos_conhecidos_por_us.setdefault(us_k, set()).add(cyc_k)
    diario_decorrido = extrair_decorrido_diario(
        list(eventos_diario_unicos.values()), ciclos_conhecidos_por_us
    )

    for ev in eventos_diario_unicos.values():
        us_raw = ev.get("us")
        if not us_raw:
            continue
        try:
            us = normalizar_us(str(us_raw))
        except ErroEntrada:
            continue
        if ev.get("onda_id"):
            diario_ondas.setdefault(us, int(ev["onda_id"]))
        tipo = str(ev.get("tipo") or "")
        detalhe = ev.get("detalhe") if isinstance(ev.get("detalhe"), dict) else {}

        if tipo in ("ci.retry", "ci.reexecutado") or (
            tipo.startswith("ci.") and detalhe.get("retry") is True
        ):
            diario_retries_ci[us] = diario_retries_ci.get(us, 0) + 1

        causa_ev = str(detalhe.get("causa") or detalhe.get("motivo") or "").lower()
        if "cota" in causa_ev or "limite" in causa_ev or tipo == "us.cota":
            diario_cota_eventos.setdefault(us, []).append(ev)

        if tipo == "us.status":
            papel = str(detalhe.get("papel") or "").lower()
            modelo = detalhe.get("modelo")
            if papel in ("implementacao", "execucao") and modelo:
                diario_papeis.setdefault(us, {})["executor"] = str(modelo)
            elif papel == "revisao" and modelo:
                diario_papeis.setdefault(us, {})["revisor"] = str(modelo)

    # 4. Universo de chaves (us, ciclo)
    chaves_ciclo: set[tuple[str, int]] = set()
    for us, ciclo, _ in revisoes_por_chave:
        chaves_ciclo.add((us, ciclo))
    chaves_ciclo.update(us_rodadas_fallback.keys())
    chaves_ciclo.update(ciclos_central.keys())
    chaves_ciclo.update(complementos.keys())
    for us, ciclo, _, _, _, _ in achados_unicos:
        chaves_ciclo.add((us, ciclo))
    chaves_ciclo.update(prs_aprovadas_por_ciclo.keys())

    # 5. Montar linha por (us, ciclo)
    registros_ciclo: list[dict[str, Any]] = []
    for us, ciclo in sorted(chaves_ciclo, key=lambda par: (par[0], par[1])):
        projeto = us.split("/", 1)[0]
        comp = complementos.get((us, ciclo), {})
        onda_id = (
            comp.get("onda_id")
            or ondas_por_ciclo.get((us, ciclo))
            or diario_ondas.get(us)
        )
        complexidade = comp.get("complexidade")
        fluxo = comp.get("fluxo")

        if filtro_us and us not in filtro_us:
            continue
        if filtro_projetos and projeto not in filtro_projetos:
            continue
        if filtro_ondas and (onda_id not in filtro_ondas):
            continue
        if filtro_fluxo and fluxo != filtro_fluxo:
            continue
        if filtro_complexidade and complexidade != filtro_complexidade:
            continue

        revs = [
            rev
            for (r_us, r_ciclo, _), rev in sorted(
                revisoes_por_chave.items(), key=lambda item: item[0][2]
            )
            if r_us == us and r_ciclo == ciclo
        ]

        rodadas_totais = len(revs)
        retries_ci_revisao = sum(1 for r in revs if eh_retry_ci_puro(r))
        rodadas_codigo = rodadas_totais - retries_ci_revisao
        devolucoes = sum(1 for r in revs if r.get("resultado") == "devolvida")
        devolucoes_codigo = sum(
            1
            for r in revs
            if r.get("resultado") == "devolvida" and not eh_retry_ci_puro(r)
        )
        aprovacoes_revisao = sum(1 for r in revs if r.get("resultado") == "aprovada")
        causas_retorno: dict[str, int] = {}
        modelos_revisao: set[str] = set()
        for r in revs:
            c = r.get("causa_retorno")
            if c:
                causas_retorno[str(c)] = causas_retorno.get(str(c), 0) + 1
            if r.get("modelo"):
                modelos_revisao.add(str(r["modelo"]))

        if rodadas_totais == 0 and (us, ciclo) in us_rodadas_fallback:
            ur = us_rodadas_fallback[(us, ciclo)]
            rodadas_totais = int(ur.get("rodadas") or 0)
            rodadas_codigo = rodadas_totais
            causas_retorno = {
                str(k): int(v) for k, v in (ur.get("causas_retorno") or {}).items()
            }
            devolucoes = sum(causas_retorno.values())
            devolucoes_codigo = devolucoes
            aprovacoes_revisao = 1 if ur.get("aprovada") else 0
            for m in ur.get("modelos") or []:
                modelos_revisao.add(str(m))

        # Aprovação parcial e PRs distintas
        prs_obs = set(prs_observadas_por_ciclo.get((us, ciclo), set()))
        prs_obs.update(comp.get("prs_complemento", set()))
        prs_aprov = prs_aprovadas_por_ciclo.get((us, ciclo), {})
        aprovada_final = bool(
            (revs and revs[-1].get("resultado") == "aprovada")
            or (
                not revs
                and (us, ciclo) in us_rodadas_fallback
                and us_rodadas_fallback[(us, ciclo)].get("aprovada")
            )
        )
        if prs_obs and len(prs_aprov) < len(prs_obs) and len(prs_aprov) > 0:
            aprovacao_parcial = True
        elif len(prs_aprov) > 0 and not aprovada_final:
            aprovacao_parcial = True
        else:
            aprovacao_parcial = False

        # Classes recorrentes por PR, regressões, falsos aceites e cobertura por rodada (matriz S1)
        classes_rodadas: dict[tuple[str, str], set[int]] = {}
        achados_por_rodada: dict[int, int] = {}
        rodadas_em_avaliacoes: set[int] = set()
        regressoes_central = 0
        falsos_aceites_central = 0
        for (a_us, a_ciclo, a_rodada, a_pr, a_classe, _), ach in achados_unicos.items():
            if a_us != us or a_ciclo != ciclo:
                continue
            classes_rodadas.setdefault((a_pr, a_classe), set()).add(a_rodada)
            achados_por_rodada[a_rodada] = achados_por_rodada.get(a_rodada, 0) + 1
            if ach.get("regressao"):
                regressoes_central += 1
            if ach.get("falso_aceite"):
                falsos_aceites_central += 1

        classes_ocorrencias: dict[tuple[str, str], int] = {
            chave: len(rodadas_set) for chave, rodadas_set in classes_rodadas.items()
        }
        for (av_us, av_ciclo, av_pr, av_classe), av in avaliacoes_por_chave.items():
            if av_us != us or av_ciclo != ciclo:
                continue
            atual_n = classes_ocorrencias.get((av_pr, av_classe), 0)
            classes_ocorrencias[(av_pr, av_classe)] = max(
                atual_n, int(av.get("ocorrencias_rodadas") or 0)
            )
            for rr in av.get("rodadas") or []:
                if isinstance(rr, int) and rr > 0:
                    rodadas_em_avaliacoes.add(rr)

        classes_recorrentes_detalhe = [
            {"pr_url": pr or "desconhecida", "classe_causa": cl, "rodadas_distintas": n}
            for (pr, cl), n in sorted(classes_ocorrencias.items())
            if n >= 2
        ]

        cobertura_recorrencia_status, tem_evidencia_recorrencia = (
            classificar_cobertura_recorrencia(
                revs=revs,
                rodadas_totais=rodadas_totais,
                devolucoes=devolucoes,
                achados_por_rodada=achados_por_rodada,
                rodadas_em_avaliacoes=rodadas_em_avaliacoes,
                tem_registro_recorrencia=(us, ciclo) in ciclos_com_registro_recorrencia,
                recorrencia_verificada=comp.get("recorrencia_verificada"),
                regressoes_extra=int(comp.get("regressoes_extra") or 0),
            )
        )

        recorrencia_coberta = cobertura_recorrencia_status == "completa"
        if tem_evidencia_recorrencia:
            classes_recorrentes_val: int | None = len(classes_recorrentes_detalhe)
            regressoes_val: int | None = regressoes_central + int(
                comp.get("regressoes_extra") or 0
            )
        else:
            classes_recorrentes_val = None
            regressoes_val = None

        # Defeitos relevantes após aprovação
        defeitos_comp = comp.get("defeitos_pos_aprovacao")
        pos_verificada = bool(comp.get("pos_aprovacao_verificada"))
        if defeitos_comp is not None or falsos_aceites_central > 0:
            defeitos_pos_aprovacao: int | None = (
                defeitos_comp or 0
            ) + falsos_aceites_central
        elif pos_verificada:
            defeitos_pos_aprovacao = 0
        else:
            defeitos_pos_aprovacao = None

        # Tempos separados: união de intervalos, espera humana = resposta_s (B2),
        # caminho crítico separado de tempo decorrido wall-clock (S3)
        cyc = ciclos_central.get((us, ciclo), {})
        despachos_abertos = int(cyc.get("despachos_em_aberto") or 0)
        revisoes_abertas = int(cyc.get("revisoes_em_aberto") or 0)
        bloqueios_abertos = int(cyc.get("bloqueios_em_aberto") or 0)

        if cyc:
            ciclo_completo = bool(cyc.get("ciclo_completo")) and not aprovacao_parcial
        else:
            ciclo_completo = False

        intervalos_comp = comp.get("intervalos") or {}
        tempos_comp = comp.get("tempos_s") or {}

        def resolver_tempo(fase: str, central_campo: str | None = None) -> int | None:
            ivs = intervalos_comp.get(fase) or []
            if ivs:
                return uniao_intervalos_segundos(ivs)
            if fase in tempos_comp:
                return int(tempos_comp[fase])
            if central_campo and cyc.get(central_campo) is not None:
                return int(cyc[central_campo])
            return None

        planejamento_s = resolver_tempo("planejamento")
        execucao_s = resolver_tempo("execucao", "execucao_s")
        revisao_s = resolver_tempo("revisao", "revisao_s")
        ci_s = resolver_tempo("ci", "espera_ci_s")
        # B2: espera humana usa `resposta_s` (bloqueio -> resposta), nunca `bloqueio_s`
        espera_humana_s = resolver_tempo("espera_humana", "resposta_s")
        pos_resposta_ate_retomada_s = (
            int(cyc["pos_resposta_ate_retomada_s"])
            if cyc.get("pos_resposta_ate_retomada_s") is not None
            else None
        )
        cota_s = resolver_tempo("cota")
        # S3: caminho crítico é a união dos intervalos ativos medidos pela Central;
        # tempo_decorrido_s é wall-clock comprovado APENAS em ciclos completos (complemento ou diário).
        # Em ciclo incompleto, tempo_decorrido_s permanece null e eventual valor manual vai para
        # `tempo_decorrido_parcial_complemento_s`.
        caminho_critico_s = (
            int(cyc["caminho_critico_s"])
            if cyc.get("caminho_critico_s") is not None
            else None
        )
        comp_decorrido: int | None = None
        if intervalos_comp.get("tempo_decorrido"):
            comp_decorrido = uniao_intervalos_segundos(intervalos_comp["tempo_decorrido"])
        elif "tempo_decorrido" in tempos_comp:
            comp_decorrido = int(tempos_comp["tempo_decorrido"])

        tempo_decorrido_parcial_complemento_s: int | None = None
        if ciclo_completo:
            if comp_decorrido is not None:
                tempo_decorrido_s: int | None = comp_decorrido
            elif (us, ciclo) in diario_decorrido:
                tempo_decorrido_s = diario_decorrido[(us, ciclo)]
            else:
                tempo_decorrido_s = None
        else:
            tempo_decorrido_s = None
            if comp_decorrido is not None:
                tempo_decorrido_parcial_complemento_s = comp_decorrido

        # Papéis
        papeis: dict[str, str] = {}
        papeis.update(diario_papeis.get(us, {}))
        if modelos_revisao and "revisor" not in papeis:
            papeis["revisor"] = ", ".join(sorted(modelos_revisao))
        papeis.update(comp.get("papeis") or {})

        # Lacunas explícitas
        lacunas: list[str] = []
        if onda_id is None:
            lacunas.append("onda_desconhecida")
        if complexidade is None:
            lacunas.append("complexidade_desconhecida")
        if fluxo is None:
            lacunas.append("fluxo_desconhecido")
        if fluxo == "antecipado":
            analise_obs = comp.get("analise_antecipada")
            if not analise_obs:
                lacunas.append("analise_antecipada_sem_inicio_fim")
            elif analise_obs.get("fim") is None:
                lacunas.append("analise_antecipada_em_aberto")
        if not ciclo_completo:
            lacunas.append("ciclo_incompleto")
        if cobertura_recorrencia_status == "ausente":
            lacunas.append("recorrencia_sem_cobertura")
        elif cobertura_recorrencia_status == "parcial":
            lacunas.append("recorrencia_cobertura_parcial")
        if tempo_decorrido_s is None:
            lacunas.append("tempo_decorrido_desconhecido")
        if planejamento_s is None:
            lacunas.append("planejamento_desconhecido")
        if execucao_s is None:
            lacunas.append("execucao_desconhecida")
        if revisao_s is None:
            lacunas.append("revisao_desconhecida")
        if ci_s is None:
            lacunas.append("ci_desconhecido")
        if espera_humana_s is None:
            lacunas.append("espera_humana_desconhecida")
        if cota_s is None:
            lacunas.append("cota_desconhecida")
        if defeitos_pos_aprovacao is None:
            lacunas.append("defeitos_pos_aprovacao_desconhecidos")
        if aprovacao_parcial:
            lacunas.append("aprovacao_parcial_pendente")

        registros_ciclo.append(
            {
                "onda_id": onda_id,
                "us": us,
                "projeto": projeto,
                "ciclo": ciclo,
                "complexidade": complexidade or "desconhecida",
                "fluxo": fluxo or "desconhecido",
                "analise_antecipada": comp.get("analise_antecipada"),
                "papeis": papeis,
                "ciclo_completo": ciclo_completo,
                "aprovada_final": aprovada_final,
                "aprovacao_parcial": aprovacao_parcial,
                "pendencias_abertas_central": {
                    "despachos_em_aberto": despachos_abertos,
                    "revisoes_em_aberto": revisoes_abertas,
                    "bloqueios_em_aberto": bloqueios_abertos,
                },
                "rodadas_totais": rodadas_totais,
                "rodadas_codigo": rodadas_codigo,
                "retries_ci_ignorados": retries_ci_revisao + diario_retries_ci.get(us, 0),
                "devolucoes": devolucoes,
                "devolucoes_codigo": devolucoes_codigo,
                "aprovacoes_revisao": aprovacoes_revisao,
                "causas_retorno": causas_retorno,
                "prs_observadas": sorted(prs_obs),
                "prs_aprovadas": sorted(prs_aprov.keys()),
                "cobertura_recorrencia": recorrencia_coberta,
                "cobertura_recorrencia_status": cobertura_recorrencia_status,
                "classes_recorrentes": classes_recorrentes_val,
                "classes_recorrentes_detalhe": classes_recorrentes_detalhe,
                "decisoes_classe": len(decisoes_por_ciclo.get((us, ciclo), set())),
                "regressoes": regressoes_val,
                "defeitos_pos_aprovacao": defeitos_pos_aprovacao,
                "tempos_s": {
                    "tempo_decorrido_s": tempo_decorrido_s,
                    "tempo_decorrido_parcial_complemento_s": tempo_decorrido_parcial_complemento_s,
                    "caminho_critico_s": caminho_critico_s,
                    "planejamento_s": planejamento_s,
                    "execucao_s": execucao_s,
                    "revisao_s": revisao_s,
                    "ci_s": ci_s,
                    "espera_humana_s": espera_humana_s,
                    "pos_resposta_ate_retomada_s": pos_resposta_ate_retomada_s,
                    "cota_s": cota_s,
                },
                "eventos_cota_diario": len(diario_cota_eventos.get(us, [])),
                "lacunas": lacunas,
            }
        )

    # 6. Resumo geral com cobertura explícita e distinção de lacunas vs zeros
    rodadas_codigo_lista = [
        r["rodadas_codigo"] for r in registros_ciclo if r["rodadas_codigo"] > 0
    ]
    rec_resumo = resumir_cobertura_recorrencia(registros_ciclo)
    com_pos_aprov = [
        r for r in registros_ciclo if r["defeitos_pos_aprovacao"] is not None
    ]
    resumo_geral = {
        "total_us_ciclos": len(registros_ciclo),
        "us_distintas": len({r["us"] for r in registros_ciclo}),
        "us_distintas_com_rodadas": len(
            {r["us"] for r in registros_ciclo if r["rodadas_codigo"] > 0}
        ),
        "ciclos_completos": sum(1 for r in registros_ciclo if r["ciclo_completo"]),
        "ciclos_incompletos": sum(1 for r in registros_ciclo if not r["ciclo_completo"]),
        "total_rodadas_codigo": sum(r["rodadas_codigo"] for r in registros_ciclo),
        "mediana_rodadas_codigo": mediana_numerica(rodadas_codigo_lista),
        "total_devolucoes": sum(r["devolucoes"] for r in registros_ciclo),
        "total_devolucoes_codigo": sum(r["devolucoes_codigo"] for r in registros_ciclo),
        "total_retries_ci_ignorados": sum(
            r["retries_ci_ignorados"] for r in registros_ciclo
        ),
        **rec_resumo,
        "defeitos_pos_aprovacao_observados": (
            sum(r["defeitos_pos_aprovacao"] for r in com_pos_aprov)
            if com_pos_aprov
            else None
        ),
        "ciclos_com_verificacao_pos_aprovacao": len(com_pos_aprov),
        "ciclos_sem_verificacao_pos_aprovacao": len(registros_ciclo) - len(com_pos_aprov),
        "mediana_tempo_decorrido_s": mediana_numerica(
            [
                r["tempos_s"]["tempo_decorrido_s"]
                for r in registros_ciclo
                if r["ciclo_completo"] and r["tempos_s"]["tempo_decorrido_s"] is not None
            ]
        ),
        "mediana_caminho_critico_s": mediana_numerica(
            [
                r["tempos_s"]["caminho_critico_s"]
                for r in registros_ciclo
                if r["ciclo_completo"] and r["tempos_s"]["caminho_critico_s"] is not None
            ]
        ),
    }

    # 7. Comparação por (complexidade, fluxo) separando cadastros, ciclos e US distintas avaliáveis (B1)
    grupos: dict[tuple[str, str], list[dict[str, Any]]] = {}
    for r in registros_ciclo:
        grupos.setdefault((r["complexidade"], r["fluxo"]), []).append(r)

    comparacao_fluxos: list[dict[str, Any]] = []
    for (comp_k, fluxo_k), itens in sorted(grupos.items()):
        por_us: dict[str, list[dict[str, Any]]] = {}
        for x in itens:
            por_us.setdefault(x["us"], []).append(x)

        us_rodadas_totais: list[int] = []
        us_defeitos_elegiveis: list[int] = []
        us_com_reabertura = 0
        for _, ciclos_us in sorted(por_us.items()):
            ciclos_medidos = [c for c in ciclos_us if c["rodadas_codigo"] > 0]
            if not ciclos_medidos:
                continue
            if len(ciclos_medidos) > 1:
                us_com_reabertura += 1
            us_rodadas_totais.append(sum(c["rodadas_codigo"] for c in ciclos_medidos))
            if all(c["defeitos_pos_aprovacao"] is not None for c in ciclos_medidos):
                us_defeitos_elegiveis.append(
                    sum(int(c["defeitos_pos_aprovacao"]) for c in ciclos_medidos)
                )

        cadastros_sem_rodadas = sum(1 for x in itens if x["rodadas_codigo"] == 0)
        incompletos = sum(1 for x in itens if not x["ciclo_completo"])
        rec_g = resumir_cobertura_recorrencia(itens)
        us_sem_pos = len(us_rodadas_totais) - len(us_defeitos_elegiveis)

        limites: list[str] = []
        if len(us_rodadas_totais) < META_AMOSTRA_PILOTO:
            limites.append(
                f"amostra pequena ({len(us_rodadas_totais)} de {META_AMOSTRA_PILOTO} US distintas medidas)"
            )
        if cadastros_sem_rodadas:
            limites.append(f"{cadastros_sem_rodadas} cadastro(s) sem rodadas medidas")
        if us_com_reabertura:
            limites.append(f"{us_com_reabertura} US com reabertura (consolidada por US)")
        if incompletos:
            limites.append(f"{incompletos} ciclo(s) incompleto(s)")
        if rec_g["ciclos_recorrencia_parcial"]:
            limites.append(
                f"{rec_g['ciclos_recorrencia_parcial']}/{len(itens)} ciclo(s) com cobertura parcial de recorrência"
            )
        if rec_g["ciclos_recorrencia_ausente"]:
            limites.append(
                f"{rec_g['ciclos_recorrencia_ausente']}/{len(itens)} ciclo(s) sem cobertura de recorrência"
            )
        if us_sem_pos:
            limites.append(
                f"{us_sem_pos}/{len(us_rodadas_totais)} US medida(s) sem verificação pós-aprovação"
            )
        if comp_k == "desconhecida" or fluxo_k == "desconhecido":
            limites.append("metadados de complexidade/fluxo ausentes")

        comparacao_fluxos.append(
            {
                "complexidade": comp_k,
                "fluxo": fluxo_k,
                "cadastros_ciclos": len(itens),
                "cadastros_sem_rodadas": cadastros_sem_rodadas,
                "us_distintas_cadastradas": len(por_us),
                "tamanho_amostra": len(us_rodadas_totais),
                "us_distintas_com_rodadas": len(us_rodadas_totais),
                "us_distintas_elegiveis_hipotese": len(us_defeitos_elegiveis),
                "ciclos_completos": len(itens) - incompletos,
                "ciclos_incompletos": incompletos,
                "mediana_rodadas_codigo": mediana_numerica(us_rodadas_totais),
                "min_rodadas_codigo": min(us_rodadas_totais) if us_rodadas_totais else None,
                "max_rodadas_codigo": max(us_rodadas_totais) if us_rodadas_totais else None,
                "total_devolucoes": sum(x["devolucoes"] for x in itens),
                **rec_g,
                "defeitos_pos_aprovacao_total": (
                    sum(us_defeitos_elegiveis) if us_defeitos_elegiveis else None
                ),
                "defeitos_pos_aprovacao_taxa": (
                    round(sum(us_defeitos_elegiveis) / len(us_defeitos_elegiveis), 3)
                    if us_defeitos_elegiveis
                    else None
                ),
                "amostras_com_pos_aprovacao": len(us_defeitos_elegiveis),
                "amostras_sem_pos_aprovacao": us_sem_pos,
                "medianas_tempos_s": {
                    fase: mediana_numerica(
                        [
                            x["tempos_s"][fase]
                            for x in itens
                            if x["tempos_s"][fase] is not None
                            and (
                                fase not in ("tempo_decorrido_s", "caminho_critico_s")
                                or x["ciclo_completo"]
                            )
                        ]
                    )
                    for fase in (
                        "tempo_decorrido_s",
                        "caminho_critico_s",
                        "planejamento_s",
                        "execucao_s",
                        "revisao_s",
                        "ci_s",
                        "espera_humana_s",
                        "pos_resposta_ate_retomada_s",
                        "cota_s",
                    )
                },
                "limites_dos_dados": limites,
            }
        )

    hipotese = avaliar_hipotese_piloto(comparacao_fluxos)

    return {
        "versao_esquema": 2,
        "politica_revisao": "sem_teto_de_rodadas",
        "resumo": resumo_geral,
        "ciclos": registros_ciclo,
        "comparacao_por_complexidade_fluxo": comparacao_fluxos,
        "avaliacao_hipotese": hipotese,
    }


def avaliar_hipotese_piloto(comparacao: list[dict[str, Any]]) -> dict[str, Any]:
    alvo = next(
        (
            g
            for g in comparacao
            if g["complexidade"] == "alta" and g["fluxo"] == "antecipado"
        ),
        None,
    )
    bases = [
        g
        for g in comparacao
        if g["complexidade"] == "alta" and g["fluxo"] in ("direto", "roteiro")
    ]
    base_us_rodadas = sum(g["us_distintas_com_rodadas"] for g in bases)
    base_us_elegiveis = sum(g["us_distintas_elegiveis_hipotese"] for g in bases)
    base_def_total = sum(
        g["defeitos_pos_aprovacao_total"] or 0
        for g in bases
        if g["us_distintas_elegiveis_hipotese"] > 0
    )
    base_taxa_def = (
        round(base_def_total / base_us_elegiveis, 3) if base_us_elegiveis else None
    )

    us_cadastradas = alvo["us_distintas_cadastradas"] if alvo else 0
    us_com_rodadas = alvo["us_distintas_com_rodadas"] if alvo else 0
    us_elegiveis = alvo["us_distintas_elegiveis_hipotese"] if alvo else 0

    estrutura_base: dict[str, Any] = {
        "hipotese": (
            f"Mediana de até {HIPOTESE_MEDIANA_MAX_RODADAS} rodadas de código em US de alta "
            f"complexidade no fluxo antecipado, sem aumento de defeitos relevantes após aprovação."
        ),
        "meta_amostra_us_alta": META_AMOSTRA_PILOTO,
        "teto_revisao_imposto": False,
        "nota_sem_teto": (
            "A meta de até 4 rodadas é exclusivamente uma hipótese de avaliação do piloto; "
            "não impõe teto nem limite de rodadas à revisão independente."
        ),
        "us_cadastradas_antecipado_alta": us_cadastradas,
        "amostra_antecipado_alta": us_com_rodadas,
        "us_elegiveis_hipotese_antecipado_alta": us_elegiveis,
        "mediana_rodadas_antecipado_alta": (
            alvo["mediana_rodadas_codigo"] if alvo else None
        ),
        "taxa_defeitos_antecipado_alta": (
            alvo["defeitos_pos_aprovacao_taxa"] if alvo else None
        ),
        "amostra_base_alta": base_us_rodadas,
        "us_elegiveis_base_alta": base_us_elegiveis,
        "taxa_defeitos_base_alta": base_taxa_def,
    }

    if us_com_rodadas == 0:
        estrutura_base["status"] = "em_aberto"
        if us_cadastradas > 0:
            estrutura_base["parecer"] = (
                f"Resultados futuros do piloto em aberto: há {us_cadastradas} US cadastrada(s) "
                f"no fluxo antecipado, mas nenhuma com rodadas medidas ainda."
            )
        else:
            estrutura_base["parecer"] = (
                "Resultados futuros do piloto em aberto: nenhuma US de alta complexidade no fluxo "
                "antecipado foi registrada ainda."
            )
        return estrutura_base

    if us_com_rodadas < META_AMOSTRA_PILOTO:
        estrutura_base["status"] = "amostra_insuficiente"
        estrutura_base["parecer"] = (
            f"Amostra parcial ({us_com_rodadas}/{META_AMOSTRA_PILOTO} US distintas medidas de "
            f"alta complexidade no fluxo antecipado; {us_cadastradas} cadastrada(s), "
            f"{us_elegiveis} com pós-aprovação verificada); aguardar as {META_AMOSTRA_PILOTO} "
            f"US distintas do piloto para conclusão."
        )
        return estrutura_base

    med = alvo["mediana_rodadas_codigo"]
    if med is None:
        estrutura_base["status"] = "inconclusiva_por_lacuna"
        estrutura_base["parecer"] = "Sem rodadas válidas para calcular mediana no fluxo antecipado."
        return estrutura_base

    if us_elegiveis < META_AMOSTRA_PILOTO or base_taxa_def is None:
        if med > HIPOTESE_MEDIANA_MAX_RODADAS:
            estrutura_base["status"] = "hipotese_nao_suportada"
            estrutura_base["parecer"] = (
                f"Mediana de {med} rodadas excede a hipótese de até {HIPOTESE_MEDIANA_MAX_RODADAS} "
                f"rodadas (pós-aprovação verificada em {us_elegiveis}/{us_com_rodadas} US do piloto "
                f"e {base_us_elegiveis}/{base_us_rodadas} da base)."
            )
        else:
            estrutura_base["status"] = "inconclusiva_por_lacuna"
            estrutura_base["parecer"] = (
                f"Mediana de {med} rodadas atende <= {HIPOTESE_MEDIANA_MAX_RODADAS}, mas a "
                f"verificação pós-aprovação está completa em apenas {us_elegiveis}/{META_AMOSTRA_PILOTO} "
                f"US distintas do piloto e {base_us_elegiveis} US da base."
            )
        return estrutura_base

    taxa_alvo = alvo["defeitos_pos_aprovacao_taxa"]
    if med <= HIPOTESE_MEDIANA_MAX_RODADAS and taxa_alvo <= base_taxa_def:
        estrutura_base["status"] = "hipotese_suportada"
        estrutura_base["parecer"] = (
            f"Hipótese suportada na amostra ({us_elegiveis} US distintas elegíveis): mediana "
            f"{med} <= {HIPOTESE_MEDIANA_MAX_RODADAS} rodadas e taxa de defeitos pós-aprovação "
            f"({taxa_alvo}, n={us_elegiveis}) <= base ({base_taxa_def}, n={base_us_elegiveis})."
        )
    else:
        motivos = []
        if med > HIPOTESE_MEDIANA_MAX_RODADAS:
            motivos.append(f"mediana {med} > {HIPOTESE_MEDIANA_MAX_RODADAS}")
        if taxa_alvo > base_taxa_def:
            motivos.append(
                f"defeitos pós-aprovação ({taxa_alvo}, n={us_elegiveis}) > base ({base_taxa_def}, n={base_us_elegiveis})"
            )
        estrutura_base["status"] = "hipotese_nao_suportada"
        estrutura_base["parecer"] = "Hipótese não suportada: " + "; ".join(motivos) + "."
    return estrutura_base


def fmt_val(v: Any) -> str:
    if v is None:
        return "desconhecido"
    return str(v)


def fmt_cobertura(
    valor: int | None, cobertos: int, total: int, parciais: int = 0
) -> str:
    if valor is None or (cobertos == 0 and parciais == 0):
        return f"desconhecido (0/{total} cobertos)"
    if parciais > 0:
        return f"{valor} ({cobertos} completos, {parciais} parciais de {total})"
    return f"{valor} ({cobertos}/{total} cobertos)"


def fmt_duracao(seg: int | float | None) -> str:
    if seg is None:
        return "desconhecido"
    total = int(round(seg))
    horas, resto = divmod(total, 3600)
    minutos, segundos = divmod(resto, 60)
    if horas > 0:
        return f"{horas}h{minutos:02d}m{segundos:02d}s ({total}s)"
    if minutos > 0:
        return f"{minutos}m{segundos:02d}s ({total}s)"
    return f"{segundos}s"


def renderizar_markdown(relatorio: dict[str, Any]) -> str:
    res = relatorio["resumo"]
    hip = relatorio["avaliacao_hipotese"]
    total_ciclos = res["total_us_ciclos"]
    linhas: list[str] = [
        "# Relatório de Medição — Piloto de Revisão Antecipada",
        "",
        "## Resumo geral",
        "",
        f"- US/ciclos medidos: **{total_ciclos}** ({res['us_distintas']} US distintas; "
        f"{res['us_distintas_com_rodadas']} com rodadas; {res['ciclos_completos']} completos, "
        f"{res['ciclos_incompletos']} incompletos)",
        f"- Rodadas de código distintas: **{res['total_rodadas_codigo']}** "
        f"(mediana: **{fmt_val(res['mediana_rodadas_codigo'])}**)",
        f"- Devoluções: **{res['total_devolucoes']}** "
        f"(código: {res['total_devolucoes_codigo']}; retries de CI ignorados: {res['total_retries_ci_ignorados']})",
        f"- Classes recorrentes por PR: **{fmt_cobertura(res['total_classes_recorrentes'], res['ciclos_com_cobertura_recorrencia'], total_ciclos, res['ciclos_recorrencia_parcial'])}** · "
        f"Regressões: **{fmt_cobertura(res['total_regressoes'], res['ciclos_com_cobertura_recorrencia'], total_ciclos, res['ciclos_recorrencia_parcial'])}**",
        f"- Defeitos relevantes após aprovação: **{fmt_cobertura(res['defeitos_pos_aprovacao_observados'], res['ciclos_com_verificacao_pos_aprovacao'], total_ciclos)}**",
        f"- Mediana de tempo decorrido (ciclos completos): **{fmt_duracao(res['mediana_tempo_decorrido_s'])}** · "
        f"Mediana de caminho crítico (união): **{fmt_duracao(res['mediana_caminho_critico_s'])}**",
        "",
        "## Detalhe por US e ciclo",
        "",
        "| Onda | US | Ciclo | Complexidade | Fluxo | Completo | Rodadas código | Devoluções | Classes rec. | Regressões | Defeitos pós-aprov. | Análise antecipada | Papéis |",
        "| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |",
    ]
    for c in relatorio["ciclos"]:
        analise = c.get("analise_antecipada")
        if analise:
            fim_txt = analise["fim"] if analise.get("fim") else "em aberto"
            analise_txt = f"{analise['inicio']} → {fim_txt}"
        else:
            analise_txt = "desconhecido"
        papeis_txt = (
            ", ".join(f"{k}={v}" for k, v in sorted(c["papeis"].items()))
            if c["papeis"]
            else "desconhecido"
        )
        cls_txt = (
            f"{c['classes_recorrentes']} (parcial)"
            if c["cobertura_recorrencia_status"] == "parcial"
            else fmt_val(c["classes_recorrentes"])
        )
        reg_txt = (
            f"{c['regressoes']} (parcial)"
            if c["cobertura_recorrencia_status"] == "parcial"
            else fmt_val(c["regressoes"])
        )
        linhas.append(
            f"| {fmt_val(c['onda_id'])} | `{c['us']}` | {c['ciclo']} | {c['complexidade']} | "
            f"{c['fluxo']} | {'sim' if c['ciclo_completo'] else 'não'} | {c['rodadas_codigo']} | "
            f"{c['devolucoes']} | {cls_txt} | {reg_txt} | "
            f"{fmt_val(c['defeitos_pos_aprovacao'])} | {analise_txt} | {papeis_txt} |"
        )

    linhas.extend(
        [
            "",
            "## Tempos separados por US e ciclo",
            "",
            "| US | Ciclo | Tempo decorrido | Caminho crítico (união) | Planejamento | Execução | Revisão | CI | Espera humana | Pós-resposta | Cota | Lacunas |",
            "| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |",
        ]
    )
    for c in relatorio["ciclos"]:
        t = c["tempos_s"]
        lac_txt = ", ".join(c["lacunas"]) if c["lacunas"] else "nenhuma"
        linhas.append(
            f"| `{c['us']}` | {c['ciclo']} | {fmt_duracao(t['tempo_decorrido_s'])} | "
            f"{fmt_duracao(t['caminho_critico_s'])} | {fmt_duracao(t['planejamento_s'])} | "
            f"{fmt_duracao(t['execucao_s'])} | {fmt_duracao(t['revisao_s'])} | "
            f"{fmt_duracao(t['ci_s'])} | {fmt_duracao(t['espera_humana_s'])} | "
            f"{fmt_duracao(t['pos_resposta_ate_retomada_s'])} | {fmt_duracao(t['cota_s'])} | {lac_txt} |"
        )

    linhas.extend(
        [
            "",
            "## Comparação por complexidade e fluxo",
            "",
            "| Complexidade | Fluxo | US medidas / cadastradas | Completos / Incompletos | Mediana rodadas | Min–Max | Devoluções | Classes rec. | Regressões | Defeitos pós-aprov. | Limites dos dados |",
            "| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |",
        ]
    )
    for g in relatorio["comparacao_por_complexidade_fluxo"]:
        minmax = (
            f"{g['min_rodadas_codigo']}–{g['max_rodadas_codigo']}"
            if g["min_rodadas_codigo"] is not None
            else "desconhecido"
        )
        def_txt = (
            f"{g['defeitos_pos_aprovacao_total']} (taxa {g['defeitos_pos_aprovacao_taxa']}, "
            f"n={g['amostras_com_pos_aprovacao']}/{g['us_distintas_com_rodadas']})"
            if g["defeitos_pos_aprovacao_total"] is not None
            else f"desconhecido (0/{g['us_distintas_com_rodadas']} verificados)"
        )
        rec_cls = fmt_cobertura(
            g["total_classes_recorrentes"],
            g["ciclos_com_cobertura_recorrencia"],
            g["cadastros_ciclos"],
            g["ciclos_recorrencia_parcial"],
        )
        rec_reg = fmt_cobertura(
            g["total_regressoes"],
            g["ciclos_com_cobertura_recorrencia"],
            g["cadastros_ciclos"],
            g["ciclos_recorrencia_parcial"],
        )
        lim_txt = "; ".join(g["limites_dos_dados"]) if g["limites_dos_dados"] else "nenhum"
        linhas.append(
            f"| {g['complexidade']} | {g['fluxo']} | {g['us_distintas_com_rodadas']} / {g['us_distintas_cadastradas']} | "
            f"{g['ciclos_completos']} / {g['ciclos_incompletos']} | "
            f"{fmt_val(g['mediana_rodadas_codigo'])} | {minmax} | {g['total_devolucoes']} | "
            f"{rec_cls} | {rec_reg} | {def_txt} | {lim_txt} |"
        )

    linhas.extend(
        [
            "",
            "## Avaliação da hipótese do piloto",
            "",
            f"- **Hipótese:** {hip['hipotese']}",
            f"- **Status:** `{hip['status']}`",
            f"- **Denominadores (alta complexidade):** piloto `{hip['amostra_antecipado_alta']}/{hip['meta_amostra_us_alta']}` US distintas medidas "
            f"(`{hip['us_cadastradas_antecipado_alta']}` cadastradas, `{hip['us_elegiveis_hipotese_antecipado_alta']}` com pós-aprovação verificada); "
            f"base `{hip['amostra_base_alta']}` US medidas (`{hip['us_elegiveis_base_alta']}` com pós-aprovação verificada)",
            f"- **Parecer:** {hip['parecer']}",
            f"- **Política de revisão:** {hip['nota_sem_teto']}",
            "",
        ]
    )
    return "\n".join(linhas)


def escrever_atomico(caminho: Path, conteudo: str) -> None:
    caminho.parent.mkdir(parents=True, exist_ok=True)
    tmp = caminho.with_name(f".{caminho.name}.tmp.{os.getpid()}")
    tmp.write_text(conteudo, encoding="utf-8")
    os.replace(tmp, caminho)


def construir_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(
        description="Medição reproduzível do piloto de revisão antecipada (somente leitura)."
    )
    p.add_argument(
        "--metricas",
        action="append",
        default=[],
        help="Arquivo JSON com saída de `orq metricas --output json` (repetível).",
    )
    p.add_argument(
        "--recorrencia",
        action="append",
        default=[],
        help="Arquivo JSON com saída de `orq us recorrencia --output json` (repetível).",
    )
    p.add_argument(
        "--diario",
        action="append",
        default=[],
        help="Arquivo JSON com saída de `orq diario --output json` (repetível).",
    )
    p.add_argument(
        "--complemento",
        action="append",
        default=[],
        help="Arquivo JSON com metadados/tempos/defeitos complementares do piloto (repetível).",
    )
    p.add_argument(
        "--contrato-comportamento",
        action="append",
        default=[],
        help="Arquivo `contrato-comportamento.md` da pasta da US (repetível; lê apenas cabeçalho delimitado).",
    )
    p.add_argument(
        "--coletar-orq",
        action="store_true",
        help="Consulta a Central `orq` em modo exclusivamente de leitura (`metricas`, `us recorrencia`, `diario`) para cada `--onda`.",
    )
    p.add_argument(
        "--orq-bin",
        default="orq",
        help="Caminho do binário `orq` quando `--coletar-orq` é usado (padrão: `orq` no PATH).",
    )
    p.add_argument(
        "--onda", action="append", type=int, default=[], help="Filtra/coleta por ID de onda (repetível)."
    )
    p.add_argument(
        "--us",
        action="append",
        default=[],
        help="Filtra por US `<projeto>/<ref>` (repetível; restringe todas as fontes).",
    )
    p.add_argument(
        "--projeto", action="append", default=[], help="Filtra por slug do projeto (repetível)."
    )
    p.add_argument("--fluxo", default=None, help="Filtra por fluxo: direto, roteiro ou antecipado.")
    p.add_argument(
        "--complexidade", default=None, help="Filtra por complexidade: simples, media ou alta."
    )
    p.add_argument(
        "--formato",
        choices=("markdown", "json"),
        default="markdown",
        help="Formato impresso em stdout (padrão: markdown).",
    )
    p.add_argument("--saida-md", default=None, help="Grava o relatório Markdown atomicamente neste caminho.")
    p.add_argument("--saida-json", default=None, help="Grava o relatório JSON atomicamente neste caminho.")
    return p


def main(argv: list[str] | None = None) -> int:
    parser = construir_parser()
    args = parser.parse_args(argv)

    try:
        filtro_fluxo = normalizar_fluxo(args.fluxo)
        filtro_complexidade = normalizar_complexidade(args.complexidade)
        filtro_us = {normalizar_us(u) for u in args.us}
        filtro_projetos = {p.strip().lower() for p in args.projeto if p.strip()}
        filtro_ondas = set(args.onda)

        if not (
            args.metricas
            or args.recorrencia
            or args.diario
            or args.complemento
            or args.contrato_comportamento
            or args.coletar_orq
        ):
            raise ErroEntrada(
                "nenhuma fonte informada: passe --metricas, --complemento, --contrato-comportamento ou --coletar-orq --onda <id>"
            )

        metricas_lista: list[dict[str, Any]] = [ler_json(Path(p)) for p in args.metricas]
        recorrencias_lista: list[dict[str, Any]] = [ler_json(Path(p)) for p in args.recorrencia]
        diarios_lista: list[list[dict[str, Any]]] = [ler_json(Path(p)) for p in args.diario]

        if args.coletar_orq:
            if not args.onda:
                raise ErroEntrada("--coletar-orq exige pelo menos um --onda <id>")
            orq_bin = args.orq_bin
            if "/" not in orq_bin and not shutil.which(orq_bin):
                raise RuntimeError(f"binário orq não encontrado no PATH: {orq_bin}")
            for onda_id in args.onda:
                metricas_lista.append(
                    executar_orq_leitura(orq_bin, ["metricas", "--onda", str(onda_id)])
                )
                recorrencias_lista.append(
                    executar_orq_leitura(
                        orq_bin, ["us", "recorrencia", "--onda", str(onda_id)]
                    )
                )
                diarios_lista.append(
                    executar_orq_leitura(
                        orq_bin, ["diario", "--onda", str(onda_id), "--limite", "0"]
                    )
                )

        complementos = carregar_complementos(
            [Path(p) for p in args.complemento],
            [Path(p) for p in args.contrato_comportamento],
        )

        relatorio = consolidar_medicao(
            metricas_lista=metricas_lista,
            recorrencias_lista=recorrencias_lista,
            diarios_lista=diarios_lista,
            complementos=complementos,
            filtro_us=filtro_us,
            filtro_projetos=filtro_projetos,
            filtro_ondas=filtro_ondas,
            filtro_fluxo=filtro_fluxo,
            filtro_complexidade=filtro_complexidade,
        )
    except ErroEntrada as exc:
        print(f"erro: {exc}", file=sys.stderr)
        return 2
    except RuntimeError as exc:
        print(f"erro_orq: {exc}", file=sys.stderr)
        return 3

    texto_json = json.dumps(relatorio, ensure_ascii=False, indent=2) + "\n"
    texto_md = renderizar_markdown(relatorio)

    if args.saida_json:
        escrever_atomico(Path(args.saida_json), texto_json)
    if args.saida_md:
        escrever_atomico(Path(args.saida_md), texto_md)

    if args.formato == "json":
        sys.stdout.write(texto_json)
    else:
        sys.stdout.write(texto_md)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
