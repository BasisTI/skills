#!/usr/bin/env python3
"""Seletor e validador de aliases por família (skills/orquestrador).

Read-only: lê `orquestrador.toml` (e opcionalmente `orquestrador.local.toml`) e
resolve o alias de um papel aplicando:
- declaração explícita de `familia` por alias (nunca inferida só de `harness`
  ou `esforco`);
- rejeição automática de modelos desconhecidos ou com `familia` ausente /
  inconsistente;
- separação estrita de família entre quem implementou o delta e o revisor na
  seleção inicial, retomada, correção (quando o executor muda) e troca por
  cota, mesmo quando os clientes (`harness`) diferirem;
- preservação do revisor ativo ainda elegível quando a cota do padrão volta;
- registro do motivo de cada descarte e do próximo instante conhecido para
  reavaliar a cota (`reavaliar_em`), sem propagar substituições para outras US;
- conflito entre escolha avulsa e contrato aprovado (exige exceção explícita);
- conferência do modelo efetivo do pane antes do envio.

Códigos de saída:
  0  selecionado (ou revisor ativo mantido)
  2  erro de uso ou configuração TOML inválida
  3  nenhuma família distinta / nenhum candidato elegível (revisão pendente)
  4  par inválido, conflito com escolha avulsa ou modelo/executor desconhecido
  5  modelo efetivo do pane diverge do alias resolvido ou viola a família
"""

from __future__ import annotations

import argparse
from datetime import datetime, timezone
import json
from pathlib import Path
import re
import sys
import tomllib
from typing import Any

FAMILIAS_CONHECIDAS = frozenset({"gemini", "gpt", "claude", "deepseek", "glm"})

# Mapeamento canônico de identificadores completos de modelo -> família.
# Aceita prefixo opcional de provedor (ex.: openai/, anthropic/, google/,
# deepseek/, z-ai/, zhipu/, opencode-go/, openrouter/<provedor>/), mas exige o
# padrão completo do modelo para rejeitar identificadores inventados ou desconhecidos.
PADROES_MODELO_FAMILIA: tuple[tuple[re.Pattern[str], str], ...] = (
    (
        re.compile(
            r"^(?:(?:openrouter/)?google/)?gemini-[0-9]+(?:\.[0-9]+)?-neon(?:-(?:low|medium|high|xhigh))?$",
            re.IGNORECASE,
        ),
        "gemini",
    ),
    (
        re.compile(
            r"^(?:(?:openrouter/)?openai/)?gpt-[0-9]+(?:\.[0-9]+)?-(?:sol|astra)(?:-(?:low|medium|high|xhigh))?$",
            re.IGNORECASE,
        ),
        "gpt",
    ),
    (
        re.compile(
            r"^(?:(?:openrouter/)?anthropic/)?claude-(?:fable|sonnet|opus)-[0-9]+(?:[.-][0-9]+)*(?:-[0-9]{8})?$",
            re.IGNORECASE,
        ),
        "claude",
    ),
    (
        re.compile(
            r"^(?:(?:openrouter/)?deepseek/|opencode-go/)?deepseek-(?:r[0-9]+|v[0-9]+(?:\.[0-9]+)?|chat|reasoner|coder)(?:-[a-z0-9.]+)?$",
            re.IGNORECASE,
        ),
        "deepseek",
    ),
    (
        re.compile(
            r"^(?:(?:openrouter/)?(?:zhipu|z-ai|zai)/|opencode-go/)?glm-[0-9]+(?:\.[0-9]+)?(?:-[a-z0-9.]+)?$",
            re.IGNORECASE,
        ),
        "glm",
    ),
)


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
    return next(iter(casadas))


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


def validar_alias(nome: str, dados: dict[str, Any]) -> tuple[dict[str, Any] | None, str | None]:
    """Valida a definição de um alias; retorna (info, motivo_erro)."""
    modelo = str(dados.get("modelo", "")).strip()
    harness = str(dados.get("harness", "")).strip()
    esforco = str(dados.get("esforco", "")).strip()
    familia_decl = str(dados.get("familia", "")).strip().lower()
    cota_grupo = str(dados.get("cota_grupo", "")).strip() or None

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


def resolver_familia_executor(
    aliases: dict[str, Any],
    executor_alias: str | None,
    executor_modelo: str | None,
    executor_familia: str | None,
) -> tuple[str | None, str | None]:
    """Resolve e valida a família de quem implementou o delta."""
    familias: list[str] = []

    if executor_alias is not None:
        alias_limpo = executor_alias.strip()
        if not alias_limpo or alias_limpo not in aliases:
            return None, f"executor_alias_inexistente:{executor_alias}"
        info, erro = validar_alias(alias_limpo, aliases[alias_limpo])
        if erro or info is None:
            return None, f"executor_invalido:{erro}"
        familias.append(info["familia"])

    if executor_modelo is not None:
        fam_mod = inferir_familia_do_modelo(executor_modelo)
        if fam_mod is None:
            return None, f"executor_modelo_desconhecido:{executor_modelo}"
        familias.append(fam_mod)

    if executor_familia is not None:
        fam_decl = executor_familia.strip().lower()
        if fam_decl not in FAMILIAS_CONHECIDAS:
            return None, f"executor_familia_desconhecida:{executor_familia}"
        familias.append(fam_decl)

    if not familias:
        return None, None
    if len(set(familias)) > 1:
        return None, f"executor_familia_divergente:{','.join(familias)}"
    return familias[0], None


def avaliar_candidato(
    nome: str,
    aliases: dict[str, Any],
    executor_familia: str | None,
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
            "modelo": str(raw.get("modelo", "")).strip() or None,
            "familia": str(raw.get("familia", "")).strip().lower() or None,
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

    if executor_familia and info["familia"] == executor_familia and not excecao_autorizada:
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
    executor_familia: str | None,
    excecao_autorizada: bool,
) -> dict[str, Any] | None:
    """Confere o modelo efetivo do pane antes do envio; retorna erro ou None."""
    pane_limpo = modelo_pane.strip()
    fam_pane = inferir_familia_do_modelo(pane_limpo)
    if fam_pane is None:
        return {
            "motivo": "modelo_pane_desconhecido",
            "modelo_efetivo_pane": pane_limpo,
            "modelo_esperado": escolhido["modelo"],
        }
    if executor_familia and fam_pane == executor_familia and not excecao_autorizada:
        return {
            "motivo": "modelo_pane_mesma_familia_executor",
            "modelo_efetivo_pane": pane_limpo,
            "familia_pane": fam_pane,
            "executor_familia": executor_familia,
        }
    if pane_limpo.lower() != escolhido["modelo"].lower():
        return {
            "motivo": "modelo_pane_divergente",
            "modelo_efetivo_pane": pane_limpo,
            "modelo_esperado": escolhido["modelo"],
        }
    return None


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Seleciona e valida alias por família a partir de orquestrador.toml."
    )
    parser.add_argument("--config", required=True, help="Caminho para orquestrador.toml")
    parser.add_argument("--local-config", help="Caminho opcional para orquestrador.local.toml")
    parser.add_argument(
        "--papel",
        required=True,
        choices=("implementacao", "revisao", "planejamento"),
        help="Papel a resolver",
    )
    parser.add_argument("--complexidade", default="*", help="Complexidade (ex.: alta, *)")
    parser.add_argument("--risco", default="*", help="Risco (ex.: alto, *)")
    parser.add_argument("--executor-alias", help="Alias de quem implementou o delta")
    parser.add_argument("--executor-modelo", help="Modelo efetivo de quem implementou o delta")
    parser.add_argument("--executor-familia", help="Família explícita de quem implementou o delta")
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

    args = parser.parse_args(argv)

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

    executor_familia: str | None = None
    if args.papel == "revisao" or any(
        x is not None for x in (args.executor_alias, args.executor_modelo, args.executor_familia)
    ):
        executor_familia, erro_exec = resolver_familia_executor(
            aliases,
            args.executor_alias,
            args.executor_modelo,
            args.executor_familia,
        )
        if not erro_exec and args.papel == "revisao" and executor_familia is None:
            erro_exec = "executor_nao_informado"
        if erro_exec:
            print(
                json.dumps(
                    {
                        "status": "par_invalido",
                        "papel": args.papel,
                        "motivo": erro_exec,
                        "propagar_para_outras_us": False,
                    },
                    ensure_ascii=False,
                )
            )
            return 4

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
            executor_familia,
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
                and executor_familia
                and info["familia"] == executor_familia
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
                    executor_familia,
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
                        "status": status_erro,
                        "papel": args.papel,
                        "executor_familia": executor_familia,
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
            executor_familia,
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
                and executor_familia
                and info_ativo["familia"] == executor_familia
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
                executor_familia,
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

    if escolhido is None:
        print(
            json.dumps(
                {
                    "status": "revisao_pendente" if args.papel == "revisao" else "indisponivel",
                    "acao": "deixar_pendente_e_avancar_independentes",
                    "papel": args.papel,
                    "executor_familia": executor_familia,
                    "liberar_capacidade": True,
                    "avancar_us_independentes": True,
                    "exige_decisao_explicita_para_excecao": True,
                    "descartes": descartes,
                    "proximo_reavaliar_em": proximo_reavaliar(descartes),
                    "propagar_para_outras_us": False,
                },
                ensure_ascii=False,
            )
        )
        return 3

    # 4. Conferência do modelo efetivo do pane antes do envio.
    if args.modelo_efetivo_pane is not None:
        erro_pane = conferir_modelo_pane(
            escolhido,
            args.modelo_efetivo_pane,
            executor_familia,
            excecao_usada,
        )
        if erro_pane is not None:
            print(
                json.dumps(
                    {
                        "status": "pane_divergente",
                        "acao": "barrar_envio",
                        "papel": args.papel,
                        "executor_familia": executor_familia,
                        "escolhido": escolhido,
                        "conferencia_pane": erro_pane,
                        "descartes": descartes,
                        "proximo_reavaliar_em": proximo_reavaliar(descartes),
                        "propagar_para_outras_us": False,
                    },
                    ensure_ascii=False,
                )
            )
            return 5

    saida: dict[str, Any] = {
        "status": "selecionado",
        "acao": acao,
        "papel": args.papel,
        "executor_familia": executor_familia,
        "escolhido": {k: v for k, v in escolhido.items() if v is not None},
        "descartes": descartes,
        "proximo_reavaliar_em": proximo_reavaliar(descartes),
        "propagar_para_outras_us": False,
    }
    if excecao_usada:
        saida["excecao_familia"] = True
    print(json.dumps(saida, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main())
