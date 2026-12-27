#!/usr/bin/env python3
"""Seletor, emissor e validador do contrato JSON de execução (skills/orquestrador).

Read-only por padrão (só escreve arquivo quando `--saida` é informado, de forma
atômica): lê `orquestrador.toml` (e opcionalmente `orquestrador.local.toml`) como
único ponto de resolução de configuração e emite um contrato JSON versionado e
validável com:
- versão do contrato (`versao_contrato`) e política aplicada (`politica`);
- hash SHA-256 determinístico da política não sensível (`hash_politica`);
- escopo da autorização (`escopo_autorizacao`), sem transportar prompts,
  credenciais, caminhos pessoais ou conteúdo de arquivos de permissão;
- metadados da rodada (`onda`, `projeto`, `us`, `papel`, `rodada`, `base`, `sha`);
- declaração explícita de `familia` por alias (nunca inferida só de `harness`
  ou `esforco`) e rejeição automática de modelos desconhecidos ou campos ausentes;
- separação estrita de família entre TODOS os executores do delta (`executor_familias`)
  e o revisor na seleção inicial, retomada, correção e troca por cota, mesmo
  quando os clientes (`harness`) diferirem;
- preservação do revisor ativo ainda elegível quando a cota do padrão volta,
  reavaliando a cadeia apenas em novas US;
- diferenciação explícita entre modelo `escolhido` e `observado` no pane real
  antes do envio, bloqueando apenas o despacho afetado em caso de divergência;
- detecção de alteração de SHA (`--sha-esperado` ou `--validar-contrato --sha`)
  e validação estrutural completa de contratos emitidos (`--validar-contrato`).

Códigos de saída:
  0  selecionado (ou revisor ativo mantido, ou contrato válido)
  2  erro de uso, configuração TOML inválida, política desconhecida ou contrato inválido
  3  nenhuma família distinta / nenhum candidato elegível (revisão pendente)
  4  par inválido, conflito com escolha avulsa ou modelo/executor desconhecido
  5  modelo efetivo do pane diverge do alias resolvido ou viola a família
  6  alteração de SHA ou divergência de política ao validar contrato/despacho
"""

from __future__ import annotations

import argparse
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import re
import sys
import tempfile
import tomllib
from typing import Any

CONTRATO_VERSAO = "1.0"
POLITICA_PADRAO = "separacao-familias-v1"
POLITICAS_CONHECIDAS = frozenset({"separacao-familias-v1"})

FAMILIAS_CONHECIDAS = frozenset({"gemini", "gpt", "claude", "deepseek", "glm", "kimi-k3"})

RE_SHA = re.compile(r"^[0-9a-fA-F]{7,40}$")

# Chaves proibidas no contrato para garantir que prompts, credenciais, caminhos
# pessoais ou conteúdo de arquivos de permissão nunca sejam transportados.
CHAVES_PROIBIDAS_CONTRATO = frozenset(
    {
        "prompt",
        "prompts",
        "credenciais",
        "credencial",
        "token",
        "tokens",
        "secret",
        "secrets",
        "senha",
        "password",
        "settings",
        "settings_json",
        "permissoes_arquivo",
        "permissions",
        "glab_config_dir",
    }
)

CAMPOS_OBRIGATORIOS_CONTRATO = (
    "versao_contrato",
    "politica",
    "hash_politica",
    "status",
    "acao",
    "onda",
    "projeto",
    "us",
    "papel",
    "rodada",
    "base",
    "sha",
    "escopo_autorizacao",
    "executor_familia",
    "executor_familias",
    "escolhido",
    "observado",
    "descartes",
    "proximo_reavaliar_em",
    "propagar_para_outras_us",
    "bloqueia_apenas_despacho_afetado",
)

# Mapeamento canônico de identificadores completos de modelo -> família.
# Aceita prefixo opcional de provedor (ex.: openai/, anthropic/, google/,
# deepseek/, z-ai/, zhipu/, opencode/, opencode-go/, openrouter/<provedor>/),
# mas exige o padrão completo do modelo para rejeitar identificadores inventados
# ou desconhecidos.
PADROES_MODELO_FAMILIA: tuple[tuple[re.Pattern[str], str], ...] = (
    (
        re.compile(
            r"^(?:(?:openrouter/)?google/|opencode(?:-go)?/)?gemini-[0-9]+(?:\.[0-9]+)?-neon(?:-(?:low|medium|high|xhigh))?$",
            re.IGNORECASE,
        ),
        "gemini",
    ),
    (
        re.compile(
            r"^(?:(?:openrouter/)?openai/|opencode(?:-go)?/)?gpt-[0-9]+(?:\.[0-9]+)?-(?:sol|astra)(?:-(?:low|medium|high|xhigh))?$",
            re.IGNORECASE,
        ),
        "gpt",
    ),
    (
        re.compile(
            r"^(?:(?:openrouter/)?anthropic/|opencode(?:-go)?/)?claude-(?:fable|sonnet|opus)-[0-9]+(?:[.-][0-9]+)*(?:-[0-9]{8})?(?:-(?:low|medium|high|xhigh))?$",
            re.IGNORECASE,
        ),
        "claude",
    ),
    (
        re.compile(
            r"^(?:(?:openrouter/)?deepseek/|opencode(?:-go)?/)?deepseek-(?:r[0-9]+|v[0-9]+(?:\.[0-9]+)?|chat|reasoner|coder)(?:-[a-z0-9.]+)*$",
            re.IGNORECASE,
        ),
        "deepseek",
    ),
    (
        re.compile(
            r"^(?:(?:openrouter/)?(?:zhipu|z-ai|zai)/|opencode(?:-go)?/)?glm-[0-9]+(?:\.[0-9]+)?(?:-[a-z0-9.]+)*$",
            re.IGNORECASE,
        ),
        "glm",
    ),
    (
        re.compile(
            r"^(?:(?:openrouter/)?moonshotai/|opencode(?:-go)?/)?kimi-k3\.2-flash(?:-(?:low|medium|high|xhigh))?$",
            re.IGNORECASE,
        ),
        "kimi-k3",
    ),
)

# Tokens reservados de outras famílias para impedir falsos positivos em sufixos
# livres (ex.: deepseek-v3-neon ou glm-5-astra).
TOKENS_FAMILIA_CRUZADA: dict[str, tuple[str, ...]] = {
    "deepseek": ("neon", "astra", "sol", "claude", "opus", "sonnet", "fable", "glm", "gemini", "gpt", "kimi"),
    "glm": ("neon", "astra", "sol", "claude", "opus", "sonnet", "fable", "deepseek", "gemini", "gpt", "kimi"),
    "kimi-k3": ("neon", "astra", "sol", "claude", "opus", "sonnet", "fable", "deepseek", "gemini", "gpt", "glm"),
}


def inferir_familia_do_modelo(modelo: str) -> str | None:
    """Retorna a família canônica de um modelo conhecido, ou None se desconhecido/ambíguo."""
    texto = modelo.strip()
    if not texto:
        return None
    casadas: set[str] = set()
    for padrao, familia in PADROES_MODELO_FAMILIA:
        if padrao.search(texto):
            casadas.add(familia)
    if len(casadas) != 1:
        return None
    familia = next(iter(casadas))
    proibidos = TOKENS_FAMILIA_CRUZADA.get(familia)
    if proibidos:
        sem_prefixo = texto.rsplit("/", 1)[-1].lower()
        tokens = re.split(r"[-_.]", sem_prefixo)
        if any(tok in proibidos for tok in tokens):
            return None
    return familia


def mesclar_config(base: dict[str, Any], local: dict[str, Any]) -> dict[str, Any]:
    """Mescla tabelas por nome e campos por chave; listas substituem a anterior."""
    resultado = dict(base)
    for chave, valor in local.items():
        if isinstance(valor, dict) and isinstance(resultado.get(chave), dict):
            resultado[chave] = mesclar_config(resultado[chave], valor)
        else:
            resultado[chave] = valor
    return resultado


def parse_timestamp(valor: str | None) -> datetime | None:
    if not valor:
        return None
    texto = valor.strip()
    if not texto:
        return None
    if texto.endswith("Z"):
        texto = texto[:-1] + "+00:00"
    try:
        dt = datetime.fromisoformat(texto)
    except ValueError:
        return None
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    return dt


def parse_indisponivel(itens: list[str]) -> dict[str, dict[str, str | None]]:
    """Converte `--indisponivel alias[=motivo][@reavaliar_em]` em dicionário."""
    mapa: dict[str, dict[str, str | None]] = {}
    for item in itens:
        reavaliar_em: str | None = None
        parte = item.strip()
        if not parte:
            continue
        if "@" in parte:
            parte, reavaliar_em = parte.split("@", 1)
            reavaliar_em = reavaliar_em.strip() or None
        if "=" in parte:
            nome, motivo = parte.split("=", 1)
            motivo = motivo.strip() or "cota_esgotada"
        else:
            nome = parte
            motivo = "cota_esgotada"
        nome = nome.strip()
        if nome:
            mapa[nome] = {"motivo": motivo, "reavaliar_em": reavaliar_em}
    return mapa


def parse_cotas_esgotadas(itens: list[str]) -> dict[str, str | None]:
    """Converte `--cota-esgotada grupo[=reavaliar_em]` em dicionário."""
    mapa: dict[str, str | None] = {}
    for item in itens:
        parte = item.strip()
        if not parte:
            continue
        if "=" in parte:
            grupo, reavaliar_em = parte.split("=", 1)
            mapa[grupo.strip()] = reavaliar_em.strip() or None
        else:
            mapa[parte] = None
    return mapa


def cota_ainda_esgotada(reavaliar_em: str | None, agora: datetime) -> bool:
    if not reavaliar_em:
        return True
    dt_reav = parse_timestamp(reavaliar_em)
    if dt_reav is None:
        return True
    return agora < dt_reav


def resolver_politica(config: dict[str, Any], politica_cli: str | None) -> tuple[str | None, str | None]:
    """Resolve e valida o identificador da política (CLI > raiz > [coordenador] > padrão)."""
    if politica_cli is not None:
        p = politica_cli.strip()
        if not p or p not in POLITICAS_CONHECIDAS:
            return None, f"politica_desconhecida:{politica_cli}"
        return p, None

    origem = config.get("politica")
    if origem is None and isinstance(config.get("coordenador"), dict):
        origem = config["coordenador"].get("politica")

    if origem is None:
        return POLITICA_PADRAO, None
    if not isinstance(origem, str) or origem.strip() not in POLITICAS_CONHECIDAS:
        return None, f"politica_desconhecida:{origem}"
    return origem.strip(), None


def extrair_autonomia_efetiva(config: dict[str, Any], projeto: str | None) -> dict[str, Any]:
    """Extrai apenas campos não sensíveis de `[autonomia]` com sobrescrita por projeto."""
    chaves = (
        "modo_autonomo",
        "transicoes_automaticas",
        "merge_automatico",
        "acoes_automaticas",
    )
    base = config.get("autonomia")
    efetiva: dict[str, Any] = {}
    if isinstance(base, dict):
        for k in chaves:
            if k in base:
                efetiva[k] = base[k]

    if projeto and isinstance(config.get("projetos"), dict):
        proj_cfg = config["projetos"].get(projeto)
        if isinstance(proj_cfg, dict) and isinstance(proj_cfg.get("autonomia"), dict):
            for k in chaves:
                if k in proj_cfg["autonomia"]:
                    efetiva[k] = proj_cfg["autonomia"][k]
    return efetiva


def calcular_hash_politica(
    config: dict[str, Any],
    politica: str,
    projeto: str | None = None,
) -> str:
    """Calcula SHA-256 determinístico apenas dos campos não sensíveis da política."""
    aliases_raw = config.get("aliases", {})
    selecoes_raw = config.get("selecao", [])

    aliases_limpos: dict[str, dict[str, Any]] = {}
    if isinstance(aliases_raw, dict):
        for nome in sorted(aliases_raw.keys()):
            dados = aliases_raw[nome]
            if not isinstance(dados, dict):
                continue
            aliases_limpos[nome] = {
                k: dados[k]
                for k in ("harness", "modelo", "familia", "esforco", "ambiente", "cota_grupo", "disponivel")
                if k in dados
            }

    selecoes_limpas: list[dict[str, Any]] = []
    if isinstance(selecoes_raw, list):
        for regra in selecoes_raw:
            if not isinstance(regra, dict):
                continue
            selecoes_limpas.append(
                {
                    k: regra[k]
                    for k in ("papel", "complexidade", "risco", "alias", "fallback")
                    if k in regra
                }
            )

    payload = {
        "versao_contrato": CONTRATO_VERSAO,
        "politica": politica,
        "aliases": aliases_limpos,
        "selecao": selecoes_limpas,
        "autonomia": extrair_autonomia_efetiva(config, projeto),
    }
    canonico = json.dumps(payload, sort_keys=True, separators=(",", ":"), ensure_ascii=False)
    return f"sha256:{hashlib.sha256(canonico.encode('utf-8')).hexdigest()}"


def construir_escopo_autorizacao(
    config: dict[str, Any],
    projeto: str | None,
    autorizados: set[str] | None,
    excecao_usada: bool,
    escopo_declarado: str | None,
) -> dict[str, Any]:
    autonomia = extrair_autonomia_efetiva(config, projeto)
    return {
        "escopo": escopo_declarado,
        "aliases_autorizados": sorted(autorizados) if autorizados is not None else None,
        "excecao_familia": bool(excecao_usada),
        "modo_autonomo": autonomia.get("modo_autonomo"),
        "acoes_automaticas": list(autonomia.get("acoes_automaticas", []))
        if isinstance(autonomia.get("acoes_automaticas"), list)
        else [],
        "merge_automatico": list(autonomia.get("merge_automatico", []))
        if isinstance(autonomia.get("merge_automatico"), list)
        else [],
        "transicoes_automaticas": list(autonomia.get("transicoes_automaticas", []))
        if isinstance(autonomia.get("transicoes_automaticas"), list)
        else [],
    }


def validar_alias(nome: str, dados: dict[str, Any]) -> tuple[dict[str, Any] | None, str | None]:
    """Valida a definição de um alias; retorna (info, motivo_erro)."""
    if not isinstance(dados, dict):
        return None, "alias_invalido"
    modelo = str(dados.get("modelo", "")).strip()
    harness = str(dados.get("harness", "")).strip()
    esforco = str(dados.get("esforco", "")).strip()
    familia_decl = str(dados.get("familia", "")).strip().lower()
    cota_grupo = str(dados.get("cota_grupo", "")).strip() or None

    if not harness:
        return None, "harness_ausente"
    if not modelo:
        return None, "modelo_ausente"
    if not familia_decl:
        return None, "familia_ausente"
    if familia_decl not in FAMILIAS_CONHECIDAS:
        return None, "familia_desconhecida"

    familia_modelo = inferir_familia_do_modelo(modelo)
    if familia_modelo is None:
        return None, "modelo_desconhecido"
    if familia_modelo != familia_decl:
        return None, "familia_inconsistente"
    if harness == "agy" and esforco:
        return None, "esforco_invalido_agy"

    return (
        {
            "alias": nome,
            "harness": harness,
            "modelo": modelo,
            "esforco": esforco,
            "familia": familia_decl,
            "cota_grupo": cota_grupo,
        },
        None,
    )


def encontrar_seletor(
    selecoes: list[dict[str, Any]],
    papel: str,
    complexidade: str,
    risco: str,
) -> dict[str, Any] | None:
    for regra in selecoes:
        if not isinstance(regra, dict):
            continue
        if regra.get("papel") != papel:
            continue
        regra_comp = str(regra.get("complexidade", "*"))
        regra_risco = str(regra.get("risco", "*"))
        if regra_comp not in ("*", complexidade):
            continue
        if regra_risco not in ("*", risco):
            continue
        return regra
    return None


def _expandir_lista_cli(itens: list[str]) -> list[str]:
    """Expande argumentos repetidos; preserva string vazia explícita para validação."""
    expandidos: list[str] = []
    for item in itens:
        if item == "":
            expandidos.append("")
        elif "," in item:
            expandidos.extend(part.strip() for part in item.split(","))
        else:
            expandidos.append(item)
    return expandidos


def resolver_familias_executores(
    aliases: dict[str, Any],
    executor_aliases: list[str],
    executor_modelos: list[str],
    executor_familias_decl: list[str],
) -> tuple[list[str], str | None]:
    """Resolve e valida as famílias de TODOS os executores que tocaram o delta."""
    familias: list[str] = []

    for executor_alias in _expandir_lista_cli(executor_aliases):
        alias_limpo = executor_alias.strip()
        if not alias_limpo or alias_limpo not in aliases:
            return [], f"executor_alias_inexistente:{executor_alias}"
        info, erro = validar_alias(alias_limpo, aliases[alias_limpo])
        if erro or info is None:
            return [], f"executor_invalido:{erro}"
        if info["familia"] not in familias:
            familias.append(info["familia"])

    for executor_modelo in _expandir_lista_cli(executor_modelos):
        fam_mod = inferir_familia_do_modelo(executor_modelo)
        if fam_mod is None:
            return [], f"executor_modelo_desconhecido:{executor_modelo}"
        if fam_mod not in familias:
            familias.append(fam_mod)

    for executor_familia in _expandir_lista_cli(executor_familias_decl):
        fam_decl = executor_familia.strip().lower()
        if fam_decl not in FAMILIAS_CONHECIDAS:
            return [], f"executor_familia_desconhecida:{executor_familia}"
        if fam_decl not in familias:
            familias.append(fam_decl)

    return familias, None


def avaliar_candidato(
    nome: str,
    aliases: dict[str, Any],
    executor_familias: list[str],
    autorizados: set[str] | None,
    indisponiveis: dict[str, dict[str, str | None]],
    cotas_esgotadas: dict[str, str | None],
    agora: datetime,
    excecao_autorizada: bool = False,
) -> tuple[dict[str, Any] | None, dict[str, Any] | None]:
    """Avalia um candidato; retorna (info_elegivel, registro_descarte)."""
    if not nome or nome not in aliases:
        return None, {
            "alias": nome,
            "modelo": None,
            "familia": None,
            "motivo": "alias_inexistente",
            "reavaliar_em": None,
        }

    raw = aliases[nome]
    info, erro = validar_alias(nome, raw)
    if erro or info is None:
        return None, {
            "alias": nome,
            "modelo": str(raw.get("modelo", "")).strip() or None if isinstance(raw, dict) else None,
            "familia": str(raw.get("familia", "")).strip().lower() or None if isinstance(raw, dict) else None,
            "motivo": erro,
            "reavaliar_em": None,
        }

    if raw.get("disponivel") is False:
        return None, {
            "alias": nome,
            "modelo": info["modelo"],
            "familia": info["familia"],
            "motivo": "indisponivel_config",
            "reavaliar_em": None,
        }

    if autorizados is not None and nome not in autorizados:
        return None, {
            "alias": nome,
            "modelo": info["modelo"],
            "familia": info["familia"],
            "motivo": "nao_autorizado_onda",
            "reavaliar_em": None,
        }

    if executor_familias and info["familia"] in executor_familias and not excecao_autorizada:
        return None, {
            "alias": nome,
            "modelo": info["modelo"],
            "familia": info["familia"],
            "motivo": "mesma_familia_executor",
            "reavaliar_em": None,
        }

    if nome in indisponiveis:
        ind = indisponiveis[nome]
        if cota_ainda_esgotada(ind["reavaliar_em"], agora):
            return None, {
                "alias": nome,
                "modelo": info["modelo"],
                "familia": info["familia"],
                "motivo": ind["motivo"],
                "reavaliar_em": ind["reavaliar_em"],
            }

    cota_grupo = info.get("cota_grupo")
    if cota_grupo and cota_grupo in cotas_esgotadas:
        reav = cotas_esgotadas[cota_grupo]
        if cota_ainda_esgotada(reav, agora):
            return None, {
                "alias": nome,
                "modelo": info["modelo"],
                "familia": info["familia"],
                "motivo": "cota_compartilhada_esgotada",
                "reavaliar_em": reav,
            }

    return info, None


def proximo_reavaliar(descartes: list[dict[str, Any]]) -> str | None:
    candidatos: list[tuple[datetime, str]] = []
    outros: list[str] = []
    for d in descartes:
        reav = d.get("reavaliar_em")
        if not reav:
            continue
        dt = parse_timestamp(reav)
        if dt is not None:
            candidatos.append((dt, reav))
        else:
            outros.append(reav)
    if candidatos:
        candidatos.sort(key=lambda x: x[0])
        return candidatos[0][1]
    return outros[0] if outros else None


def conferir_modelo_pane(
    escolhido: dict[str, Any],
    modelo_pane: str,
    executor_familias: list[str],
    excecao_autorizada: bool,
) -> tuple[dict[str, Any], dict[str, Any] | None]:
    """Confere o modelo efetivo do pane antes do envio.

    Retorna `(observado, erro_pane)`.
    """
    pane_limpo = modelo_pane.strip()
    fam_pane = inferir_familia_do_modelo(pane_limpo)
    if fam_pane is None:
        erro = {
            "motivo": "modelo_pane_desconhecido",
            "modelo_efetivo_pane": pane_limpo,
            "modelo_esperado": escolhido["modelo"],
        }
        obs = {
            "conferido": True,
            "modelo": pane_limpo or None,
            "familia": None,
            "divergencia": True,
            "motivo": "modelo_pane_desconhecido",
        }
        return obs, erro
    if executor_familias and fam_pane in executor_familias and not excecao_autorizada:
        erro = {
            "motivo": "modelo_pane_mesma_familia_executor",
            "modelo_efetivo_pane": pane_limpo,
            "familia_pane": fam_pane,
            "executor_familia": executor_familias[0] if len(executor_familias) == 1 else None,
            "executor_familias": executor_familias,
        }
        obs = {
            "conferido": True,
            "modelo": pane_limpo,
            "familia": fam_pane,
            "divergencia": True,
            "motivo": "modelo_pane_mesma_familia_executor",
        }
        return obs, erro
    if pane_limpo.lower() != escolhido["modelo"].lower():
        erro = {
            "motivo": "modelo_pane_divergente",
            "modelo_efetivo_pane": pane_limpo,
            "modelo_esperado": escolhido["modelo"],
        }
        obs = {
            "conferido": True,
            "modelo": pane_limpo,
            "familia": fam_pane,
            "divergencia": True,
            "motivo": "modelo_pane_divergente",
        }
        return obs, erro
    obs = {
        "conferido": True,
        "modelo": pane_limpo,
        "familia": fam_pane,
        "divergencia": False,
        "motivo": None,
    }
    return obs, None


def gravar_json_atomico(caminho: str, dados: dict[str, Any]) -> None:
    destino = Path(caminho)
    destino.parent.mkdir(parents=True, exist_ok=True)
    conteudo = json.dumps(dados, indent=2, ensure_ascii=False) + "\n"
    fd, tmp_nome = tempfile.mkstemp(prefix=f".{destino.name}.", suffix=".tmp", dir=str(destino.parent))
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(conteudo)
            f.flush()
            os.fsync(f.fileno())
        os.replace(tmp_nome, destino)
    except Exception:
        try:
            os.unlink(tmp_nome)
        except OSError:
            pass
        raise


def _contem_chaves_proibidas(obj: Any, caminho: str = "") -> list[str]:
    encontradas: list[str] = []
    if isinstance(obj, dict):
        for k, v in obj.items():
            chave_norm = str(k).strip().lower()
            rota = f"{caminho}.{k}" if caminho else str(k)
            if chave_norm in CHAVES_PROIBIDAS_CONTRATO:
                encontradas.append(rota)
            encontradas.extend(_contem_chaves_proibidas(v, rota))
    elif isinstance(obj, list):
        for idx, item in enumerate(obj):
            encontradas.extend(_contem_chaves_proibidas(item, f"{caminho}[{idx}]"))
    return encontradas


def validar_contrato_arquivo(
    caminho: str,
    sha_atual: str | None = None,
    config: dict[str, Any] | None = None,
    politica_cli: str | None = None,
    modelo_pane: str | None = None,
    base_atual: str | None = None,
) -> tuple[dict[str, Any], int]:
    """Valida um artefato de contrato JSON existente."""
    try:
        bruto = Path(caminho).read_text(encoding="utf-8")
        contrato = json.loads(bruto)
    except (OSError, json.JSONDecodeError) as exc:
        return {"status": "contrato_invalido", "motivo": "leitura_ou_json_invalido", "erro": str(exc)}, 2

    if not isinstance(contrato, dict):
        return {"status": "contrato_invalido", "motivo": "raiz_nao_objeto"}, 2

    proibidas = _contem_chaves_proibidas(contrato)
    if proibidas:
        return {
            "status": "contrato_invalido",
            "motivo": "campo_proibido_no_contrato",
            "campos_proibidos": proibidas,
        }, 2

    ausentes = [c for c in CAMPOS_OBRIGATORIOS_CONTRATO if c not in contrato]
    if ausentes:
        return {
            "status": "contrato_invalido",
            "motivo": "campo_ausente",
            "campos_ausentes": ausentes,
        }, 2

    if contrato.get("versao_contrato") != CONTRATO_VERSAO:
        return {
            "status": "contrato_invalido",
            "motivo": "versao_contrato_incompativel",
            "versao_recebida": contrato.get("versao_contrato"),
            "versao_suportada": CONTRATO_VERSAO,
        }, 2

    if contrato.get("politica") not in POLITICAS_CONHECIDAS:
        return {
            "status": "contrato_invalido",
            "motivo": "politica_desconhecida",
            "politica": contrato.get("politica"),
        }, 2

    hash_pol = contrato.get("hash_politica")
    if not isinstance(hash_pol, str) or not re.fullmatch(r"sha256:[0-9a-f]{64}", hash_pol):
        return {"status": "contrato_invalido", "motivo": "hash_politica_invalido"}, 2

    escolhido = contrato.get("escolhido")
    if not isinstance(escolhido, dict):
        return {"status": "contrato_invalido", "motivo": "escolhido_ausente_ou_invalido"}, 2
    for campo_esc in ("alias", "harness", "modelo", "familia", "esforco"):
        if campo_esc not in escolhido:
            return {
                "status": "contrato_invalido",
                "motivo": "campo_ausente",
                "campos_ausentes": [f"escolhido.{campo_esc}"],
            }, 2

    observado = contrato.get("observado")
    if not isinstance(observado, dict):
        return {"status": "contrato_invalido", "motivo": "observado_invalido"}, 2
    for campo_obs in ("conferido", "modelo", "familia", "divergencia", "motivo"):
        if campo_obs not in observado:
            return {
                "status": "contrato_invalido",
                "motivo": "campo_ausente",
                "campos_ausentes": [f"observado.{campo_obs}"],
            }, 2

    if contrato.get("status") != "selecionado":
        if contrato.get("status") == "pane_divergente" or observado.get("divergencia") is True:
            return {
                "status": "pane_divergente",
                "acao": "barrar_envio",
                "escolhido": escolhido,
                "observado": observado,
                "bloqueia_apenas_despacho_afetado": True,
                "propagar_para_outras_us": False,
            }, 5
        return {
            "status": "contrato_invalido",
            "motivo": "status_nao_executavel",
            "status_contrato": contrato.get("status"),
        }, 2

    if observado.get("divergencia") is True:
        return {
            "status": "pane_divergente",
            "acao": "barrar_envio",
            "escolhido": escolhido,
            "observado": observado,
            "bloqueia_apenas_despacho_afetado": True,
            "propagar_para_outras_us": False,
        }, 5

    fam_escolhido_mod = inferir_familia_do_modelo(str(escolhido.get("modelo", "")))
    if fam_escolhido_mod is None or fam_escolhido_mod != escolhido.get("familia"):
        return {
            "status": "contrato_invalido",
            "motivo": "escolhido_modelo_ou_familia_invalido",
        }, 2

    if observado.get("conferido") is True:
        obs_mod = str(observado.get("modelo") or "").strip()
        if (
            obs_mod.lower() != str(escolhido.get("modelo", "")).strip().lower()
            or observado.get("familia") != escolhido.get("familia")
        ):
            return {
                "status": "pane_divergente",
                "acao": "barrar_envio",
                "escolhido": escolhido,
                "observado": observado,
                "bloqueia_apenas_despacho_afetado": True,
                "propagar_para_outras_us": False,
            }, 5

    campos_id_invalidos: list[str] = []
    for campo_str in ("onda", "projeto", "us", "base"):
        val = contrato.get(campo_str)
        if not isinstance(val, str) or not val.strip():
            campos_id_invalidos.append(campo_str)
    rodada_val = contrato.get("rodada")
    if isinstance(rodada_val, bool) or not isinstance(rodada_val, int) or rodada_val < 1:
        campos_id_invalidos.append("rodada")
    if campos_id_invalidos:
        return {
            "status": "contrato_invalido",
            "motivo": "identificacao_despacho_invalida",
            "campos_invalidos": campos_id_invalidos,
        }, 2

    if not isinstance(contrato.get("descartes"), list):
        return {"status": "contrato_invalido", "motivo": "descartes_invalido"}, 2

    escopo_aut = contrato.get("escopo_autorizacao")
    if not isinstance(escopo_aut, dict):
        return {"status": "contrato_invalido", "motivo": "escopo_autorizacao_invalido"}, 2

    aliases_aut = escopo_aut.get("aliases_autorizados")
    if aliases_aut is not None:
        if not isinstance(aliases_aut, list) or not all(isinstance(a, str) for a in aliases_aut):
            return {
                "status": "contrato_invalido",
                "motivo": "escopo_autorizacao_incompativel",
                "detalhe": "aliases_autorizados inválido",
            }, 2
        if escolhido.get("alias") not in aliases_aut:
            return {
                "status": "contrato_invalido",
                "motivo": "escopo_autorizacao_incompativel",
                "detalhe": "escolhido fora de aliases_autorizados",
            }, 2

    executor_familias = contrato.get("executor_familias")
    if not isinstance(executor_familias, list):
        return {"status": "contrato_invalido", "motivo": "executor_familias_invalido"}, 2

    excecao = bool(escopo_aut.get("excecao_familia"))
    if contrato.get("papel") == "revisao" and not excecao:
        if not executor_familias:
            return {"status": "contrato_invalido", "motivo": "executor_nao_informado"}, 2
        if escolhido.get("familia") in executor_familias:
            return {"status": "contrato_invalido", "motivo": "mesma_familia_executor"}, 4

    sha_contrato = contrato.get("sha")
    if sha_contrato is not None and (not isinstance(sha_contrato, str) or not RE_SHA.fullmatch(sha_contrato)):
        return {"status": "contrato_invalido", "motivo": "sha_invalido"}, 2

    if sha_atual is not None:
        if not RE_SHA.fullmatch(sha_atual):
            return {"status": "erro_uso", "erro": f"--sha inválido: {sha_atual}"}, 2
        if sha_contrato is None or sha_contrato.lower() != sha_atual.lower():
            return {
                "status": "sha_alterado",
                "acao": "revalidar_despacho",
                "sha_contrato": sha_contrato,
                "sha_atual": sha_atual,
                "bloqueia_apenas_despacho_afetado": True,
                "propagar_para_outras_us": False,
            }, 6

    base_contrato = contrato["base"].strip()
    if base_atual is not None:
        base_cli_limpa = base_atual.strip()
        if not base_cli_limpa:
            return {"status": "erro_uso", "erro": "--base vazio"}, 2
        if base_contrato != base_cli_limpa:
            return {
                "status": "base_alterada",
                "acao": "revalidar_despacho",
                "base_contrato": base_contrato,
                "base_atual": base_cli_limpa,
                "bloqueia_apenas_despacho_afetado": True,
                "propagar_para_outras_us": False,
            }, 6

    if config is not None:
        politica_atual, erro_pol = resolver_politica(config, politica_cli)
        if erro_pol or politica_atual is None:
            return {"status": "erro_config", "motivo": erro_pol}, 2
        hash_atual = calcular_hash_politica(config, politica_atual, contrato.get("projeto"))
        if hash_atual != hash_pol:
            return {
                "status": "politica_alterada",
                "acao": "revalidar_despacho",
                "hash_politica_contrato": hash_pol,
                "hash_politica_atual": hash_atual,
                "bloqueia_apenas_despacho_afetado": True,
                "propagar_para_outras_us": False,
            }, 6

        if base_atual is None and isinstance(config.get("projetos"), dict):
            proj_cfg = config["projetos"].get(contrato.get("projeto"))
            if isinstance(proj_cfg, dict) and isinstance(proj_cfg.get("branch_base"), str):
                base_cfg = proj_cfg["branch_base"].strip()
                if base_cfg and base_cfg != base_contrato:
                    return {
                        "status": "base_alterada",
                        "acao": "revalidar_despacho",
                        "base_contrato": base_contrato,
                        "base_atual": base_cfg,
                        "bloqueia_apenas_despacho_afetado": True,
                        "propagar_para_outras_us": False,
                    }, 6

        aut_esperada = extrair_autonomia_efetiva(config, contrato.get("projeto"))
        esperado_aut = {
            "modo_autonomo": aut_esperada.get("modo_autonomo"),
            "acoes_automaticas": list(aut_esperada.get("acoes_automaticas", []))
            if isinstance(aut_esperada.get("acoes_automaticas"), list)
            else [],
            "merge_automatico": list(aut_esperada.get("merge_automatico", []))
            if isinstance(aut_esperada.get("merge_automatico"), list)
            else [],
            "transicoes_automaticas": list(aut_esperada.get("transicoes_automaticas", []))
            if isinstance(aut_esperada.get("transicoes_automaticas"), list)
            else [],
        }
        divergencias_aut = [k for k, v in esperado_aut.items() if escopo_aut.get(k) != v]
        if divergencias_aut:
            return {
                "status": "contrato_invalido",
                "motivo": "escopo_autorizacao_incompativel",
                "campos_divergentes": divergencias_aut,
            }, 2

    observado_final = observado
    if modelo_pane is not None:
        obs, erro_pane = conferir_modelo_pane(escolhido, modelo_pane, executor_familias, excecao)
        if erro_pane is not None:
            return {
                "status": "pane_divergente",
                "acao": "barrar_envio",
                "escolhido": escolhido,
                "observado": obs,
                "conferencia_pane": erro_pane,
                "bloqueia_apenas_despacho_afetado": True,
                "propagar_para_outras_us": False,
            }, 5
        observado_final = obs

    return {
        "status": "contrato_valido",
        "versao_contrato": CONTRATO_VERSAO,
        "politica": contrato["politica"],
        "hash_politica": hash_pol,
        "papel": contrato["papel"],
        "base": base_contrato,
        "sha": sha_contrato,
        "escolhido": escolhido,
        "observado": observado_final,
    }, 0


def emitir_resposta(dados: dict[str, Any], saida_arquivo: str | None) -> None:
    if saida_arquivo:
        gravar_json_atomico(saida_arquivo, dados)
    print(json.dumps(dados, ensure_ascii=False))


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Seleciona, emite e valida contrato JSON de execução a partir de orquestrador.toml."
    )
    parser.add_argument("--config", help="Caminho para orquestrador.toml")
    parser.add_argument("--local-config", help="Caminho opcional para orquestrador.local.toml")
    parser.add_argument("--politica", help="Identificador da política de seleção")
    parser.add_argument(
        "--papel",
        choices=("implementacao", "revisao", "planejamento"),
        help="Papel a resolver",
    )
    parser.add_argument("--complexidade", default="*", help="Complexidade (ex.: alta, *)")
    parser.add_argument("--risco", default="*", help="Risco (ex.: alto, *)")
    parser.add_argument("--onda", help="Identificador da onda")
    parser.add_argument("--projeto", help="Chave do projeto")
    parser.add_argument("--us", help="Identificador da US (ex.: TG-141)")
    parser.add_argument("--rodada", type=int, help="Número da rodada (>= 1)")
    parser.add_argument("--base", help="Branch base (ex.: main, develop)")
    parser.add_argument("--sha", help="SHA do commit quando disponível (7..40 hex)")
    parser.add_argument(
        "--sha-esperado",
        help="SHA esperado/anterior; se diferir de --sha, bloqueia com sha_alterado (rc 6)",
    )
    parser.add_argument(
        "--escopo-autorizacao",
        help="Descrição curta não sensível do escopo de autorização do despacho",
    )
    parser.add_argument(
        "--executor-alias",
        action="append",
        default=[],
        help="Alias de quem implementou o delta (repetível para múltiplos executores)",
    )
    parser.add_argument(
        "--executor-modelo",
        action="append",
        default=[],
        help="Modelo efetivo de quem implementou o delta (repetível para múltiplos executores)",
    )
    parser.add_argument(
        "--executor-familia",
        action="append",
        default=[],
        help="Família explícita de quem implementou o delta (repetível para múltiplos executores)",
    )
    parser.add_argument("--escolha-avulsa", help="Alias escolhido explicitamente para esta rodada")
    parser.add_argument(
        "--excecao-autorizada",
        action="store_true",
        help="Autorização explícita da pessoa para exceção de mesma família nesta US",
    )
    parser.add_argument(
        "--autorizados",
        help="Lista separada por vírgula de aliases autorizados na onda",
    )
    parser.add_argument(
        "--indisponivel",
        action="append",
        default=[],
        help="Alias indisponível no formato alias[=motivo][@reavaliar_em] (repetível)",
    )
    parser.add_argument(
        "--cota-esgotada",
        action="append",
        default=[],
        help="Grupo de cota esgotada no formato grupo[=reavaliar_em] (repetível)",
    )
    parser.add_argument("--agora", help="Timestamp ISO-8601 atual para reavaliar janelas de cota")
    parser.add_argument("--revisor-ativo", help="Alias do revisor já ativo na story")
    parser.add_argument(
        "--modelo-efetivo-pane",
        help="Modelo efetivo observado no pane antes do envio do prompt",
    )
    parser.add_argument(
        "--saida",
        help="Caminho de arquivo opcional para gravar o contrato JSON atomicamente",
    )
    parser.add_argument(
        "--validar-contrato",
        help="Valida um contrato JSON já gerado (opcionalmente conferindo --sha, --config e --modelo-efetivo-pane)",
    )

    args = parser.parse_args(argv)

    if args.local_config and args.config is None:
        print(
            json.dumps(
                {"status": "erro_uso", "erro": "--local-config exige --config"},
                ensure_ascii=False,
            )
        )
        return 2

    config: dict[str, Any] | None = None
    if args.config is not None:
        try:
            cfg_path = Path(args.config)
            with cfg_path.open("rb") as f:
                config = tomllib.load(f)
            if args.local_config:
                local_path = Path(args.local_config)
                with local_path.open("rb") as f:
                    local_cfg = tomllib.load(f)
                config = mesclar_config(config, local_cfg)
        except (OSError, tomllib.TOMLDecodeError) as exc:
            print(json.dumps({"status": "erro_config", "erro": str(exc)}, ensure_ascii=False))
            return 2

    # Modo de validação de contrato existente
    if args.validar_contrato is not None:
        resultado, rc = validar_contrato_arquivo(
            args.validar_contrato,
            sha_atual=args.sha,
            config=config,
            politica_cli=args.politica,
            modelo_pane=args.modelo_efetivo_pane,
            base_atual=args.base,
        )
        print(json.dumps(resultado, ensure_ascii=False))
        return rc

    if config is None:
        print(json.dumps({"status": "erro_uso", "erro": "--config é obrigatório"}, ensure_ascii=False))
        return 2
    if not args.papel:
        print(json.dumps({"status": "erro_uso", "erro": "--papel é obrigatório"}, ensure_ascii=False))
        return 2

    if args.rodada is not None and args.rodada < 1:
        print(json.dumps({"status": "erro_uso", "erro": "--rodada deve ser >= 1"}, ensure_ascii=False))
        return 2

    if args.sha is not None:
        if not RE_SHA.fullmatch(args.sha.strip()):
            print(json.dumps({"status": "erro_uso", "erro": f"--sha inválido: {args.sha}"}, ensure_ascii=False))
            return 2
        sha_limpo: str | None = args.sha.strip()
    else:
        sha_limpo = None

    if args.sha_esperado is not None:
        if not RE_SHA.fullmatch(args.sha_esperado.strip()):
            print(
                json.dumps(
                    {"status": "erro_uso", "erro": f"--sha-esperado inválido: {args.sha_esperado}"},
                    ensure_ascii=False,
                )
            )
            return 2
        sha_esperado_limpo: str | None = args.sha_esperado.strip()
    else:
        sha_esperado_limpo = None

    if args.escopo_autorizacao is not None and (
        "\n" in args.escopo_autorizacao
        or "\r" in args.escopo_autorizacao
        or len(args.escopo_autorizacao) > 240
    ):
        print(
            json.dumps(
                {
                    "status": "erro_uso",
                    "erro": "--escopo-autorizacao deve ser uma descrição curta de uma linha (<= 240 chars)",
                },
                ensure_ascii=False,
            )
        )
        return 2

    politica, erro_politica = resolver_politica(config, args.politica)
    if erro_politica or politica is None:
        print(
            json.dumps(
                {"status": "erro_config", "motivo": "politica_desconhecida", "erro": erro_politica},
                ensure_ascii=False,
            )
        )
        return 2

    aliases = config.get("aliases", {})
    selecoes = config.get("selecao", [])
    if not isinstance(aliases, dict) or not isinstance(selecoes, list):
        print(
            json.dumps(
                {"status": "erro_config", "erro": "aliases ou selecao com formato inválido"},
                ensure_ascii=False,
            )
        )
        return 2

    if args.agora is not None:
        agora = parse_timestamp(args.agora)
        if agora is None:
            print(
                json.dumps(
                    {"status": "erro_uso", "erro": f"--agora inválido: {args.agora}"},
                    ensure_ascii=False,
                )
            )
            return 2
    else:
        agora = datetime.now(timezone.utc)

    base_resolvida = args.base
    if base_resolvida is None and args.projeto and isinstance(config.get("projetos"), dict):
        proj_cfg = config["projetos"].get(args.projeto)
        if isinstance(proj_cfg, dict) and isinstance(proj_cfg.get("branch_base"), str):
            base_resolvida = proj_cfg["branch_base"].strip() or None

    hash_politica = calcular_hash_politica(config, politica, args.projeto)

    # Detecção de alteração de SHA antes do despacho
    if sha_esperado_limpo is not None and (
        sha_limpo is None or sha_limpo.lower() != sha_esperado_limpo.lower()
    ):
        resp_sha = {
            "versao_contrato": CONTRATO_VERSAO,
            "politica": politica,
            "hash_politica": hash_politica,
            "status": "sha_alterado",
            "acao": "revalidar_despacho",
            "onda": args.onda,
            "projeto": args.projeto,
            "us": args.us,
            "papel": args.papel,
            "rodada": args.rodada,
            "base": base_resolvida,
            "sha": sha_limpo,
            "sha_esperado": sha_esperado_limpo,
            "bloqueia_apenas_despacho_afetado": True,
            "propagar_para_outras_us": False,
        }
        emitir_resposta(resp_sha, args.saida)
        return 6

    executor_familias: list[str] = []
    if args.papel == "revisao" or args.executor_alias or args.executor_modelo or args.executor_familia:
        executor_familias, erro_exec = resolver_familias_executores(
            aliases,
            args.executor_alias,
            args.executor_modelo,
            args.executor_familia,
        )
        if not erro_exec and args.papel == "revisao" and not executor_familias:
            erro_exec = "executor_nao_informado"
        if erro_exec:
            print(
                json.dumps(
                    {
                        "versao_contrato": CONTRATO_VERSAO,
                        "politica": politica,
                        "hash_politica": hash_politica,
                        "status": "par_invalido",
                        "papel": args.papel,
                        "motivo": erro_exec,
                        "propagar_para_outras_us": False,
                    },
                    ensure_ascii=False,
                )
            )
            return 4

    executor_familia: str | None = executor_familias[0] if len(executor_familias) == 1 else None

    autorizados: set[str] | None = None
    if args.autorizados is not None:
        autorizados = {a.strip() for a in args.autorizados.split(",") if a.strip()}

    indisponiveis = parse_indisponivel(args.indisponivel)
    cotas_esgotadas = parse_cotas_esgotadas(args.cota_esgotada)

    seletor = encontrar_seletor(selecoes, args.papel, args.complexidade, args.risco)
    cadeia: list[str] = []
    if seletor is not None:
        principal = seletor.get("alias")
        if isinstance(principal, str) and principal.strip():
            cadeia.append(principal.strip())
        for fb in seletor.get("fallback", []) or []:
            if isinstance(fb, str) and fb.strip() and fb.strip() not in cadeia:
                cadeia.append(fb.strip())

    descartes: list[dict[str, Any]] = []
    escolhido: dict[str, Any] | None = None
    acao = "selecionar"
    excecao_usada = False

    # 1. Escolha avulsa explícita: honrada dentro do contrato; conflito exige exceção explícita.
    if args.escolha_avulsa is not None:
        escolha_limpa = args.escolha_avulsa.strip()
        info, descarte = avaliar_candidato(
            escolha_limpa,
            aliases,
            executor_familias,
            autorizados,
            indisponiveis,
            cotas_esgotadas,
            agora,
            excecao_autorizada=args.excecao_autorizada,
        )
        if info is not None:
            escolhido = info
            excecao_usada = bool(
                args.excecao_autorizada
                and executor_familias
                and info["familia"] in executor_familias
            )
        else:
            assert descarte is not None
            descartes.append(descarte)
            alternativas_validas: list[str] = []
            for cand in cadeia:
                if cand == escolha_limpa:
                    continue
                alt_info, alt_descarte = avaliar_candidato(
                    cand,
                    aliases,
                    executor_familias,
                    autorizados,
                    indisponiveis,
                    cotas_esgotadas,
                    agora,
                )
                if alt_info is not None:
                    alternativas_validas.append(cand)
                elif alt_descarte is not None:
                    descartes.append(alt_descarte)
            conflitos_decisao = {"mesma_familia_executor", "nao_autorizado_onda"}
            exige_decisao = descarte["motivo"] in conflitos_decisao
            status_erro = "conflito_escolha_avulsa" if exige_decisao else "par_invalido"
            print(
                json.dumps(
                    {
                        "versao_contrato": CONTRATO_VERSAO,
                        "politica": politica,
                        "hash_politica": hash_politica,
                        "status": status_erro,
                        "papel": args.papel,
                        "executor_familia": executor_familia,
                        "executor_familias": executor_familias,
                        "escolha_avulsa": args.escolha_avulsa,
                        "exige_decisao_explicita": exige_decisao,
                        "descartes": descartes,
                        "alternativas_validas": alternativas_validas,
                        "proximo_reavaliar_em": proximo_reavaliar(descartes),
                        "propagar_para_outras_us": False,
                    },
                    ensure_ascii=False,
                )
            )
            return 4

    # 2. Revisor ativo na story: manter se ainda válido (não reiniciar só porque cota voltou).
    if escolhido is None and args.revisor_ativo is not None:
        revisor_ativo_limpo = args.revisor_ativo.strip()
        if not revisor_ativo_limpo:
            print(
                json.dumps(
                    {"status": "erro_uso", "erro": "--revisor-ativo vazio"},
                    ensure_ascii=False,
                )
            )
            return 2
        info_ativo, descarte_ativo = avaliar_candidato(
            revisor_ativo_limpo,
            aliases,
            executor_familias,
            autorizados,
            indisponiveis,
            cotas_esgotadas,
            agora,
            excecao_autorizada=args.excecao_autorizada,
        )
        if info_ativo is not None:
            escolhido = info_ativo
            acao = "manter_ativo"
            excecao_usada = bool(
                args.excecao_autorizada
                and executor_familias
                and info_ativo["familia"] in executor_familias
            )
        else:
            assert descarte_ativo is not None
            descarte_ativo["revisor_ativo"] = True
            descartes.append(descarte_ativo)
            acao = "trocar"

    # 3. Cadeia de seleção preservando ordem restante, disponibilidade e autorização.
    if escolhido is None:
        if seletor is None:
            print(
                json.dumps(
                    {
                        "status": "erro_config",
                        "erro": f"nenhum seletor compatível para papel={args.papel}",
                    },
                    ensure_ascii=False,
                )
            )
            return 2

        for cand in cadeia:
            if args.revisor_ativo is not None and cand == args.revisor_ativo.strip():
                continue
            info, descarte = avaliar_candidato(
                cand,
                aliases,
                executor_familias,
                autorizados,
                indisponiveis,
                cotas_esgotadas,
                agora,
            )
            if info is not None:
                escolhido = info
                break
            assert descarte is not None
            descartes.append(descarte)

    escopo_aut = construir_escopo_autorizacao(
        config,
        args.projeto,
        autorizados,
        excecao_usada,
        args.escopo_autorizacao.strip() if args.escopo_autorizacao is not None else None,
    )

    if escolhido is None:
        resp_pendente = {
            "versao_contrato": CONTRATO_VERSAO,
            "politica": politica,
            "hash_politica": hash_politica,
            "status": "revisao_pendente" if args.papel == "revisao" else "indisponivel",
            "acao": "deixar_pendente_e_avancar_independentes",
            "onda": args.onda,
            "projeto": args.projeto,
            "us": args.us,
            "papel": args.papel,
            "rodada": args.rodada,
            "base": base_resolvida,
            "sha": sha_limpo,
            "escopo_autorizacao": escopo_aut,
            "executor_familia": executor_familia,
            "executor_familias": executor_familias,
            "liberar_capacidade": True,
            "avancar_us_independentes": True,
            "exige_decisao_explicita_para_excecao": True,
            "descartes": descartes,
            "proximo_reavaliar_em": proximo_reavaliar(descartes),
            "propagar_para_outras_us": False,
            "bloqueia_apenas_despacho_afetado": True,
        }
        emitir_resposta(resp_pendente, args.saida)
        return 3

    escolhido_limpo = {k: v for k, v in escolhido.items() if v is not None}

    # 4. Conferência do modelo efetivo do pane antes do envio (escolhido vs observado).
    observado: dict[str, Any] = {
        "conferido": False,
        "modelo": None,
        "familia": None,
        "divergencia": False,
        "motivo": None,
    }
    if args.modelo_efetivo_pane is not None:
        observado, erro_pane = conferir_modelo_pane(
            escolhido,
            args.modelo_efetivo_pane,
            executor_familias,
            excecao_usada,
        )
        if erro_pane is not None:
            resp_pane = {
                "versao_contrato": CONTRATO_VERSAO,
                "politica": politica,
                "hash_politica": hash_politica,
                "status": "pane_divergente",
                "acao": "barrar_envio",
                "onda": args.onda,
                "projeto": args.projeto,
                "us": args.us,
                "papel": args.papel,
                "rodada": args.rodada,
                "base": base_resolvida,
                "sha": sha_limpo,
                "escopo_autorizacao": escopo_aut,
                "executor_familia": executor_familia,
                "executor_familias": executor_familias,
                "escolhido": escolhido_limpo,
                "observado": observado,
                "conferencia_pane": erro_pane,
                "descartes": descartes,
                "proximo_reavaliar_em": proximo_reavaliar(descartes),
                "propagar_para_outras_us": False,
                "bloqueia_apenas_despacho_afetado": True,
            }
            emitir_resposta(resp_pane, args.saida)
            return 5

    saida: dict[str, Any] = {
        "versao_contrato": CONTRATO_VERSAO,
        "politica": politica,
        "hash_politica": hash_politica,
        "status": "selecionado",
        "acao": acao,
        "onda": args.onda,
        "projeto": args.projeto,
        "us": args.us,
        "papel": args.papel,
        "rodada": args.rodada,
        "base": base_resolvida,
        "sha": sha_limpo,
        "escopo_autorizacao": escopo_aut,
        "executor_familia": executor_familia,
        "executor_familias": executor_familias,
        "escolhido": escolhido_limpo,
        "observado": observado,
        "descartes": descartes,
        "proximo_reavaliar_em": proximo_reavaliar(descartes),
        "propagar_para_outras_us": False,
        "bloqueia_apenas_despacho_afetado": False,
    }
    if excecao_usada:
        saida["excecao_familia"] = True
    emitir_resposta(saida, args.saida)
    return 0


if __name__ == "__main__":
    sys.exit(main())
