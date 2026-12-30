# Receitas de CLI: `glab`, `argocd`, `sonar`, `kubectl`

Comandos verificados em uso real. Onde há uma forma óbvia que não funciona, ela está
anotada — é o que economiza o ciclo perdido.

## `glab`

### Descobrir o contexto

```bash
glab config get host                        # host configurado
glab repo view -F json --jq '.id'           # id numérico do projeto
```

O id numérico é o que a API pede em `projects/:id`, e é uma das seis chaves do mapa de
identidade do projeto.

### Validar o YAML antes de disparar

```bash
glab ci lint
```

### Rodar a pipeline de uma MR

```bash
glab api -X POST "projects/:id/merge_requests/<iid>/pipelines"
```

**`glab ci run` não serve aqui.** Ele cria pipeline de **branch**, e ela nasce vazia — os
jobs de check têm `rules: if: $CI_PIPELINE_SOURCE == 'merge_request_event'` e nenhum deles
casa. O resultado é uma pipeline sem job, que parece "a CI está quebrada" e é só o gatilho
errado. É a armadilha mais provável, porque `glab ci run` é o comando que se tenta primeiro.

### Investigar uma pipeline

```bash
glab api "projects/:id/pipelines/<pipeline_id>/jobs"     # jobs e status
glab api "projects/:id/jobs/<job_id>/trace"              # log completo do job
```

O `trace` é texto puro. Para achar a causa num log longo, filtre pelo fim — o erro real
costuma estar antes do ruído de shutdown (ver `dagger-local.md`).

A pipeline de uma MR se lê na própria MR, pelo `head_pipeline`, e só vale se o SHA dela for
o head da MR — logo depois de um push, ela ainda é a do SHA anterior:

```bash
glab mr view <mr> --output json | jq '{sha, head_pipeline: {id: .head_pipeline.id, sha: .head_pipeline.sha, status: .head_pipeline.status, web_url: .head_pipeline.web_url}}'
```

Critérios de aceite e o ciclo completo em `ciclo-da-mr.md`.

### Variáveis de CI

```bash
glab variable list        # do projeto
glab variable list -g     # do grupo
```

Lista **nomes**, não valores. Serve para confirmar que as seis variáveis exigidas pelo
template existem.

### Abrir MR com descrição longa

```bash
glab mr create \
  --source-branch TG-58 \
  --target-branch develop \
  --title "Corrigir configuração de volume no docker-compose - TG-58" \
  --description "$(cat <<'EOF'
## O que muda

...markdown...
EOF
)"
```

O heredoc com `'EOF'` entre aspas evita que `$`, crase e `!` da descrição sejam
interpretados pelo shell.

Lembre das flags do fluxo: **Delete Branch e Squash** na MR para `develop`; **sem Squash** na
MR de `develop` para `main`.

### Consulta por caminho, quando `:id` não serve

```bash
glab api "projects/basis%2F<repo>/merge_requests/<iid>"
```

O `/` do caminho vira `%2F`.

### Conferir acesso a um projeto

```bash
glab api "projects/<id>/members/all" | grep <usuário>
```

É o diagnóstico de `Project not found or access denied` no `include:` — a mensagem é
ambígua de propósito e não distingue "não existe" de "sem permissão".

## `argocd`

```bash
argocd login argocd.basis.com.br --sso
```

Abre uma janela do browser para autenticar no Keycloak. **Um agente não completa esse
login** — se a sessão expirou, peça à pessoa que rode o comando; não tente contornar.

```bash
argocd app sync <app>-<env>
```

O resto do ciclo de vida da Application é `basis-k8s-deploy`.

## `sonar`

Testado com a CLI v1.11.0. **O comando é `sonar auth login`** — subcomando, não um executável
`sonar-auth-login`. O token fica no keychain do sistema, então o agente usa a sessão de quem
fez o login, sem token em arquivo nem em variável.

```bash
sonar auth login                 # autentica
sonar auth status                # confere sem tentar adivinhar
sonar analyze --file <arquivo>   # só a varredura de segredos, local; não analisa regras (ver abaixo)
sonar api GET "/api/<endpoint>"   # chamada autenticada à Web API

# por que o quality gate da MR reprovou: condição a condição, com arquivo e linha
sonar qg status -p <chave> --pull-request <iid>
# todas as issues abertas da MR, inclusive as fora do diff, que o bot não comenta
sonar list issues -p <chave> --pull-request <iid> --statuses OPEN
```

**`sonar analyze` não analisa regras no nosso servidor.** O SonarQube Server é Community (25.8):
a parte de regras do `analyze` (Vortex, server-side) devolve `404 Resource not found`, e só a
varredura de segredos roda, local. Não use o comando para antecipar achados antes do commit.
Os achados de regras vêm da pipeline (`check-quality`): leia-os com `sonar qg status` e
`sonar list issues` depois que a pipeline da MR rodar (o `check-quality` só roda em MR com
destino `develop`).

`sonar auth status` é o que um agente deve rodar antes de assumir que há sessão — é barato e
evita interpretar um 401 como problema de configuração. Um `curl` anônimo na Web API devolve
401 mesmo com a CLI conectada.

A saída de `list issues` traz uma linha `Using project key: …` antes do JSON; para o `jq`,
filtre com `sed -n '/^{/,$p'`.

Endpoints úteis para os diagnósticos de `sonar-analise-e-quality-gate.md`:

```bash
sonar api GET "/api/project_pull_requests/list?project=<chave>"   # a MR virou PR analysis?
sonar api GET "/api/project_analyses/search?project=<chave>"      # havia análise anterior?
```

## `kubectl`

Só um uso pertence a esta skill — o resto é `basis-k8s-deploy`.

Quando a imagem foi promovida e a versão não subiu em produção, o log do Image Updater diz
se ele viu a tag:

```bash
# Deployment: argocd-image-updater-controller (o filtro por label funciona para Deployment e pods)
kubectl -n argocd logs -l app.kubernetes.io/name=argocd-image-updater --tail=100
```

No contexto de produção. Se ele não menciona a aplicação, o problema está antes: ou a tag
não bate com o `allow-tags` da Application, ou o `promote` não rodou.

A convenção viva de tag é `production-\d{4}\.\d{2}\.\d{2}[-.]\d+`. Um projeto legado usa
`producao-[0-9.]+`, em português — não sirva de modelo.

## Nota de shell

Os exemplos são POSIX. Laço em fish (`for i in (seq 1 60) ... end`) falha com `parse error
near 'end'` quando o comando é executado por um agente, porque o ambiente de execução é `sh`
mesmo quando o shell interativo é fish. Use `for i in $(seq 1 60); do ... done`.
