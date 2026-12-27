# A revisão da MR

Da MR devolvida ([`ciclo-da-mr.md`](ciclo-da-mr.md)) até ela estar pronta para o merge. A
revisão é uma rodada própria, feita por **outro agente**, com o `qa-adversarial`: o revisor
executa engenharia adversarial proporcional — estressa a MR contra falhas realistas de
produção, dados e segurança, exige caso concreto para cada achado e aprova com clareza
quando o código segura os ataques. O valor dele é não carregar a intenção de quem escreveu —
por isso nunca é o executor revendo o próprio trabalho. Quem mescla é a política do projeto
ou do coordenador (a `[autonomia]` da skill `orquestrador`): merge humano por padrão,
automático só na `develop` e só com as condições no head. O revisor nunca mescla.

Story com a tag `config` não passa por esta revisão
([`taiga-mcp.md`](taiga-mcp.md#mudança-de-configuração-tag-config)). Código que já foi mergeado sem esta revisão se revisa numa story com a tag `review`
([`taiga-mcp.md`](taiga-mcp.md#revisão-global-tag-review)).

## 1. Lançar o revisor

Quem lança é quem lançou o executor — o orquestrador, ou quem pediu —, logo depois do
desfecho `devolvida`, e com a MR ainda **aberta**: `glab mr view <mr> --output json | jq
.state` antes de lançar. MR mergeada não se revisa aqui; vira story com a tag `review`. **Harness, modelo e esforço se escolhem como os da implementação:**
vêm de quem pediu; se não vieram, pergunte antes de lançar. A escolha da implementação não
passa para a revisão sem que alguém a repita.

O `qa-adversarial` é um agente instalado no harness (subagente no Claude Code e no
opencode), versionado em `agents/qa-adversarial.md` do `BasisTI/skills`. Se o harness escolhido não o tem, pergunte — revisão sem ele é outra revisão.

O pacote do revisor:

- a story (`taiga_stories_get`): os critérios de aceite são o que a MR precisa cumprir;
- o link da MR e o relatório de devolução, com as evidências e as suspeitas de falso
  positivo do Sonar;
- o worktree da story, para ler e rodar testes; o diff é `origin/develop...TG-xx`;
- o **escopo da rodada** (abaixo);
- em story crítica — segurança, integridade de dados —, o **modelo de ameaça** (quem é o
  adversário, por onde a entrada chega) e os **limites aceitos**.

O revisor **não edita** o worktree nem empurra na branch: o diagnóstico é dele, a correção é
do executor. Script de reprodução fica fora da árvore do código.

### Escopo por rodada

A **R1** é a revisão completa (critérios de aceite e, em story crítica, o modelo de ameaça
do pacote). Da **R2 em diante (somente delta)**, a rodada confirma as correções no SHA novo
e verifica regressões reais introduzidas pelo diff da correção. Pacote de R≥2 foca
estritamente no delta; achado novo fora do delta ou sem produtor real no nosso ambiente fica
em `Menor` (ou limite documentado) e não abre rodada nova.

### Severidade ancorada no ambiente real e proporcionalidade

Achado `Bloqueante` ou `Sério` nomeia o projeto, consumidor ou configuração real nossa onde
o caso ocorre. Entrada sintética, injeção artificial de falhas sem produtor real ou hipótese
não verificada fica em `Menor` ou limite documentado no resumo.

**Proporcionalidade e simplicidade:** se mitigar um cenário improvável exige complexidade
acidental desproporcional (locks aninhados, máquinas de estado paralelas, centenas de linhas
extras fora do objetivo da story), rebaixe o cenário para `Menor` ou limite documentado e
aponte o over-engineering como achado `Sério`, recomendando um desenho mais simples.

## 2. Registrar o resultado na MR

- Cada achado `Bloqueante` ou `Sério` vira uma **discussão resolvível**, no formato do
  `qa-adversarial` (onde, caso, esperado, acontece, como sei). Resolvível porque é o que
  segura o merge em projeto que exige todas as discussões resolvidas.
- O resumo — desfecho, achados `Menor`, suspeitas sem caso construído e a seção `O que
  tentei e não quebrou` — vai num comentário não resolvível.

```sh
glab mr note create <mr> -m "<achado no formato do qa-adversarial>"
glab mr note create <mr> --resolvable=false -m "<resumo da revisão>"
```

Quem resolve uma discussão de achado é a rodada de revisão seguinte, ao confirmar a
correção no SHA novo — nunca o executor.

## 3. Os dois desfechos

**Aprovada** — nenhum achado `Bloqueante` nem `Sério`, e a pipeline do SHA revisado aceita
([`ciclo-da-mr.md`](ciclo-da-mr.md#2-vincular-a-pipeline-ao-sha-revisado)) — diagnóstico
antecipado de falha nunca antecipa aceite, e antes do merge revalidam-se head, origem da
pipeline (`merge_request_event`), pipeline completa, `check-quality` efetivo, Sonar, revisão e
discussões (a TG-247 foi aprovada com o CI vermelho). Com a pré-condição cumprida, o Draft sai
(`glab mr update <mr> --ready`) e nunca antes da aprovação: é o sinal de que a MR pode ser mesclada. Quem o tira e em que condição está em
[Pronta não convive com Draft](#pronta-não-convive-com-draft). A story
segue em `In progress`, e a MR aguarda o merge, que segue
a política do projeto ou do coordenador (pessoa, ou o coordenador na `develop`). Aprovar a MR
no GitLab é da pessoa; o revisor não aprova nem mescla.

**Com achados** — ao menos um `Bloqueante` ou `Sério`. A MR **continua em Draft**, onde nasceu
([`ciclo-da-mr.md`](ciclo-da-mr.md#1-abrir-a-mr)); se alguém a tirou, o revisor a devolve
(`glab mr update <mr> --draft`). O GitLab recusa o merge de MR em Draft, e é isso que impede
alguém de mergear a MR antes da correção. Na US #15 do `plataforma-iac`, a MR !27 foi
mergeada com dois achados `Sério` em aberto, e a correção pronta ficou sem MR onde entrar; na
!296 do `portal-liven` (TG-53), aberta sem Draft, o merge veio com a revisão ainda rodando.
A story **segue em `In progress`**: as idas e voltas entre revisor e executor acontecem
dentro dela, e o Draft da MR é a barreira entre a devolução e o merge e o que diz que há
correção pendente. Que a US está em revisão, e em qual rodada, a Central mostra. A próxima rodada
do executor retoma o mesmo worktree e a mesma MR ([`worktree.md`](worktree.md#retomar)),
corrige, devolve de novo pelo [`ciclo-da-mr.md`](ciclo-da-mr.md), e a revisão roda outra
vez sobre o SHA novo.

## Pronta não convive com Draft

Regra sem exceção: **MR ou PR anunciada como pronta não pode estar em Draft.** Vale para código
e IaC, com merge humano ou automático. "Pronta" é o que se diz à pessoa ("aprovada, pode
mesclar"), no relatório, no comentário do Taiga e na Central; se o Draft ainda está lá, a
pessoa pergunta se é para mesclar mesmo (a !541 de `basis/iac/argocd-apps`, mesclada em 2026-11-03) ou tira o
Draft e mescla por conta própria (a !507). Cerca de 8 ocorrências em 7 sessões.

1. **Aprovada e com a pré-condição cumprida:** o Draft sai. Quem o tira é o revisor ao
   aprovar; se ele não o fez, o coordenador (com `"tirar-draft"` na lista) ou a pessoa, e
   sem orquestrador, quem pediu a revisão. Quem anuncia confere `draft=false`
   **imediatamente antes** de anunciar, na forja e não no que se lembra de ter feito:
   `glab mr view <mr> --output json | jq .draft` (GitLab), `gh pr view <pr> --json isDraft`
   (GitHub). Veio `true`, não anuncie: tire o Draft (`glab mr update <mr> --ready`,
   `gh pr ready <pr>`) e confira de novo.
2. **Depende de algo ainda não cumprido** (outra MR a mesclar, release, janela, confirmação da
   pessoa): a MR **fica em Draft** e a **primeira linha da descrição** diz `Mesclar depois de
   <o quê>`. Ela não é anunciada como pronta; é anunciada como "aprovada, em Draft até
   <pré-condição>". Quem escreve a linha é quem constata a pré-condição (o executor ao abrir; o
   revisor, se ela surge na revisão), e quem a retira é quem tira o Draft. O coordenador (ou
   quem pediu a revisão) acompanha, tira o Draft **só quando a pré-condição estiver cumprida**,
   confere `draft=false` e só então avisa. Cumprida, a primeira linha sai da descrição.
3. **Série empilhada** (MRs que tocam o mesmo código e só mesclam em ordem): só a próxima da
   fila fica pronta; as demais ficam em Draft, cada uma com `Mesclar depois de <MR anterior>`.
   Mesclada uma, se a seguinte ficou atrás da base, o coordenador traz a base e confirma o delta
   ([regra](../../orquestrador/references/revisao-e-conclusao.md#atras-da-base)); só depois tira o Draft
   dela, e a barreira vale durante o rebase e o delta. MRs independentes não ganham pré-condição.
4. **Revisão de IaC não é exceção:** aprovada e sem pré-condição pendente, a MR sai do Draft
   como qualquer outra. Depender da pessoa para mesclar não é pré-condição: é o merge humano
   que a política já prevê, e acontece com a MR pronta.

## Recorrência e relançamento

**Recorrência se conta por classe**, não pelo caso: outro encoding escapando da mesma máscara
é a mesma classe.

- **2ª ocorrência técnica:** o pacote de correção pede o tratamento da classe inteira — o
  executor corrige o mecanismo e lista as variantes testadas
  ([`ciclo-da-mr.md`](ciclo-da-mr.md#antes-de-devolver)).
- **3ª ocorrência técnica (ou falta de convergência):** **escalada técnica**, não bloqueio
  humano. O coordenador troca o executor (modelo/família distinta, preservando a separação
  entre executor e revisor) para atacar a causa raiz sem empilhar remendos. Defeito técnico
  recorrente não sobe como "decisão de desenho" para o humano.
- **Decisão humana real:** só interrompe a story e abre pendência quando a trava for de
  **produto, escopo, risco de negócio ou autorização explícita** (ex.: fatiar a US, reduzir
  escopo, aceitar risco real em produção ou persistir sem convergência mesmo após a escalada
  técnica).

**Antes de relançar o executor**, quem lança confere que a MR continua aberta (o `state`,
como no passo 1). Mergeada mesmo assim, a correção vai numa rodada nova, com worktree e MR
novos ([`worktree.md`](worktree.md#retomar)), mediante confirmação de quem pediu.

As transições seguem a autorização de [`taiga-mcp.md`](taiga-mcp.md#atualizar-o-status).

## 4. O relatório da revisão

Vai para quem lançou o revisor:

- Desfecho: `aprovada` | `com achados` | `falhou` (a revisão não terminou: sessão caiu,
  ferramenta indisponível)
- Link da MR (URL completa) e o SHA revisado
- Harness, modelo e esforço usados
- Achados por severidade, com o link de cada discussão
- O que foi executado (testes, reproduções) e o que foi só lido
