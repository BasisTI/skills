---
name: basis-k8s-deploy
description: >-
  Deploy e configuração de aplicações Basis no Kubernetes: Kustomize base+overlays, ArgoCD +
  Image Updater (CalVer), operadores (Postgres/RabbitMQ/Minio/MariaDB/Redis), Ingress Traefik
  e segredos cifrados (SOPS + OpenBao). Use para mudanças em `iac/argocd-apps/manifests/` ou
  wiring de env vars/secrets K8s→app. Prefira `basis-ci-gitlab` para CI, Sonar e promoção até
  a imagem no registry.
---

# Basis Kubernetes Deploy

Padrões da Basis para infra e deploy de aplicações no Kubernetes (pareada com `basis-spring-app`
e `basis-python-app`). A fronteira com `basis-ci-gitlab` é a imagem no registry com tag
`production-<calver>`: até lá é CI; daqui em diante é ArgoCD/Kustomize.

## 1. Convenções globais

- **Registry:** `basis-registry.basis.com.br/<app>/<componente>`
- **Tag CalVer:** `YYYY.MM.DD.<CI_PIPELINE_IID>` (contador por projeto; prefixo `production-`
  em produção).
- **Namespace:** um por aplicação (ex.: `identity-hub`, `licitacao`).
- **Vhost RabbitMQ:** um por aplicação, nome curto (ex.: `identityhub`).
- **ArgoCD `selfHeal`:** padrão Basis é **`selfHeal: true`**. Use `selfHeal: false` apenas
  temporariamente para debugar ou testar configurações antes de aplicar no Git.

## 2. Layout Kustomize

```
manifests/<app>/
├── base/
│   ├── apps/<componente>/   # deployment, service, kustomization, env files
│   └── rabbitmq/            # vhost, user, filas, policies
└── overlays/
    ├── staging/
    └── production/
```

- Overlays carregam `images:` (tag CalVer), `replicas:` e secrets/configs específicos de ambiente.
- Em `configMapGenerator`/`secretGenerator`, use sempre **`envs:`** (ou `literals:`), nunca
  `files:`, pois `files:` gera uma única chave com nome de arquivo que `envFrom` ignora em silêncio.
- Detalhes em [`references/kustomize-base-example.md`](references/kustomize-base-example.md).

## 3. ArgoCD + Image Updater

- App-of-apps no repositório `iac/argocd-apps`.
- Image Updater monitora o registry por regex CalVer (`^\d{4}\.\d{2}\.\d{2}[-.]\d+$` em staging;
  `^production-\d{4}\.\d{2}\.\d{2}[-.]\d+$` em produção) e faz write-back via commit Git no
  `overlays/<env>/kustomization.yaml`.
- Logs do Image Updater (Deployment `argocd-image-updater-controller`):
  ```bash
  kubectl -n argocd logs -l app.kubernetes.io/name=argocd-image-updater --tail=100
  ```
- Detalhes e Application YAML em [`references/argocd-image-updater.md`](references/argocd-image-updater.md).

## 4. Operadores e secrets

Cada aplicação roda sua própria instância de dependência (exceto RabbitMQ, que é cluster
compartilhado isolado por vhost). O **nome** do Secret é estável no `base/` (`disableNameSuffixHash: true`
quando criado por nós); apenas o **valor** muda por overlay.

| Operador | Dependência | Padrão de Secret |
|---|---|---|
| Zalando | PostgreSQL | `<user>.<cluster>.credentials.postgresql.acid.zalan.do` (`username`, `password`) — sufixos padrão: `_owner` (Flyway) e `_writer` (aplicação) |
| RabbitMQ Topology | Vhost/User/Filas | `<app>-rabbitmq` (`username`, `password`) — criado por nós (preferir SOPS) |
| Minio | Bucket/Tenant | Gerenciado pelo operador |
| MariaDB | DB/User | Gerenciado pelo operador |
| ot-container-kit | Redis | `<app>-redis-secret` (`password`) |

Snippets de `valueFrom.secretKeyRef` em [`references/operator-secret-cheatsheet.md`](references/operator-secret-cheatsheet.md).

## 5. Topologia RabbitMQ via CRDs

Quando o K8s gerencia a topologia (padrão de staging/prod):

- **Queue declara apenas identidade** (`name`, `durable`, `autoDelete`) — **sem bloco `arguments`**
  (argumentos de fila são imutáveis e exigem delete+recreate).
- **Comportamento via CRD `Policy`:** DLX único `DLX` (topic) compartilhado por vhost,
  `dead-letter-routing-key: <exchange-do-fluxo>` por fila principal e policy global de TTL
  nas DLQs (`^.*\.dlq$`).
- Manifests completos e migração de filas legadas em [`references/rabbitmq-topology-pattern.md`](references/rabbitmq-topology-pattern.md).

## 6. Interface com `basis-spring-app`

- Prefixo padrão da aplicação: `application.*` ← `APPLICATION_*` (via `envFrom`).
- Infra Spring pura usa nomes canônicos (`SPRING_DATASOURCE_*`, `SPRING_RABBITMQ_*`,
  `SPRING_DATA_REDIS_*`); omita defaults do Spring (como portas padrão `5672` ou `6379`).
- Use `env:` explícito com `secretKeyRef` para credenciais gerenciadas por operadores.

## 7. Ingress e DNS

- **`ingressClassName: traefik`** obrigatório (única IngressClass do cluster; qualquer outro
  valor é aceito sem erro e deixa o `ADDRESS` vazio).
- **`create-aws-record: "true"`** em `metadata.annotations` sempre que o host precisar resolver
  externamente (external-dns).
- **Sem bloco `tls:` nem annotation de cert-manager:** HTTPS é terminado automaticamente pelo
  certificado curinga padrão (`TLSStore/default`, `ClusterIssuer/letsencrypt-route53`).
- Modelo de referência: `manifests/foundation/overlays/production/apps/editor-bpmn/ingress.yaml`.

## 8. Esperar a mudança chegar aos pods

Use os scripts da skill em vez de laços improvisados (`rollout status` sozinho responde sucesso
sobre a versão antiga antes do sync do ArgoCD):

```bash
# Espera imagem/ConfigMap novo nos pods + rollout completo
scripts/esperar-rollout.sh --context <ctx> --namespace <ns> --deployment <nome> \
  --imagem <tag>

# Espera Application do ArgoCD sincronizar um commit direto no argocd-apps
scripts/espera-argocd-sync.sh --context <ctx> --app <app>-<env> \
  --revisao <sha> --repo <clone do argocd-apps>
```

## 9. Segredos cifrados com SOPS + OpenBao (preferencial)

Prefira cifrar Secrets novos ou alterados com SOPS usando o transit do OpenBao
(`https://openbao.basis.com.br`), decifrados pelo ArgoCD via KSOPS (`secret-generator.yaml`
referenciado em `generators:` do overlay). O `.sops.yaml` da raiz escolhe a chave pelo caminho
do overlay; antes do commit, confira que `git diff` exibe apenas `ENC[...]` nos valores.
Procedimento completo em `manifests/openbao/README.md` e no `AGENTS.md` do `argocd-apps`.

## References

- [`references/rabbitmq-topology-pattern.md`](references/rabbitmq-topology-pattern.md) — CRDs Exchange/Queue/Binding + Policy de DLX/TTL e migração de `arguments`→Policy.
- [`references/kustomize-base-example.md`](references/kustomize-base-example.md) — layout `base/` + overlays, `envs:` e `disableNameSuffixHash`.
- [`references/operator-secret-cheatsheet.md`](references/operator-secret-cheatsheet.md) — padrões de Secret para Zalando Postgres, RabbitMQ, Minio, MariaDB e Redis.
- [`references/argocd-image-updater.md`](references/argocd-image-updater.md) — Application YAML, anotações Image Updater, regex CalVer e promote.
