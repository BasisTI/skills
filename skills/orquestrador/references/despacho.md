# Despacho

## Elegibilidade

Leia story, critérios, plano, dependências, ADRs e estado atual do remoto. Siga o pré-voo da `basis-ci-gitlab`; uma dependência implementada mas não incorporada à branch base ainda pode impedir o início. Registre o grafo e lance trabalhos independentes dentro do limite de recursos.

### Classificação de complexidade e fluxo prévio

Ainda no pré-voo, antes de despachar a implementação R1, classifique a US e registre **complexidade**, **justificativa** e **fluxo escolhido**, seguindo [revisão prévia](revisao-previa.md):

- **`simples` → `direto`:** mantém o fluxo atual e despacha a implementação R1 diretamente.
- **`media` → `roteiro`:** o executor entrega [proposta de desenho](../assets/proposta-desenho.md) antes de codificar; o coordenador consolida `contrato-comportamento.md` na pasta da US e libera a R1.
- **`alta` → `antecipado`:** o executor entrega [proposta de desenho](../assets/proposta-desenho.md), o revisor independente (família distinta) entrega [parecer de desenho](../assets/parecer-desenho.md) e o coordenador consolida `contrato-comportamento.md` na pasta da US antes de codificar a R1.

Reaproveite o par resolvido por `scripts/selecionar-alias.py` (sem `--sha` antes da R1), as mesmas autorizações e o worktree, operando a etapa prévia de forma sequencial (sem exigir duas reservas de agente simultâneas na mesma US e sem acionar retomada automática sem despacho válido), sem adulterar o contrato JSON de execução, a contagem de revisões de código (R1+) ou a aprovação por SHA. Quando `contrato-comportamento.md` existir na pasta da US, cite-o pelo nome do artefato e caminho nos pacotes de implementação e revisão da R1 como registro humano complementar. Divergência que exija decisão vira pendência pelo arquivo e impede o início da implementação afetada.

## Criar a US com dono

Toda US que o coordenador cria (a partir de proposta do planejamento, de pedido da pessoa ou de achado de worker) leva o responsável padrão ([configuração](configuracao.md#cadastro-de-projetos-e-ambiente)) como dono:

```bash
taiga story create --project <taiga_slug> --subject "<título>" --owner-assignee <taiga_responsavel_padrao> …
```

`--owner-assignee` grava o dono (`assigned_to`), que aparece no card, e o inclui na lista de responsáveis. `--assignee` só preenche essa lista e **não** define o dono: a US sai sem responsável no card. Em 2026-11-08, 23 das 29 US do board `orq` estavam sem dono por esse motivo (orq #51).

Antes do despacho, confira o `assigned_to` da US (`taiga story get <ref> --project <taiga_slug>`). Se estiver vazio, corrija sem recriar:

```bash
taiga story update <ref> --project <taiga_slug> --owner-assignee <taiga_responsavel_padrao>
```

US que já tem dono não é trocada por este passo: dono diferente do padrão é escolha da pessoa.

## Par padrão

"Despacha a TG-x" sem executor e revisor indicados, com `"par-padrao"` em `acoes_automaticas` ([configuração](configuracao.md#acoes_automaticas)), usa os aliases `implementacao-padrao` e `revisao-padrao` (que têm famílias distintas: `claude` e `gpt`, com Astra Medium como revisor padrão antes de Sol Medium), sem perguntar. Registre o par resolvido e a família de cada papel. Executor ou revisor citado pela pessoa, ou preferência persistente, vale mais que o padrão **dentro do contrato de [separação de famílias](configuracao.md#separação-de-famílias-executor-e-revisor)**: se a escolha avulsa formar par da mesma família (mesmo com clientes diferentes) ou indicar modelo desconhecido, o contrato prevalece e exige decisão explícita de exceção; sem `"par-padrao"` na lista, ou sem um dos dois aliases no arquivo, a pergunta é concreta.

## Worktree e pacote

Use a referência `worktree.md` da `basis-ci-gitlab` e a skill `worktrunk` para operações de `wt`. Confira branch base do cadastro e instruções do alvo, atualize remoto e reconheça worktree/branch/MR existentes antes de criar. O coordenador prepara o worktree; informe caminho absoluto ao executor. `wt switch` em processo filho não garante mudança do cwd: use cwd explícito para as chamadas seguintes. O pacote repassa que toda pergunta de decisão ou autorização para a pessoa vira pendência pelo arquivo, mesmo com a pessoa no pane ([regra](acompanhamento.md#toda-pergunta-de-decisão-vira-pendência-mesmo-com-a-pessoa-no-pane)); o coordenador a segue também para as próprias perguntas.

Para worker **Codex**, logo depois de criar o worktree e **antes** de lançar o Codex nele, rode `scripts/codex-confiar-hooks.sh <worktree>` (caminho absoluto da cópia instalada; executa direto pelo shebang). Ele copia para o worktree a confiança nos hooks do repo (`.codex/hooks.json`) que o Codex já guarda para o checkout principal, só se o `hooks.json` for idêntico ao do checkout, e nunca cria confiança nova; sem isso o Codex pergunta "trust this hook?" e o `herdr-workers.sh start` estoura o timeout. Saída 0 = pronto ou nada a fazer; saída 3 = recusou (hooks diferentes, checkout sem entradas): nada foi gravado e vale a resposta manual "Continue without trusting" (opção 3) do [Codex](harnesses/codex.md#confiança-nos-hooks-do-worktree). `--podar` limpa do config as entradas de worktrees já removidos.

Informe cópia e versão das skills usadas. Se desatualizadas, atualize conforme autorização existente; não atualize todas as skills globais automaticamente. Resolva identidade ai-memory e referências de credenciais sem copiar segredos para prompts.

Quem redige o pacote não instrui "fica em Draft; quem mescla é a pessoa" (nem "deixe em Draft") para MR a ser aprovada: aprovada e sem pré-condição pendente, a MR sai do Draft e a pessoa mescla com ela pronta ([regra](../../basis-ci-gitlab/references/revisao-da-mr.md#pronta-não-convive-com-draft)). Origem: o pacote de revisão da [argocd-apps!541](https://<gitlab>/basis/iac/argocd-apps/-/merge_requests/541) dizia "deixe em Draft; quem mescla é a pessoa", e a MR chegou aprovada em Draft. Preencha o template de implementação. Registre conflitos potenciais entre stories paralelas e atualização da branch após o merge das demais. Dependentes liberadas por um merge podem ser despachadas sem nova pergunta dentro da missão autorizada ([ondas](ondas.md)).

### Recursos da US, temporários e Docker

Com o worktree e os panes criados, grave o que o despacho criou, uma vez por US e completando a cada pane novo: `orq recursos gravar <ref> --repo <checkout> (--worktree <worktree> --branch <branch> | --worktree-revisao <worktree> [--branch <branch>]) --pane <nome de agente>…` (`--aprovado <url>=<sha>` ao aprovar a revisão, com o SHA da cabeça aprovada de cada MR). Isso grava `recursos.json` na pasta de trabalho `~/tmp/orquestrador/<projeto>/TG-<ref>`, que é de onde o [`orq limpar`](conclusao-e-limpeza.md#limpeza-depois-do-merge) sabe o que remover. A saída traz o `TMPDIR`, que o comando já cria, e os rótulos Docker abaixo. O `orq limpar` fecha só os panes listados em `--pane` (nome parecido não conta: o Herdr é compartilhado com outros boards) e recusa a US sem `--aprovado` para cada MR mesclada; registre os dois. Os caminhos passados em `--repo`, `--worktree` e `--worktree-revisao` não podem conter `..` nem links simbólicos.

- **Worktree de revisão do coordenador (orq #90):** use `--worktree-revisao <caminho>` (em vez de `--worktree`), sem `--branch` para `detached HEAD` ou com `--branch <branch>` para branch local `-rev` (não combine `--worktree` e `--worktree-revisao` na mesma chamada). O `orq limpar` remove o worktree de revisão (e a branch local, quando informada) sem exigir que a branch seja origem de MR, desde que esteja limpo e com o `HEAD` contido em alguma MR mesclada da US (head exato, ancestral ou conteúdo já integrado na branch de destino), sem nunca tocar branch remota.
- **Worktree ou branch já ausentes (orq #90):** se um worktree registrado já não existe no disco **e** está fora da listagem `git worktree list`, ou se a branch local/remota registrada já não existe (sem erro de leitura), o `orq limpar` (e `--dry-run`) trata o item como `ausente` antes da conferência de branch de origem e não bloqueia a remoção da pasta de trabalho. Worktree cuja pasta sumiu mas ainda aparece no `git worktree list`, ou com árvore suja, link simbólico ou trava (`git worktree lock`), continua `preservado`.
- **`TMPDIR`** próprio do worker, `/tmp/orq/<projeto>/TG-<ref>`, passado no `--env TMPDIR=<caminho>` do `herdr pane split`/`tab create` ([inicialização](#inicialização)). O pacote o informa.
- **Docker:** contêineres, volumes, redes e imagens que o worker criar levam os rótulos `orq.us=<projeto>/<ref>` e `orq.onda=<id da onda>`. Num `docker compose`, o projeto se chama `orq-<projeto>-<ref>`. Sem rótulo, nada é removido: o Docker é compartilhado com outros orquestradores e serviços, e a limpeza nunca usa `prune`.
- **Reabrir para corrigir:** `orq recursos reabrir <ref>` primeiro, depois recrie o worktree (branch nova, caminho novo com o sufixo da rodada) e grave de novo; a ordem está em [conclusão](conclusao-e-limpeza.md#limpeza-depois-do-merge).
- **Testcontainers:** o Ryuk limpa o que ele cria; não o desligue (`TESTCONTAINERS_RYUK_DISABLED=true`). `orq recursos gravar` avisa.

Origem: pedido do Cedric em 2026-10-17 (orq #13), que citou o Docker compartilhado e um possível prefixo da onda; suporte a worktree de revisão e recursos ausentes consolidado em 2026-12-25 (orq #90).

### Regra de shell dos workers

O Bash tool dos workers roda em **zsh**, e o pacote repassa esta regra (os três modelos a citam). Onde ela cita um script, o coordenador escreve no pacote o caminho absoluto dele na cópia instalada dele (o worker não tem as skills), como já faz com o `espera-pendencia-registrada.sh`.

- **Espera:** sempre com um script pronto, em background (`run_in_background`, no Claude Code) ou no laço dentro do turno (Codex): `espera-pendencia-registrada.sh` (orquestrador); `esperar-pipeline-mr.sh`, `esperar-checks-pr.sh`, `espera-mr-mergeavel.sh` `espera-arquivo.sh` e `espera-processo.sh` (basis-ci-gitlab); `esperar-rollout.sh` e `espera-argocd-sync.sh` (basis-k8s-deploy), cada um só se existir na cópia instalada do coordenador (mesclado na `main` não é instalado até o `npx skills update`); o coordenador confere o arquivo antes de escrever o caminho absoluto no pacote. Nunca `sleep` em primeiro plano (o Claude Code o bloqueia; no Codex a espera também vai pelo script) nem o contorno `timeout N tail -f /dev/null`.
- **Aspas:** padrão com `*`, `[` ou `?` vai entre aspas (`--include='*.md'`, custom-columns, URL com query em `glab api`); sem elas o zsh aborta o comando.
- **Script bash:** comando ou opções nunca em variável fora de array (`"${opts[@]}"`), nunca `set -- $x`; o zsh não separa palavras de variável.
- **Nomes e palavras:** nunca `status=` como variável (somente leitura no zsh); palavra que começa com `=` quebra (`echo ======` dá "not found": use `printf '%s\n' '======'`).
- **`rm`:** só com caminho literal. Exceção: o temporário criado por `mktemp -d`, validado, removido por `trap`.
- **Heredoc:** arquivo gerado por heredoc usa `<<'EOF'` (com aspas). Sem aspas só quando a expansão é desejada, e então crases e `$` literais vão escapados; sem isso as crases rodam como comando e somem do texto, com saída 0. Vale para o worker e para o coordenador que gera pacote (em 2026-11-12 um pacote chegou com a proibição de `pkill` mutilada).
- **Arquivo grande:** probe, script ou texto longo se grava com a **ferramenta de escrita** (`Write`), não com heredoc no Bash. O pedido de permissão de um heredoc grande não é aprovado no modo auto e o worker fica parado. Origem: onda 329 do liven-painel (2026-11-25), dois workers Claude travaram assim; a ferramenta de escrita resolveu (orq #119). Heredoc fica para texto curto, sempre com `<<'EOF'`.
- **Comando direto, sem nada na frente (workers e coordenador `agy`):** invoque `glab`, `herdr`, `orq`, `taiga`, `git` e os scripts **diretamente, com valores literais**. Não ponha variável antes (`GLAB_CONFIG_DIR=…`, `TMPDIR=…`, `ts=$(date -Iseconds)`, `G=/home/…`), não use `$(…)`, crase, `$VAR` nem heredoc (`$(cat <<'EOF' …)`) dentro do comando, e não encadeie em várias linhas. O pane já nasce com `GLAB_CONFIG_DIR` e `TMPDIR` exportados pelo `--env` do `herdr pane split`/`tab create` ([inicialização](#inicialização)): `glab` já usa a identidade do papel. No `agy`, qualquer um desses prefixos tira o comando do casamento por prefixo e do vigia, e a sessão para esperando aprovação manual. Texto longo de nota ou discussão (revisão): grave com a ferramenta de escrita (`Write`) um arquivo na pasta da rodada e passe-o por `glab api --method POST projects/<id>/merge_requests/<iid>/notes -F body=@<caminho absoluto do arquivo>` (ou `…/discussions`); nota curta, de uma linha: `glab mr note <iid> -m '<texto>'`. Para tirar o Draft: `glab mr update <iid> --ready`. Origem: onda 365 do colab-irrf-conciliacao (2026-11-30), revisores `agy` da TG-285, TG-480 e TG-370 e o coordenador `agy` parados horas por esses prefixos (orq #121).
- **Processos:** só se mata o que o próprio worker criou, pelo PID guardado na criação; nunca por linha de comando (`pkill`, `pgrep -f`, `args == "sleep 30"`), inclusive no subagente `qa-adversarial`. Origem: na revisão r1 da infra-2025 #443 (2026-11-12), o subagente matou o `sleep` de esperas de dois coordenadores.

### Fatos de ambiente

Um fato de ambiente que decide para onde uma escrita vai entra no pacote somente se foi conferido na fonte de configuração: overlay, manifest ou values. Exemplos: qual banco, instância ou API cada ambiente usa; se staging e produção compartilham o destino. O pacote registra o caminho, o valor e a data da conferência. Comentário de código, relatório de outra story e memória são pistas: confira antes de repassar. Se não for possível conferir, o pacote marca o fato como "não confirmado" e trata o destino como de produção, para que a guarda seja implementada como se a escrita fora de produção alcançasse dados reais.

Origem: no pacote r1 da TG-232 (colaboradados, 2026-10-14), o coordenador escreveu "staging tem outro Secullum", repetindo um docstring da TG-231. Os dois overlays apontavam para o mesmo banco (`SOURCES__SECULLUM_SOURCE__BANCO = "50911"`). O executor deixou a escrita liberável em staging, a revisão r1 abriu um Bloqueante e a correção custou uma rodada.

## Inicialização

Leia o perfil do harness e a skill `herdr`.

O layout é um workspace Herdr por projeto alvo, com um pane do coordenador aberto na pasta do orquestrador. Workers e conversas de planejamento nascem nesse mesmo workspace, o do pane do coordenador (`$HERDR_WORKSPACE_ID`). Eles ficam numa **tab de workers da onda**, não na tab do coordenador. O worktree é o cwd, e o foco do usuário não muda.

- **Primeiro worker da onda:** crie a tab `<onda>-workers`.
- **Workers seguintes:** dividam um pane dessa tab.

```bash
# primeiro worker da onda: tab nova no mesmo workspace
herdr tab create --workspace "$HERDR_WORKSPACE_ID" --cwd <worktree> --label <onda>-workers --no-focus \
  --env GLAB_CONFIG_DIR=<glab_config_dir do papel> --env TMPDIR=<TMPDIR da US> \
  --env AI_MEMORY_SESSION_ORIGIN=automation --env AI_MEMORY_AUTO_HANDOFF=off
# demais workers: dividir um pane da tab de workers (right para um executor novo, down para o revisor da mesma US)
herdr pane split --pane <pane da tab de workers> --direction right --cwd <worktree> --no-focus \
  --env GLAB_CONFIG_DIR=<glab_config_dir do papel> --env TMPDIR=<TMPDIR da US> \
  --env AI_MEMORY_SESSION_ORIGIN=automation --env AI_MEMORY_AUTO_HANDOFF=off
```

No pane criado junto com a tab, o rótulo (`TG-<ref>_<Papel>`) vai em `herdr pane rename`, porque o `--label` do `tab create` nomeia a tab. Se a tab de workers encher, com panes estreitos demais para ler, abra uma segunda (`<onda>-workers-2`).

Para tirar workers já abertos da tab do coordenador, use `herdr pane move <pane> --new-tab` e depois `--tab <tab> --split right`. O nome do agente continua o mesmo. Confira o id do pane na resposta. O `--new-tab` leva o foco junto: devolva-o com `herdr tab focus <tab do coordenador>`.

Origem: pedido do Cedric em 2026-10-19, na onda 48 do colaboradados: "Por que não está criando os panes em uma tab em vez de adicionar nessa tab principal?". A tab do coordenador tinha chegado a 7 panes, e o do revisor da TG-242 ficou com 20 colunas.

O `GLAB_CONFIG_DIR` vem de `[identidades.<papel>]` ([configuração](configuracao.md#identidade-no-gitlab)); papel sem identidade abre sem ele. O `TMPDIR` vai sempre ([recursos](#recursos-da-us-temporários-e-docker)); o planejador sem US própria não o recebe. `AI_MEMORY_SESSION_ORIGIN=automation` e `AI_MEMORY_AUTO_HANDOFF=off` vão em todo worker (não no planejador interativo com a pessoa): efetivam `[profile] harvest_prompts = "interactive"` no ai-memory (evitando colher prompts de despacho no perfil global) e evitam acúmulo de auto-handoffs de workers, preservando o resumo da sessão. Antes de iniciar o agente, rode `glab api user | jq -r .username` no pane: a identidade está pronta quando responde o usuário do papel. Responder o usuário humano, ou erro de autenticação, é bloqueio de ambiente — reporte em vez de seguir com a identidade errada.

O worktree já existe, criado pelo `wt` no passo anterior; `herdr workspace create` e `herdr worktree create/open` abririam um workspace à parte para cada worker, que é justamente o que este layout evita. Story de projeto diferente do workspace atual: pergunte ao usuário onde abrir.

Dê ao pane o rótulo e ao agente o nome de [nomes dos panes](#nomes-dos-panes). Obtenha IDs da resposta; associe pane e agente à missão. Resolva e registre o contrato JSON de execução com [`scripts/selecionar-alias.py`](../scripts/selecionar-alias.py) antes de despachar ([contrato](configuracao.md#separação-de-famílias-executor-e-revisor)). Lance os workers com [`scripts/herdr-workers.sh`](../scripts/herdr-workers.sh): `herdr-workers.sh start --kind <harness> <nome>=<pane>... [-- <arg nativo>...]`, um par por worker, já separado (no `agy`, use `--mode auto`, `--add-dir`, as permissões globais de `~/.gemini/antigravity-cli/settings.json` **sem `--settings` por papel** e sem bypass; o papel nativo entra aqui como `--agent <papel>`, conferido antes em `agy agents`: [perfil](harnesses/agy.md#permissões-globais)) (cabeçalho do script: uso, códigos e JSON de saída). Não guarde os pares numa variável nem use `set -- $x`: o zsh do Bash tool não separa palavras e o `herdr agent start` recebe tudo como um alvo só.

Envie o prompt de despacho com `herdr-workers.sh prompt <agente> <texto>`, uma vez. O script trata o timeout do `--wait` com o agente `working` como entrega confirmada e, sem `working`, informa `nao_confirmado` sem reenviar. Não reenvie automaticamente depois de timeout. O pacote contém transições autorizadas; registros de status são feitos pelo responsável indicado nele. Registre o despacho ([Central](central.md#do-fluxo-ao-comando)) e arme a espera antes de encerrar o turno ([acompanhamento](acompanhamento.md#worker-ativo-implica-espera-armada)).

## Nomes dos panes

Todo pane tem dois nomes. O **rótulo** aceita maiúsculas e só aparece na tela; nenhum comando o recebe como alvo. O **nome de agente** segue `[a-z][a-z0-9_-]{0,31}`, é único entre os agentes vivos, é o alvo de `agent get/prompt/wait` e continua valendo depois de `pane move`, quando o id do pane muda. O id serve de alternativa.

- **Onda:** nome curto e específico, com projeto e assunto: `colaboradados-ferias`, e não `colaboradados`. Tem de ser um nome de agente válido e vai em `orq onda criar --nome <onda>` ([Central](central.md#do-fluxo-ao-comando)); o `orq` recusa nome inválido.
- **Coordenador:** **quem renomeia é o `orq`, não você**: `orq onda criar --nome`, `orq onda adicionar` e `orq onda encerrar` põem o nome da onda aberta mais recente no rótulo (`herdr pane rename`) e no agente (`herdr agent rename`) do pane registrado em `orq coord registrar`, e o daemon corrige divergência a cada tick. Com duas ondas abertas vale a mais recente; ao encerrar uma, volta o da que restou. Não rode os dois `rename` à mão; se a saída do comando trouxer `aviso: pane …`, o Herdr recusou o nome (conflito com outro agente vivo, por exemplo): resolva e o daemon refaz. No Codex, o pane é o que `orq coord registrar` mostra, não `$HERDR_PANE_ID` ([Codex](harnesses/codex.md)).
- **Worker:** rótulo `TG-<ref>_<Papel>`, com Papel `Executor`, `Revisor` ou `Planejador` (`TG-281_Executor`), e nome de agente igual ao rótulo em minúsculas (`tg-281_executor`), passado em `herdr agent start <nome> --kind <harness> --pane <pane>`. O rótulo vai em `herdr pane rename`, inclusive no pane criado junto com a tab de workers. Se o nome já estiver vivo (o mesmo ref em outro board), prefixe a chave do projeto (`<projeto>-tg-<ref>_<papel>`). O planejador de várias stories usa `<onda>_Planejador`. O nome derivado cabe em 32 caracteres: abrevie a parte da onda ou do projeto antes do sufixo (a onda cabe em até 21 caracteres para `_planejador`). Nas rodadas r≥2, o pane e o nome continuam os mesmos.
- **Pacotes:** o coordenador e o worker aparecem com rótulo, nome de agente e pane como `<workspace>/<pane>` com o id entre parênteses ([como citar](../SKILL.md#como-citar-um-pane)).

Origem: pedido do Cedric em 2026-10-15. O `herdr agent list` do dia mostrava o coordenador do colaboradados como `colaboradados` e workers como `tg281-exec`, `exec-tg99` e `tg236-rev`, sem dizer onda, story nem papel. Comandos conferidos no Herdr 0.9.3 (`herdr pane rename --help`, `agent rename`, `agent start`, `tab create`); `agent rename` recusa maiúscula com `invalid_agent_name`.

## Aviso ao coordenador

O pacote informa rótulo, nome de agente e id do coordenador. O nome pode deixar de resolver, porque o coordenador renomeia o pane ao abrir outra onda. Ao gravar o relatório, o worker resolve o `<alvo>` uma vez: o nome do coordenador, ou o id se `herdr agent get <nome>` responder `agent_not_found`. Usa esse mesmo `<alvo>` no `agent get` e no `agent prompt`, e **somente se estiver `idle` ou `done`** envia uma vez, sem reenviar:

```bash
herdr agent prompt <alvo> "[orq] <projeto> TG-xx <papel> r<n> concluída: <caminho do relatório>" --wait --timeout 15000
```

Pendência que depende da pessoa não tem aviso do worker: o worker grava o arquivo e o daemon avisa o coordenador, ao abrir e ao responder ([pendências](acompanhamento.md#abrir-a-pendência-pelo-arquivo)). O worker não envia `pendência P<n> aberta` nem `respondida`. A exceção é o fluxo antigo, sem o daemon da #15, descrito lá.

Coordenador trabalhando não recebe aviso: a espera dele detecta o relatório ou a pendência respondida. Timeout desse comando não prova que o aviso se perdeu. O aviso complementa a espera, não a substitui. Como cada harness trata entrada com o coordenador ocupado ainda não foi testado; por isso o envio fica restrito a `idle`/`done`.

Validado nas TG-225 e TG-312 do convey (2026-10-09/10): os avisos do planejador, do executor e do revisor, de Claude Code e de Codex, chegaram ao coordenador como turno novo. Com o coordenador ocupado, o worker não enviou o aviso e a espera detectou o relatório. Depois de enviar, o worker ainda registra o resultado do envio: o aviso não indica que o pane pode ser fechado ([conclusão](conclusao-e-limpeza.md#artefatos)).
