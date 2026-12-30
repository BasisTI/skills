---
name: basis-python-app
description: >-
  Padrões da Basis para aplicações Python: Python 3.13+, `uv` obrigatório, `ruff`, `pytest`,
  Dockerfile multi-stage e layout single-component vs workspace. Use ao criar, estender ou
  refatorar projetos Python ou configurar targets Python no `ci/pipeline.toml`. Para pipeline,
  Sonar e promoção, use `basis-ci-gitlab`.
---

# Basis Python Application

Padrões da Basis para apps Python (pareada com `basis-k8s-deploy`, `basis-ci-gitlab` e, para
integração com SGO/Jira, `basis-sgo-jira`).

## 1. Stack padrão

- **Python:** 3.13+ (`requires-python = "~=3.13.0"`).
- **Build/dependências:** `uv` obrigatório (sem `pip`, `poetry`, `hatch`, `pipenv` ou `requirements.txt`).
- **Lint/format:** `ruff`; **Testes:** `pytest` + `pytest-asyncio`.
- **Imagem:** Dockerfile multi-stage com `uv sync --frozen` (`ghcr.io/astral-sh/uv:<ver>-python3.13-trixie-slim` → `python:3.13-slim-trixie`).
- **CI:** declarativa via `ci/pipeline.toml` com o orchestrator do Daggerverse (`basis-ci-gitlab`).
  Quando o projeto exige customização própria de pipeline (ex.: `colaboradados`), a linguagem
  padrão do módulo Dagger é **Go**.

## 2. Layout: flat vs workspace

- **Single-component (1 app, sem libs internas):** `pyproject.toml`, `uv.lock`, `Dockerfile`, `src/<app>/`, `tests/` na raiz.
- **Workspace (2+ componentes):** `pyproject.toml` + `uv.lock` na raiz, `apps/<app>/`, `libs/<lib>/`, `scripts/<job>/`. Promova de flat para workspace só quando surgir um segundo componente.

Modelos completos em [`references/pyproject-skeleton.md`](references/pyproject-skeleton.md) e
[`references/dockerfile-uv-multistage.md`](references/dockerfile-uv-multistage.md).

## 3. Dependências, lint e testes

- Pinar versões exatas (`==`) em produção; deps internas do workspace via
  `[tool.uv.sources] <pkg> = { workspace = true }`; dev deps em `[dependency-groups]` (PEP 735).
- Configuração padrão no `pyproject.toml`: `ruff` com `line-length = 100`, `target-version = "py313"`,
  `select = ["E", "F", "W", "I", "N", "UP", "B", "C4", "SIM"]`, e `pytest` com `asyncio_mode = "auto"`.
- Comandos (sempre na raiz): `uv sync --group dev`, `uv run ruff check`, `uv run ruff format`, `uv run pytest`.

## 4. Target no `ci/pipeline.toml`

| Situação | `type` | Observação |
|---|---|---|
| Projeto Python autocontido | `uv` | `pyproject.toml` no próprio `path` |
| Componente em **workspace `uv`** | `dockerfile` | `source-path = "."` (para acessar `uv.lock` da raiz) e `version-file` explícito |

Para Sonar em target `type = "dockerfile"`, declare `quality-type = "uv"`.

## 5. Interface com `basis-k8s-deploy`

- **Imagem:** tag CalVer `YYYY.MM.DD.<CI_PIPELINE_IID>` (contador por projeto; nunca `CI_PIPELINE_ID`).
- **Probes K8s:** web/HTTP expõe `/health` (nunca `/actuator/health`); Job/CronJob sem probes;
  worker via TCP socket ou `uv run python -c "import sys; sys.exit(0)"`.
- **Env vars e secrets:** convenção `APPLICATION_*` (Pydantic Settings) e `secretKeyRef`
  (`basis-k8s-deploy/references/operator-secret-cheatsheet.md`).

## References

- [`references/pyproject-skeleton.md`](references/pyproject-skeleton.md) — skeletons flat e workspace `uv`.
- [`references/dockerfile-uv-multistage.md`](references/dockerfile-uv-multistage.md) — Dockerfile multi-stage com `uv sync --frozen` e usuário não-root.
