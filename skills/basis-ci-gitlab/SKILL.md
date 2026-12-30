---
name: basis-ci-gitlab
description: >-
  Fluxo de mudança na Basis no GitLab/Taiga até a imagem publicada: worktree e branch `TG-xxx`,
  status da story, commit, MR, revisão `qa-adversarial`, `ci/pipeline.toml`, template de CI,
  Dagger, Sonar e promoção para produção. Use para dúvidas ou falhas de pipeline, Sonar,
  promote, worktree, MR ou status de story. Prefira à `basis-k8s-deploy` quando o escopo parar
  na imagem publicada no registry.
---

# CI no GitLab: do card à imagem em produção

A pipeline é declarada em **`ci/pipeline.toml`** e executada pelo orchestrator Dagger
(`github.com/BasisTI/daggerverse/orchestrator`), incluído por um `.gitlab-ci.yml` mínimo de
3–8 linhas. O mapa de imagens de `promote` é derivado dos mesmos targets do build (sem lista
paralela sujeita a drift).

Regras invariantes:
- **`develop` é staging, `main` é produção.**
- **Squash na MR feature→`develop`. Nunca squash na `develop`→`main`.**
- **Fronteira com `basis-k8s-deploy`:** esta skill vai até a imagem com tag `production-<calver>`
  no registry; manifestos, ArgoCD e operadores ficam em `basis-k8s-deploy` (aqui só lemos o
  cluster para auditar `Ready for test` / `Done` em [`references/cadeia-de-entrega.md`](references/cadeia-de-entrega.md)).

## 0. Identidade do projeto

Ordem de resolução: **prompt → `AGENTS.md` do repositório → perguntar**. Nunca deduza de
`git remote`, `find` ou semelhança de nomes.

```markdown
## Identidade do projeto

| Onde       | Valor                    |
|------------|--------------------------|
| GitLab     | basis/<repo> (id <NNNN>) |
| Taiga      | <slug> (id <NN>)         |
| Staging    | <ambiente>, ou "não há"  |
| Registry   | <group>                  |
| Sonar      | <chave>                  |
| ArgoCD app | <app>                    |
| IaC        | manifests/<app>/         |
```

## 1. Fluxo de uma mudança

```
card Taiga → worktree + branch TG-xxx (de origin/develop) → commits → MR Draft para develop
  → check-quality → revisão (qa-adversarial) → merge (squash) → publish-develop → staging
  → MR develop→main (sem squash) → promote → produção
```

- **Worktree e branch:** `git fetch origin` e `wt switch --create TG-xxx --base origin/develop`
  em `../<repo>.TG-xxx`. Retomar MR aberta usa `wt switch TG-xxx` (sem `--create`); MR já
  mergeada exige worktree e MR novos. Detalhes em [`references/worktree.md`](references/worktree.md).
- **Migração Flyway:** leva a ref da story no timestamp usado pelo projeto
  ([`basis-spring-app/references/flyway-modulith-notes.md`](../basis-spring-app/references/flyway-modulith-notes.md#naming)).
- **Commit:** verbo no infinitivo (completa *"Aplicar esse commit vai…"*), terminando com ` - TG-xxx`.
- **MR para `develop`:** abra em **Draft**, com **Delete Branch** e **Squash commits** marcados.
  Sempre cite MRs pelo link completo `[<projeto>!<iid>](https://.../-/merge_requests/<iid>)`.
- **Até devolver:** valide o `head_pipeline` no SHA atual (`check-quality` efetivo, não `skipped`;
  aguarde com `scripts/esperar-pipeline-mr.sh`). Poste evidências em comentário não resolvível e
  liste suspeitas de falso positivo do Sonar sem suprimir. Detalhes em [`references/ciclo-da-mr.md`](references/ciclo-da-mr.md).
- **Revisão e Draft:** outro agente revisa com `qa-adversarial`. Achado `Bloqueante`/`Sério`
  mantém Draft e volta ao executor; aprovada e com pré-condições cumpridas, retire o Draft e
  confira `draft=false` na forja antes de anunciar como pronta (com pré-condição pendente,
  mantenha Draft e escreva `Mesclar depois de …` na 1ª linha). Regras completas em
  [`references/revisao-da-mr.md`](references/revisao-da-mr.md).
- **MR `develop`→`main`:** **sem squash** (preserva histórico para `promote` e auditoria).

## 2. Taiga (CLI `taiga`)

Use a CLI `taiga` (skill `taiga-cli`) para ler e atualizar stories — não existe servidor MCP do
Taiga. Nomes de status vêm do board (`us_statuses`, ex.: `In progress`, `Ready for test`).

- **`In progress`:** exige registro de início (campos customizados + `assigned_users`).
- **`Ready for test`:** exige staging rodando a versão (cadeia completa até os pods).
- **`Done`:** exige registro de teste e produção rodando a versão (exceção: `Done:main` em
  `[autonomia]` do `config/orquestrador.toml` da skill `orquestrador`, onde commit na `main` basta).
- **Tags especiais:** `config` (sem efeito no comportamento da app; dispensa `qa-adversarial` e
  staging; `Done` com MR mergeada + pipeline `develop` verde) e `review` (revisão sobre código
  já mergeado; sem MR; relatório em comentário da story).
- Transições, campos customizados, bloqueio/desbloqueio e auditoria: [`references/taiga.md`](references/taiga.md).

## 3. `ci/pipeline.toml` e `.gitlab-ci.yml`

`.gitlab-ci.yml` apenas inclui o template pinado:

```yaml
include:
  - project: 'basis/iac/ci-templates'
    ref: <versão>
    file: 'templates/dagger-orchestrator.gitlab-ci.yml'
```

Projetos com módulo Dagger próprio em Go acrescentam `variables: {DAGGER_MODULE: "."}`.
Quem abre a MR precisa de permissão de leitura em `basis/iac/ci-templates` (sem ela o GitLab
falha com `Project ... not found or access denied`).

**Jobs principais do template:**

| Job | Stage | Dispara em |
|---|---|---|
| `validate-pipeline-config` | check | MR que toca `ci/pipeline.toml` |
| `check-quality` | check | MR com destino `develop` |
| `check-flyway-migrations` | check | MR que toca `db/migration/` (`v1.22.0+`) |
| `publish-develop` | build | push em `develop` |
| `sonar-branch-develop` / `sonar-branch-full` | pre-prod / check | análise de branch na `develop` e na `main` / agendamento `SONAR_FULL_SCAN=true` |
| `security-check` | check | agendamento semanal `SECURITY_SCAN=true` (OWASP Dependency-Check) |
| `check-images-ready` | pre-prod | MR `develop`→`main` e push em `main` |
| `promote-production` | promote | push em `main` |

- **Parse estrito:** chave desconhecida em `ci/pipeline.toml` falha a pipeline. Valide localmente
  na versão do orchestrator usada pelo `ref` do `.gitlab-ci.yml`:
  ```bash
  dagger call -m github.com/BasisTI/daggerverse/orchestrator@<versão> \
    --source . --config-path ci/pipeline.toml validate
  ```
- **Variáveis CI/CD:** `EXTERNAL_REGISTRY_URL`, `EXTERNAL_REGISTRY_USER`,
  `EXTERNAL_REGISTRY_PASSWORD`, `SONAR_HOST`, `SONAR_TOKEN`, `GITLAB_STATUS_TOKEN`, runner tag
  `dagger`, e opcionalmente `NVD_API_KEY` (obrigatória no job agendado `security-check`).
- <a id="merge-durante-o-publish-develop"></a>**Merge durante `publish-develop`:** a partir de `ci-templates` `v1.23.0` (`v1.23.1` com retry
  de lock), o bump reaplica sobre o head remoto da `develop`, tornando seguro mesclar outra MR
  em paralelo. Em `ref` anterior, aguarde o bump antes do próximo merge.
- Schema completo, `extra-trigger-paths`, template anotado e `security-check`:
  [`references/pipeline-toml-schema.md`](references/pipeline-toml-schema.md) e
  [`references/template-gitlab-ci.md`](references/template-gitlab-ci.md).

## 4. Rodar Dagger localmente e limites

Funções do orchestrator: `validate` · `sonar-project-keys` · `check-quality` · `security-check` ·
`check-flyway-migrations` · `publish-all` · `check-images` · `promote`.

Dois limites estruturais:
1. **DNS da VPN:** o engine Dagger não usa o DNS da VPN do host (serviços internos como Sonar
   dão erro de certificado por resolverem IP errado — rode análise Sonar no runner).
2. **Container hermético:** variáveis do GitLab não entram no build automaticamente; segredos só
   entram por flags `env:NOME` declaradas no orchestrator (`--sonar-token`, `--gitlab-token`,
   `--registry-password`, `--nvd-api-key`). Detalhes em [`references/dagger-local.md`](references/dagger-local.md).

## 5. SonarQube e promoção

- **Bootstrap obrigatório:** semeie o projeto no Sonar antes da primeira MR com
  `basis/iac/ci-templates/scripts/seed-sonar-projects.sh`, senão a primeira análise de PR falha
  com `No branch exists in Sonarqube with the name main`.
- **Primeiro gate `PASSED` pode ser vacuidade:** sem análise anterior não há período de *new code*.
- **CalVer:** `YYYY.MM.DD.<CI_PIPELINE_IID>` (contador por projeto, nunca `CI_PIPELINE_ID`),
  promovida para `production-<calver>`.
- **Pipeline `skipped` na MR `develop`→`main`:** esperada quando o topo da `develop` é o commit
  de bump com `git push -o ci.skip`; `check-images-ready` roda obrigatoriamente no push em `main`.
- Detalhes do Sonar em [`references/sonar-analise-e-quality-gate.md`](references/sonar-analise-e-quality-gate.md).

## 6. CLIs e sinais que enganam

| CLI | Uso principal |
|---|---|
| `glab` | MR, pipelines, traces. Para disparar pipeline de MR, use `glab api -X POST "projects/:id/merge_requests/<iid>/pipelines"` (não `glab ci run`, que cria pipeline de branch vazia) |
| `sonar` | `sonar qg status`, `sonar list issues`, `sonar api` (ver `basis-java-code-standards`) |
| `argocd` | Estado e sync de Application (`argocd login argocd.basis.com.br --sso`) |
| `kubectl` | Logs do Image Updater: `kubectl -n argocd logs -l app.kubernetes.io/name=argocd-image-updater --tail=100` |

Receitas completas em [`references/glab-argocd-cli.md`](references/glab-argocd-cli.md).

**Sinais que enganam:**
- `Error: cleanup failed` / `context deadline exceeded` no final do job Dagger pode ocorrer após o
  `promote` já ter concluído — leia o log até o fim.
- `crane digest ... 404 MANIFEST_UNKNOWN` no `promote` é o caminho normal ("tag ainda não existe").
- Cobertura 0% com testes passando: use `@{jacocoArgLine}` no surefire (não `${jacocoArgLine}`).
- Reactor Maven no Sonar exige `-f <módulo>/pom.xml` (não `-pl`).

## Scripts

| Script (`scripts/`) | Muta? | Uso |
|---|---|---|
| `estado-pipeline.sh` | Não | Reconcilia `ref`, variáveis, pipeline da MR e trace da 1ª falha |
| `esperar-pipeline-mr.sh` | Só `--sinais` | Aguarda pipeline do head da MR com evidência real de análise |
| `espera-arquivo.sh` | Não | Aguarda log local casar regex (`--padrao`) em segundo plano |
| `espera-processo.sh` | Não | Aguarda PID ou marcador terminar (substitui `pgrep -f`) |
| `esperar-checks-pr.sh` | Não | GitHub: aguarda checks do head do PR |
| `espera-mr-mergeavel.sh` | Não | Aguarda MR ficar mesclável (conflito/pipeline/merge) |
| `taiga-env.sh` | Não | Carrega credencial Taiga de `compose.yaml`/`.env` sem imprimir valor |
| `configurar-taiga-projeto.sh` | Só `--apply` | Cria status `Waiting for deployment` e campos customizados no board |

## References

- [`references/pipeline-toml-schema.md`](references/pipeline-toml-schema.md) — schema estrito e exemplos reais.
- [`references/template-gitlab-ci.md`](references/template-gitlab-ci.md) — template compartilhado anotado.
- [`references/sonar-analise-e-quality-gate.md`](references/sonar-analise-e-quality-gate.md) — bootstrap, tokens, cobertura e reactor.
- [`references/dagger-local.md`](references/dagger-local.md) — execução local e limites.
- [`references/glab-argocd-cli.md`](references/glab-argocd-cli.md) — receitas de `glab`, `argocd`, `sonar` e `kubectl`.
- [`references/taiga.md`](references/taiga.md) — CLI `taiga`, registros, status, `config`/`review` e auditoria.
- [`references/worktree.md`](references/worktree.md) — criar, retomar, `copy-ignored` e remover worktree.
- [`references/cadeia-de-entrega.md`](references/cadeia-de-entrega.md) — 5 elos do merge até os pods.
- [`references/ciclo-da-mr.md`](references/ciclo-da-mr.md) — abertura, `head_pipeline`, falso positivo e devolução.
- [`references/rebase-da-branch-da-us.md`](references/rebase-da-branch-da-us.md) — atualizar branch atrás da base.
- [`references/revisao-da-mr.md`](references/revisao-da-mr.md) — revisão `qa-adversarial`, Draft e recorrências.
