# ArgoCD + Image Updater (CalVer)

Padrão Basis pra deploy contínuo: ArgoCD sincroniza manifests de Git, Image Updater monitora o registry e atualiza tags via commit no repo de manifests.

## Convenção de versão: CalVer

Formato: `YYYY.MM.DD.<Seq>` onde `Seq` é o `CI_PIPELINE_IID` do GitLab — o contador **por
projeto**, contíguo, começando em 1 em cada repositório.

Não confunda com `CI_PIPELINE_ID`, que é global da instância e não-contíguo. A tag é montada
em bash no `before_script` do template compartilhado, não dentro do Dagger:

```sh
export APP_VERSION="$(date +%Y.%m.%d).$CI_PIPELINE_IID"
```

Como o `Seq` é por projeto, duas aplicações podem ter a mesma tag no mesmo dia — a
unicidade vem do caminho completo no registry (`<registry>/<grupo>/<imagem>:<tag>`), não da
tag isolada.

Exemplos:
- `2026.04.23.11`
- `2026.04.24.187`
- `2026.04.25.4`

Vantagens:
- Lex/string sort = ordem cronológica → ArgoCD Image Updater "latest strategy" funciona naturalmente
- Não há ambiguidade temporal (semver não diz quando)
- O `Seq` único permite múltiplos builds no mesmo dia sem colisão

## ArgoCD Application

Uma Application por (app, ambiente). Vivem em `argocd-applications/<env>/applications/<app>.yaml`.

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: <app>-<env>
  namespace: argocd
  annotations:
    argocd-image-updater.argoproj.io/git-branch: main
    argocd-image-updater.argoproj.io/image-list: |
      core=basis-registry.basis.com.br/<app>/core,
      ingress=basis-registry.basis.com.br/<app>/ingress
    argocd-image-updater.argoproj.io/core.allow-tags: regexp:^\d{4}\.\d{2}\.\d{2}[-.]\d+$
    argocd-image-updater.argoproj.io/core.update-strategy: latest
    argocd-image-updater.argoproj.io/ingress.allow-tags: regexp:^\d{4}\.\d{2}\.\d{2}[-.]\d+$
    argocd-image-updater.argoproj.io/ingress.update-strategy: latest
    argocd-image-updater.argoproj.io/write-back-method: git
    argocd-image-updater.argoproj.io/write-back-target: kustomization
spec:
  destination:
    name: ''
    namespace: <app>
    server: https://<cluster-host>:6443
  source:
    path: manifests/<app>/overlays/<env>
    repoURL: https://gitlab.basis.com.br/basis/iac/argocd-apps.git
    targetRevision: HEAD
  project: infraestrutura
  syncPolicy:
    automated:
      prune: true
      selfHeal: true
    syncOptions:
      - CreateNamespace=true
```

## Anotações do Image Updater explicadas

| Anotação | Função |
|----------|--------|
| `image-list: <alias>=<image>,…` | Lista imagens monitoradas. Alias é referenciado nas demais anotações |
| `<alias>.allow-tags: regexp:^\d{4}\.\d{2}\.\d{2}[-.]\d+$` | Filtro: aceita só tags CalVer (separador `.` ou `-`) |
| `<alias>.update-strategy: latest` | Pega a tag mais recente que casa o regex (ordem lex) |
| `git-branch: main` | Branch do repo de manifests onde o write-back commita |
| `write-back-method: git` | Atualiza Git (commit + push), não diretamente o cluster |
| `write-back-target: kustomization` | Atualiza o `images:` block do `kustomization.yaml` (não anota direto na Application) |

## Fluxo end-to-end

```
[Push código]
    ↓
[GitLab CI: job `publish-develop` do template compartilhado]
    ↓
[orchestrator Dagger builda e publica com tag CalVer YYYY.MM.DD.<CI_PIPELINE_IID>]
    ↓
[Image Updater (rodando no cluster) detecta nova tag matching regex]
    ↓
[Commit em iac/argocd-apps na branch main alterando overlays/<env>/kustomization.yaml]
    ↓
[ArgoCD detecta diff no Git → sync → kustomize build → kubectl apply]
    ↓
[Pods novos sobem com nova imagem]
```

Não há intervenção humana entre push de código e pod novo no cluster (em staging). Em production, geralmente promote manual via Image Updater para production target.

## Promote staging → production

Padrão Basis: Image Updater do staging atualiza com tag mais recente; promote pra production é controlado.

Duas opções:

**A) Tag específica em production**: Application de production com `update-strategy: digest` ou tag manual no kustomization. O promote é o job `promote-production` do template compartilhado, disparado por push em `main` — ele copia a imagem para `production-<calver>`. Detalhes em `basis-ci-gitlab` §7.

**B) Lag controlado**: Image Updater de production com filtro de tag mais restritivo (ex: só tags com prefix `release-` ou que passaram em staging). Atualização automática mas com delay garantido.

Padrão atual identity-hub: A — production overlay pinned manualmente, image updater só ativo em staging implicitamente (mesmo regex, mas dev controla via git).

## Verificar status

```bash
# Ver Application
kubectl -n argocd get application <app>-<env> -o yaml

# Ver últimos events do Image Updater (o filtro por label funciona para Deployment e pods)
kubectl -n argocd logs -l app.kubernetes.io/name=argocd-image-updater --tail=100 | grep <app>
# Deployment: argocd-image-updater-controller

# Forçar sync
argocd app sync <app>-<env>
```

Para esperar a mudança chegar aos pods depois de um push de imagem, **não** use o sync: o
SHA que você conhece é o do repositório da aplicação, e o commit do `argocd-apps` é feito
pelo Image Updater, que você não conhece (esse SHA nunca aparece em
`status.sync.revision`). Espere pela imagem com
`scripts/esperar-rollout.sh --context <ctx> --namespace <ns> --deployment <nome> --imagem <tag>`
(§9 do `SKILL.md`). `scripts/espera-argocd-sync.sh` serve para um commit direto no
`argocd-apps`, com `--revisao` e `--repo`.

## Anti-padrões

- **Tag `latest` em produção** — Image Updater não consegue ordenar; deploy não-determinístico
- **Regex muito permissiva** (`.*`) — pode pegar tags de teste, hot-fix, anything → deploy de coisa não-validada
- **`write-back-method: argocd`** (anotação direta na Application) — não atualiza o repo de manifests; `git pull && kustomize build` localmente mostra estado inconsistente
- **`automated.selfHeal: false` permanente** — padrão Basis é `selfHeal: true`; desligar (`selfHeal: false`) só temporariamente para debugar ou testar configurações antes de aplicar no Git
- **Branch `develop` em vez de `main` para write-back** — depende do projeto, mas precisa bater com o que ArgoCD lê em `targetRevision: HEAD`
- **CalVer sem `Seq`** (`YYYY.MM.DD`) — colisão em múltiplos builds no mesmo dia, push é rejeitado ou sobrescreve
