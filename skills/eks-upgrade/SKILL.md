---
name: eks-upgrade
description: >-
  Upgrade de versão do Kubernetes em cluster AWS EKS: control plane, managed nodegroups,
  addons AWS, componentes fora do addon manager e relatório por snapshot. Use ao planejar ou
  executar upgrade do EKS, diagnosticar drain travado ou DNS quebrado pós-upgrade. Prefira à
  `basis-k8s-deploy` para ciclo de vida do cluster.
---

# Upgrade de cluster EKS

Upgrade de EKS envolve **quatro planos** que sobem separados: control plane, kubelets (nodes),
addons gerenciados pela AWS e componentes fora do addon manager. Invariantes: **uma minor por
vez** e **sem downgrade** após iniciar o control plane.

## 0. Parâmetros obrigatórios

Resolva nesta ordem (nunca adivinhe nem assuma um único resultado como confirmação):
**prompt → `AGENTS.md` do repositório → variáveis de ambiente → perguntar.**

```markdown
## Cluster EKS

- `CLUSTER_NAME`: `<nome-do-cluster>`
- `EKS_KUBECTL_CONTEXT`: `<contexto>`
- `EKS_REGION`: `<regiao>`   <!-- opcional; sem ela vale a região do perfil AWS -->
```

Se `aws eks list-clusters` voltar vazio, confira a região antes de assumir que o cluster não existe.

## 1. Pré-voo e snapshot inicial

Fotografe os quatro planos antes de qualquer alteração (a linha de base não pode ser
reconstruída depois):

```bash
scripts/coletar-estado-eks.sh --cluster "$CLUSTER_NAME" --context "$EKS_KUBECTL_CONTEXT" \
  --target <alvo> --snapshot antes.txt
```

Confirme quatro pontos antes de avançar:
1. **Versão alvo:** exatamente 1 minor à frente e em `STANDARD_SUPPORT`
   (`aws eks describe-cluster-versions`).
2. **Insights `UPGRADE_READINESS`:** todos `PASSING` (`aws eks list-insights --cluster-name "$CLUSTER_NAME" --filter categories=UPGRADE_READINESS`; inspecione qualquer item fora de `PASSING` com `describe-insight`).
3. **PDBs bloqueantes:** `kubectl --context "$EKS_KUBECTL_CONTEXT" get pdb -A`. Para operators
   que recriam PDB (Postgres, RabbitMQ, Kafka), siga [`references/drain-com-postgres-operator.md`](references/drain-com-postgres-operator.md).
4. **Componentes fora do addon manager:** verifique matriz de compatibilidade de
   `aws-load-balancer-controller`, `external-dns`, `cert-manager` e ingress controllers.

## 2. Control plane

```bash
aws eks update-cluster-version --name "$CLUSTER_NAME" --kubernetes-version <alvo>
aws eks describe-update --name "$CLUSTER_NAME" --update-id <update-id> \
  --query 'update.[status,type,errors]'
```

Aguarde `Successful` antes de tocar nos workers.

## 3. Workers (managed node groups)

Inspecione `version`, `releaseVersion`, `amiType` e `status` com `aws eks describe-nodegroup`.

- **Troca de família de AMI (`AL2_x86_64` → `AL2023_x86_64_STANDARD`) exige nodegroup novo,
  nunca update in-place:** update in-place deixa estado residual de netfilter e quebra tráfego
  `pod → ClusterIP` (enquanto testes no host passam). Roteiro em
  [`references/migracao-familia-ami.md`](references/migracao-familia-ami.md).
- **Mesma família de AMI:**
  ```bash
  aws eks update-nodegroup-version --cluster-name "$CLUSTER_NAME" \
    --nodegroup-name <nodegroup> --kubernetes-version <alvo>
  ```
- Armadilhas: o comando sai `Successful` sem recriar nodes se já estiverem na mesma
  `releaseVersion`; `--force` atropela PDBs (resolva o PDB em vez de forçar); o ASG precisa de
  capacidade e subnets em todas as AZs com volumes EBS.

## 4. Addons

Consulte a versão **default** para a minor alvo (nunca use `addonVersions[0]`, que retorna a
mais recente, não a recomendada):

```bash
aws eks describe-addon-versions --addon-name <addon> --kubernetes-version <alvo> \
  --query 'addons[0].addonVersions[?compatibilities[0].defaultVersion==`true`].addonVersion' \
  --output text
```

Atualize preservando customizações (Corefile do CoreDNS, tolerations/recursos do kube-proxy):

```bash
aws eks update-addon --cluster-name "$CLUSTER_NAME" --addon-name <addon> \
  --addon-version <versao> --resolve-conflicts PRESERVE
```

Se `aws-node` (VPC CNI) for self-managed (ausente de `list-addons`), adote como addon
gerenciado antes do upgrade dos workers.

## 5. Verificação pós-upgrade e relatório

Valide os quatro sinais (especialmente DNS **de dentro de um pod**, nunca do host do node):

```bash
kubectl --context "$EKS_KUBECTL_CONTEXT" get nodes \
  -o jsonpath='{range .items[*]}{.status.nodeInfo.kubeletVersion}{"\n"}{end}' | sort -u
kubectl --context "$EKS_KUBECTL_CONTEXT" get nodes --label-columns=topology.kubernetes.io/zone
kubectl --context "$EKS_KUBECTL_CONTEXT" get pods -A --field-selector=status.phase!=Running | head -20
kubectl --context "$EKS_KUBECTL_CONTEXT" run dnstest --rm -it --restart=Never --image=busybox:1.36 -- \
  nslookup kubernetes.default.svc.cluster.local
```

Gere o relatório por diferença entre snapshots:

```bash
scripts/coletar-estado-eks.sh --cluster "$CLUSTER_NAME" --context "$EKS_KUBECTL_CONTEXT" \
  --snapshot depois.txt
scripts/gerar-relatorio.sh --antes antes.txt --depois depois.txt
```

## Assinatura — sintoma e causa

| Sintoma | Causa |
|---|---|
| CoreDNS em loop `waiting for Kubernetes API`, mas `curl` no host funciona | Estado residual de netfilter pós-troca de AMI (`references/migracao-familia-ami.md`) |
| Pod com EBS `Pending` (`volume node affinity conflict`) | Falta node na AZ do volume EBS |
| Drain travado (`PodEvictionFailure`) | PDB bloqueando (`references/drain-com-postgres-operator.md`) |
| `update-nodegroup-version` `Successful` sem renovar nodes | Nodes já estavam na mesma `releaseVersion` |
| Customizações de CoreDNS/kube-proxy sumiram | Uso de `--resolve-conflicts OVERWRITE` |
| Node `Ready`, pods sem rede | CNI ainda inicializando ou `aws-node` self-managed desatualizado |

## Scripts e References

- [`scripts/coletar-estado-eks.sh`](scripts/coletar-estado-eks.sh) — somente leitura (com `--snapshot`, grava o arquivo indicado).
- [`scripts/gerar-relatorio.sh`](scripts/gerar-relatorio.sh) — gera `relatorio-upgrade-<cluster>-<AAAAMMDD>.md` por diff de snapshots.
- [`references/migracao-familia-ami.md`](references/migracao-familia-ami.md) — troca de família de AMI com nodegroup novo e diagnóstico de netfilter.
- [`references/drain-com-postgres-operator.md`](references/drain-com-postgres-operator.md) — ordem segura de desligamento/religamento de operator com PDB e EBS.
