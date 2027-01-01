# skills

Agent skills com os padrões de engenharia da [Basis](https://www.basis.com.br) para uso em Claude Code, Cursor, Codex, OpenCode e qualquer agente que consuma o formato `SKILL.md`.

## Skills disponíveis

| Skill | Quando ativar |
|-------|---------------|
| [`basis-ci-gitlab`](skills/basis-ci-gitlab/SKILL.md) | Fluxo de uma mudança, do card do Taiga à imagem promovida: branch `TG-xxx`, mensagem de commit, flags da MR, `ci/pipeline.toml`, o template de CI compartilhado, as funções do orchestrator Dagger, por que a análise do Sonar não rodou/não decorou/não avaliou nada, worktree por story, status verificáveis e ciclo da MR até a devolução. Traz script. |
| [`basis-k8s-deploy`](skills/basis-k8s-deploy/SKILL.md) | Deploy/infra: kustomize base+overlays, ArgoCD + Image Updater, secrets de operators (Postgres/RabbitMQ/Minio/MariaDB/Redis), segredos cifrados com SOPS + OpenBao (preferencial), tags CalVer. Pareada com `basis-ci-gitlab` — a fronteira é a imagem no registry com a tag de produção. Traz script de espera do rollout. |
| [`basis-spring-app`](skills/basis-spring-app/SKILL.md) | Apps Spring: Java LTS + Maven + Spring Modulith, `application.*` em `@ConfigurationProperties`, Postgres + Flyway, Spring Cloud Stream RabbitMQ, Thymeleaf + HTMX + Tailwind + DaisyUI, Keycloak OIDC, Actuator, dev local com Docker Compose, banner de startup + logs de DEBUG, testes de estrutura Modulith. |
| [`basis-python-app`](skills/basis-python-app/SKILL.md) | Apps Python: 3.13+ com `uv` obrigatório, ruff, pytest, Dockerfile multi-stage, workspace só com 2+ components. |
| [`basis-web-frontend`](skills/basis-web-frontend/SKILL.md) | UI web: Thymeleaf + HTMX + Tailwind v4 + DaisyUI. Qual identidade usar e por quê — as duas seguem o site institucional, com contraste WCAG medido: `basis-interno` (menu lateral navy, ação primária navy) nos sistemas internos e `basis-publico` (ação laranja, coluna única) nas aplicações públicas sem login. Espera de tela em toda operação que demora, inclusive GET pesado e download; alertas de erro e sucesso com X que fecham em 15 s. Tabelas com cabeçalho/rodapé fixos, tela cheia e densidade compacta, formulários alinhados com utilitários, página de erro padrão (nunca Whitelabel), build de CSS/JS. Corpo de e-mail em HTML na mesma identidade: moldura de 600px em tabela, com modelo e capturas. |
| [`basis-sgo-jira`](skills/basis-sgo-jira/SKILL.md) | Integração com o SGO, o Jira customizado da Basis (Server 6.3.13, REST v2, Basic Auth): criar/editar ocorrência, catálogo de campos pelo `createmeta`, TableGrid do plugin iGrid, anexos, JQL, webhooks, e por que `200` não quer dizer sucesso. Vale para Java e Python. Teste de escrita vai para o SGO de staging; a skill diz como escrever na produção sem estragar a fila de quem trabalha. |
| [`basis-multi-tenant`](skills/basis-multi-tenant/SKILL.md) | Isolamento multi-tenant em tabela única (`tenant_id`) com Row Level Security do Postgres: role da app não-dona, `FORCE ROW LEVEL SECURITY`, forma `missing_ok` da policy, contexto transaction-local, ordem das migrations e chave primária composta `(tenant_id, id)`. Traz script de verificação. |
| [`basis-java-code-standards`](skills/basis-java-code-standards/SKILL.md) | Código Java: formatação e nomes, Java moderno (records, sealed, pattern matching), exceções, nulidade/imutabilidade, coleções, `java.time`/`BigDecimal`, logging, concorrência, segurança, design de API e testes. |
| [`basis-relatorio-incidente`](skills/basis-relatorio-incidente/SKILL.md) | Nota de Incidente no padrão da equipe, em Jira wiki markup: estrutura fixa, conteúdo quantitativo, cronologia em UTC e verificação de eficácia. Vale também para incidentes de e-mail, rede e infraestrutura. |
| [`basis-skill-de-sessao`](skills/basis-skill-de-sessao/SKILL.md) | Extrai skill de diagnóstico do registro de uma sessão de agente: localiza o transcript (Claude Code e Codex), monta o dossiê, varre segredo, roteia cada achado ao seu destino e passa pelo portão do "quando **não** escrever". Traz também um modo de triagem para quando não se sabe qual sessão rendeu — procura a mesma correção reaparecendo em sessões diferentes. Traz scripts. |
| [`eks-upgrade`](skills/eks-upgrade/SKILL.md) | Upgrade de versão do Kubernetes em cluster EKS: pré-voo com upgrade insights, control plane, managed node groups, addons e verificação. Cobre troca de família de AMI (AL2→AL2023, exige nodegroup novo) e drain com operator que gerencia PDB. Recebe `$CLUSTER_NAME` e `$EKS_KUBECTL_CONTEXT` do ambiente. Traz script de coleta e gerador do relatório final por diferença entre snapshots. |
| [`bw-agentes`](skills/bw-agentes/SKILL.md) | Localizar e injetar segredos do Vaultwarden em comandos locais com `bw-agentes run`, sem manter credenciais em arquivos TXT. Separa sessão de leitura (aberta pelo operador) e escrita interativa por perfil dedicado. Traz wrapper executável, importador TOML e guia do operador. |

## Agentes

| Agente | Papel |
|--------|-------|
| [`qa-adversarial`](agents/qa-adversarial.md) | Revisor adversarial proporcional da MR: estressa a mudança contra falhas realistas, aponta complexidade acidental (over-engineering) e aprova com clareza quando os ataques seguram. Severidade ancorada no ambiente real e R2+ somente delta, conforme a revisão da `basis-ci-gitlab`. Usado como subagente no Claude Code, opencode e agy. |
| [`planejador`](agents/planejador.md) | Parceiro de planejamento: conduz a conversa para tirar as decisões da pessoa e não as toma por ela. Uma pergunta por vez, nunca responde às próprias perguntas, nenhuma pendência antes do fechamento, decisão só com fala e data. Retorno no modelo fixo da skill `orquestrador`. |

O skills CLI não instala agentes. Aponte o diretório de agentes do harness para o arquivo
do clone, para que um `git pull` traga as mudanças:

- **Claude Code:** symlink para o arquivo do clone (direto ou via `~/.agents/agents/`):

```bash
ln -sf ~/caminho/do/clone/skills/agents/qa-adversarial.md ~/.claude/agents/qa-adversarial.md
ln -sf ~/caminho/do/clone/skills/agents/planejador.md ~/.claude/agents/planejador.md
```

- **agy:** `~/.gemini/config/agents/qa-adversarial/agent.md` é um **arquivo gerado**, não link,
  porque o `agy` só concede ferramentas de shell e escrita ao agente que declara `tools` no
  frontmatter (o que conflita com o formato do Claude Code). Gere com
  `skills/orquestrador/scripts/agy-gerar-papeis.sh` (a partir do clone) e rode novamente depois
  de cada `git pull`; `agy agents` deve listá-lo. Se não listar, o coordenador entrega o arquivo
  pelo prompt quando autorizado e registra a adaptação.

## Instalação

Com [skills CLI](https://github.com/vercel-labs/skills):

```bash
# Lista as skills do repo e pergunta qual instalar
npx skills add BasisTI/skills

# Instala uma específica
npx skills add BasisTI/skills --skill basis-spring-app

# Por URL direta
npx skills add https://github.com/BasisTI/skills/tree/main/skills/basis-k8s-deploy
```

Resolve por padrão pra `main`. Pra pinar numa versão estável, use a URL com a tag:

```bash
npx skills add https://github.com/BasisTI/skills/tree/v2026.04.26/skills/basis-spring-app
```

Em projetos que usam Claude Code também é possível clonar o repo e referenciar via plugin/skills locais.

## Atualização

Instalar não assina atualização: a cópia instalada fica onde está até alguém atualizá-la.

```bash
npx skills update --global --yes     # as skills globais
npx skills update --project --yes    # as do projeto atual
```

O `update` acompanha o `main` — mudança que está só em PR aberto não chega por ele. Skill
instalada por URL com tag continua pinada naquela tag.

**Vale checar de vez em quando, porque a deriva é silenciosa.** Nada avisa que a cópia local
está atrás: a skill carregada na sessão simplesmente afirma o que o `main` já corrigiu, com
a mesma confiança. Em 2026-09-20 encontramos uma instalação 47 linhas atrás do `main`, e o
sintoma foi um agente seguindo instrução obsoleta. Ao suspeitar, compare com o `main` deste
repositório antes de tratar o conteúdo instalado como atual.

## Configuração da skill `bw-agentes`

### Pré-requisitos

- Linux com `/usr/bin/python3` 3.11+
- [Bitwarden CLI (`bw`)](https://bitwarden.com/help/cli/) instalada em um diretório confiável (`/home/linuxbrew/.linuxbrew/bin/bw`, `/usr/local/bin/bw` ou `/usr/bin/bw`) ou apontada por caminho absoluto em `[bitwarden].bw` no `config.toml`
- Instância Vaultwarden com uma organização dedicada e duas contas de membro comum confirmadas: uma para leitura (sem ocultar senhas) e outra para escrita nas coleções de destino

### Instalação e atualização

Instale a skill globalmente e exponha o wrapper `bw-agentes` no `PATH` do operador:

```bash
npx skills add BasisTI/skills --skill bw-agentes --global --agent codex
mkdir -p ~/.local/bin
ln -sf ~/.agents/skills/bw-agentes/scripts/bw-agentes ~/.local/bin/bw-agentes
```

Para atualizar, rode `npx skills update --global --yes` (ou `npx skills update --project --yes`). Se houver uma sessão de leitura aberta de uma versão anterior, encerre e abra novamente com `bw-agentes abrir`.

### Servidor, organização e aliases de projeto

Crie o diretório de estado com permissão restrita (`0700`) e o arquivo `~/.local/state/bw-agentes/config.toml` com dados do seu ambiente (exemplo fictício):

```bash
mkdir -m 0700 -p ~/.local/state/bw-agentes
```

```toml
[bitwarden]
servidor = "https://vault.exemplo.invalid"
organizacao = "Agentes - Exemplo"
# Opcional: caminho absoluto do executável bw quando fora dos diretórios confiáveis padrão
# bw = "/opt/bitwarden/bw"

[padrao]
buscar_em = ["{projeto}", "compartilhado"]

[aliases]
"acme/portal" = "app-exemplo"
"acme/api" = "api-exemplo"
```

Depois execute `bw-agentes configurar` em um terminal privado para vincular os perfis de leitura e escrita. No uso diário, o operador abre a sessão de leitura (`bw-agentes abrir --minutos 480`) e os agentes executam comandos via `bw-agentes run`. A escrita (`admin cadastrar`, `admin importar`) permanece interativa no terminal do operador.

Consulte o [guia do operador](skills/bw-agentes/references/operador.md) para detalhes de cadastro, importação com simulação e bloqueio da sessão.

**Limites desta versão:** enquanto a sessão estiver aberta, qualquer processo com acesso ao socket local do usuário pode solicitar os campos disponíveis no perfil de leitura; o reforço da proteção do socket fica para uma versão posterior. Esta entrega mantém o uso direto do wrapper, sem catálogo de ações parametrizadas.

## Versionamento

CalVer (`vYYYY.MM.DD`), alinhado com o resto dos releases da Basis:

- **`main`**: cabeça estável, sempre instalável.
- **Tags `vYYYY.MM.DD`**: snapshot pra pinning. Criadas a cada release com mudança relevante de conteúdo.
- Mudanças menores (correções de redação, links) entram direto em `main` sem tag nova.

## Estrutura de uma skill

```
skills/<nome>/
├── SKILL.md          # frontmatter (name, description) + corpo
├── references/       # snippets, exemplos, deep dives
│   ├── *.md
│   ├── *.json        # templates prontos pra uso (ex: realm Keycloak de dev)
│   └── assets/       # binários que o padrão exige (ex: logo Basis)
└── scripts/          # opcional: executáveis que a skill invoca
```

Skill com `scripts/` é executável, não só instrucional. Nesses casos: read-only por padrão,
mutação só após aprovação explícita, e uma tabela no fim do `SKILL.md` declarando o que cada
script muta. Sem caminho absoluto de máquina — a skill roda no ambiente de quem instalou.

### Caminho que depende do ambiente

Algumas skills precisam de um lugar que só existe na máquina de quem instalou: o clone do
repo de IaC, uma vault do Obsidian, um diretório de dados. A regra é **declarar o nome da
variável, nunca o valor**:

```markdown
Esta skill lê `$REPO_IAC` (clone local do repositório de manifests).
Se não estiver configurado, pergunte antes de prosseguir.
```

O valor vem da configuração de ambiente de quem instalou — no Claude Code, uma seção no
`CLAUDE.md` de usuário; em script, uma variável de ambiente de verdade:

```bash
: "${REPO_IAC:?REPO_IAC não configurado — defina antes de rodar}"
```

Duas consequências que valem mais que a convenção em si:

- **Variável guarda ponteiro, não dado.** Se a informação é uma lista que alguém mantém à
  mão (IDs de projeto, inventário de ambientes), a skill aponta para o arquivo e lê de lá.
  Copiar a lista para dentro da skill cria uma cópia que envelhece sem avisar.
- **Faltando, pergunte — não descubra.** Um `find` pela vault acha a errada quando existem
  duas, e acha com confiança. Melhor uma pergunta ("o caminho não está configurado, quer
  configurar agora?") do que um acerto silencioso na máquina errada.

O `name` do frontmatter deve ser igual ao nome do diretório — é assim que `npx skills add --skill <nome>` resolve.

O `SKILL.md` é o ponto de entrada — descreve quando ativar e link pra referências. As `references/*.md` ficam dentro da pasta da skill, então o install via `npx skills add` leva tudo junto.

## Origem e contribuição

Estas skills foram extraídas do projeto [identity-hub](https://github.com/BasisTI/identity-hub) (`docs/skills/`) durante a consolidação dos padrões de engenharia da Basis. O canônico continua sendo este repo — atualizações entram aqui primeiro e são propagadas pros projetos quando relevante.

Pra propor mudança, abra MR/PR neste repo. Conteúdo deve ser descritivo do padrão Basis atual, não de uma app específica — exemplos genéricos com `<projeto>`, `<app>`, etc.

## Licença

[Apache License 2.0](LICENSE).
