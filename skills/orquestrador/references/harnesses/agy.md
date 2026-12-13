# agy (antigravity-cli)

Confira `agy --help`, `agy models` e `agy agents` antes de despachar: a CLI muda entre versões. Os fatos abaixo vêm do ensaio da orq #108 (2026-11-21, onda 304: orq #64 com o `agy` nos três papéis, `agy` 1.5.14, Herdr 0.9.5; relatório do ensaio em `epico-agy/relatorio-ensaio-orq-108.md` da pasta de artefatos do coordenador) e do planejamento do épico orq #105 (2026-11-20/21). O `agy` assume os papéis de executor, revisor e planejador. Fato sem ensaio aparece com a ressalva "não testado" ou "desconhecido"; não se presume.

## Lançamento

Pelo script, que chama `herdr agent start <nome> --kind agy --pane <pane> -- …`:

```bash
scripts/herdr-workers.sh start --kind agy <nome>=<pane> -- --model <id> --mode auto --add-dir <worktree> --add-dir <artefatos> [--agent <papel>]
```

- **Modelo:** só `--model <id>`, com o id completo de `agy models` (ex. `gemini-4-neon-medium`). O esforço já vem no id, então o lançamento **não** passa `--effort` e o alias tem `esforco` vazio ([configuração](../configuracao.md#alias-agy)).
- **Modo:** `--mode auto` é o padrão de lançamento (decisão de 2026-11-26, orq #119). `--mode accept-edits` fica como alternativa documentada (abaixo). Depois do lançamento, **confira o modo no rodapé do pane**: com `auto` ele mostra "Auto mode: edits & safe commands auto-approved".
  - **Evidência da mudança (2026-11-25, onda 329 do liven-painel, TG-405, `agy` 1.5.17):** o executor lançado com `--mode auto` mostrou esse rodapé, fez 37+ ações, 6 edições e 15 comandos (`node --test`, `build-slot.sh mvn …`) **sem nenhum diálogo** e parou só por cota. O `agy` 1.5.17 anuncia no lançamento "Auto is now the default agent mode".
  - **O que o `auto` ainda não aprova sozinho não foi enumerado.** O rodapé diz "safe commands", e o critério do `agy` para "seguro" **não está documentado aqui**. Comando fora desse critério e chamada MCP continuam pedindo aprovação no pane ([aprovações](#aprovações-do-coordenador)); é para isso que o vigia segue valendo. Registre no log da onda o que o `auto` parar a pedir.
  - **Histórico: a decisão de 2026-11-21 e o ensaio da orq #108** (`agy` 1.5.14; fica registrado, não foi apagado). O Cedric decidiu `accept-edits` ("Use --mode accept-edits nos próximos workers agy") e a skill dizia "Não use `--mode auto`", porque no ensaio:
    - **`auto`** pediu aprovação para **cada arquivo** criado ("Allow creation of this file?") ou editado ("Accept this file edit?"), mesmo dentro do `--add-dir`; a edição só chegava ao disco depois de aprovada. Com esse diálogo aberto o Herdr mostra `done`, não `blocked` ([estados](#estados-no-herdr)): a `espera-onda.sh` não acorda e o executor ficou cerca de 30 min parado.
    - **`accept-edits`** (rodada 2 do executor e do revisor): nenhum arquivo pediu aprovação. Os comandos de shell continuavam pedindo.
    - Leitura de arquivo nunca pediu aprovação, nem fora do cwd.
    - O rodapé do revisor mostrou `accept-edits` numa sessão lançada com `--mode auto`. Causa candidata: o `agentMode` global do `~/.gemini/antigravity-cli/settings.json`, que na máquina do ensaio valia `accept-edits` (o `agy --help` diz que `--mode` vale "para esta sessão"). **Qual dos dois vence não foi testado**; por isso a conferência do rodapé é obrigatória, e em outra máquina confira também o `agentMode` do `settings.json` (esta skill não o lê nem o altera).
  - **Por que a mudança.** Com `accept-edits`, o revisor agy da TG-408 parou o vigia **9 vezes em duas rodadas** (2026-11-25), sempre em comando legítimo que o classificador não cobria: variável `GLAB_CONFIG_DIR` na frente, `node <probe>.mjs`, comando em várias linhas na tela, `mv` do relatório atômico e subshell `( … )`. Em todas o coordenador leu o comando e aprovou "uma vez" à mão. Quatro desses cinco casos entraram no classificador (variável `GLAB_CONFIG_DIR`, `node`, `mv` da entrega atômica e subshell; orq #119, [vigia](#aprovações-do-coordenador)); o de várias linhas ficou como `decisao`.
  - **Quando usar `accept-edits`:** se o rodapé não mostrar o `auto` depois do lançamento, se o `auto` voltar a pedir aprovação de arquivo (o diálogo de arquivo deixa o agente `done`, não `blocked`), ou se o coordenador quiser que todo comando de shell passe pelo diálogo. Lance com `--mode accept-edits` no lugar de `--mode auto`; o resto do lançamento não muda.
- **Diretórios:** um `--add-dir` para a worktree da US e outro para a pasta de artefatos (relatório e pendências, `~/tmp/orquestrador/<projeto>/TG-<ref>`). O `TMPDIR` da US (`/tmp/orq/<projeto>/TG-<ref>`) é outro caminho e **não** precisa de um terceiro `--add-dir`: o processo filho do comando (testes Go, por exemplo) escreve ali sem passar pelas aprovações do `agy` (ensaio, orq #108). Isso vale para o que o **processo filho** escreve; a ferramenta de escrita do próprio agente fora dos `--add-dir` não foi testada. `--add-dir` é repetível e só acrescenta ao workspace; não amplia os direitos do processo pai.
- **`--mode auto` no `agy -p`:** em 2026-11-30 (`agy` 1.5.20) o print mode respondeu `warning: --mode auto is not available for this account; continuing in the default mode.` nas 9 tentativas, enquanto o interativo aceitou o `auto` no mesmo dia. Se o aviso aparecer só no `-p`, é fato do print mode; confira o rodapé do pane no lançamento interativo ([perfil](#pré-aprovação-com---settings)).
- **Sem bypass:** nunca `--dangerously-skip-permissions`. Também não use como receita para limpeza. `--sandbox` existe. `--settings` é o canal dos perfis por papel ([pré-aprovação](#pré-aprovação-com---settings)): perfil da sessão, nunca gravado no `settings.json` global.
- **Papel:** `--agent <papel>` é opção da **sessão**: vai nos argumentos nativos do `start`, depois de o coordenador conferir o papel em `agy agents`. Mandá-lo no prompt, depois do `start`, não seleciona nada ([papéis](#papéis-como-agentes-nativos)). Worker sem papel (executor) não leva `--agent`.

O pane precisa estar no prompt do shell, como nos outros harnesses. O nome do agente segue [nomes dos panes](../despacho.md#nomes-dos-panes).

## Aprovações do coordenador

Os arquivos passam sozinhos no `auto` e no `accept-edits`. No `accept-edits`, **todo comando de shell e toda chamada MCP pedem aprovação** no pane; no `auto`, só o que ele não julga seguro (a lista não está documentada, ver [modo](#lançamento)). Quem responde é o coordenador (origem: ensaio da orq #108, logs `aprovacoes-*-64.log`, em `accept-edits`).

- **Comando.** Diálogo "Requesting permission for: … Run this command?", com 4 opções: uma vez; sempre nesta conversa, para o prefixo do comando; persistir em `settings.json`; cancelar. A regra é por **prefixo**, e o prefixo que o diálogo oferece varia: às vezes só o primeiro termo (`taiga`, `gh`), às vezes o comando inteiro (`rm -rf /tmp/orq/…`). O mesmo vale para comando com variável na frente: o prefixo pode ser `TMPDIR=…`. **Por isso os workers não prefixam variável nem usam `$(…)` ou heredoc em `glab`** ([regra de shell](../despacho.md#regra-de-shell-dos-workers), orq #121): o prefixo que o diálogo oferece deixa de ser `glab` e o comando cai fora do `allow` e do vigia.
- **MCP.** Diálogo "Allow calling this tool?", com 6 opções (uma vez, sempre na conversa, sempre persistindo em `settings.json`, negar…).
- **Por que o prefixo importa.** "Sempre nesta conversa" libera tudo que começa com o prefixo: `gh` liberaria `gh pr merge`; `TMPDIR=…` liberaria **qualquer** comando depois da variável.
- **Regra do coordenador** (a que o ensaio seguiu):
  - prefixos de **leitura e build** (`grep`, `ls`, `go test`, `npm test`, o próprio `taiga` nas leituras…) vão "sempre nesta conversa";
  - `git`, `gh` e comando com **variável na frente** vão **um a um** ("uma vez");
  - **script novo** só depois de lido pelo coordenador;
  - **nunca** a opção que persiste em `settings.json`: ela vale para todas as sessões futuras, de qualquer projeto;
  - **Fato do ensaio (orq #108) sobre persistência.** Duas entradas aprovadas com a opção 1 ("só este") apareceram persistidas no `settings.json`: `command(chmod +x /tmp/orq/orq/TG-64/bin/herdr)` e `command(python3 /tmp/orq/orq/TG-64/probe_isolado.py)` (log `aprovacoes-revisor-64.log`, 2026-11-21 18:57:27Z e 18:58:04Z, "opção 1"; arquivo alterado às 19:06:50Z). Outras aprovações "opção 1" do mesmo ensaio **não** foram persistidas (por exemplo `probe_r2.py`, 19:17:11Z). **A causa não está confirmada**: pode ser a tecla enviada pelo coordenador, a numeração do diálogo ou um comportamento do `agy`. A regra "nunca persistir" sozinha, portanto, **não garante** que nada persista. Segundo o diário do ensaio (`ensaio-orq-108.md`, último item), só `kustomize`, `identity-hub` e `herdr` são entradas **anteriores** ao ensaio. De `find`, `grep` e `head` o diário não diz nada. Nos logs `aprovacoes-*-64.log`, `grep` e `find` aparecem aprovados na opção 2 (prefixo na conversa, que não persiste; `aprovacoes-revisor-64.log:9,11`) e `head` **não aparece** como comando aprovado em nenhum dos dois. A origem de uma eventual entrada deles no `settings.json` **não está atribuída**. O `rm -rf` de caminhos da TG-64 e o `python3 - <<'EOF'` também não foram atribuídos a uma aprovação específica.
  - Comando que o worker não deveria rodar é **negado** ("No, cancel"), e o coordenador diz o que fazer no lugar (no ensaio: uma sondagem que registrava coordenador com o pane real e subia daemons com o Herdr real foi negada, e o revisor a refez com `herdr` falso no PATH e pane inexistente). "No, cancel" interrompe o turno ("What should Antigravity CLI do instead?") e deixa o agente `done` até um prompt novo.
- **O agente não enxerga essas aprovações.** O autorrelato do `agy` sobre permissões **não é evidência**: o executor da r1 escreveu "nenhuma ação pediu aprovação manual" depois de dezenas de aprovações dadas no pane. O registro vem do coordenador (log de aprovações da onda), e o relatório do worker não o substitui.
- **Procedimento para o `blocked` do worker `agy`.** `blocked` com diálogo de comando ou de MCP é um estado **esperado** do `agy` (no `accept-edits`, a regra; no `auto`, a exceção), não anomalia ([acompanhamento](../acompanhamento.md#anomalias)). O [vigia](#aprovações-do-coordenador) responde sozinho ao que está na lista e sai com `decisao` no resto (sem vigia, a `espera-onda.sh` acorda pelo `blocked`), e o coordenador:
  1. lê o pane: `herdr pane read <pane> --source visible`;
  2. decide pela regra de prefixo acima, lendo o script antes quando for script novo;
  3. responde pela tecla da opção: `herdr pane send-keys <pane> Enter` aceita a opção selecionada, `down` navega entre as opções e `esc` cancela. **Nunca** a opção que persiste em `settings.json`; confira a opção selecionada no `--source visible` antes do `Enter`;
  4. registra a decisão no log de aprovações da onda, `<pasta da US>/aprovacoes-<papel>.log` (hora, opção, comando, motivo), que é o registro de permissões que vale ([o agente não enxerga as aprovações](#aprovações-do-coordenador));
  5. confere o `settings.json` (regra acima) e rearma a espera.

  Em **modo autônomo**, `blocked` repetido sem decisão possível pela regra (comando fora da regra que não é claramente negável, script que não dá para ler, prefixo amplo) vira **pendência** pelo arquivo, sem aprovar às cegas e sem deixar o worker parado em silêncio.
- **Vigia.** Com worker `agy` ativo, **em qualquer dos dois modos**, o coordenador roda o [`scripts/vigia-agy.sh`](../../scripts/vigia-agy.sh) em background **no lugar** da `espera-onda.sh` daquele worker. A espera acordaria a cada diálogo, porque o diálogo deixa o agente `blocked`. O vigia lê o pane e responde "uma vez" (opção 1, `Enter`) só ao comando que o [`vigia_agy_classificar.py`](../../scripts/vigia_agy_classificar.py) aprova. Em todo o resto sai com `decisao`, para o coordenador seguir o procedimento acima. Ele também sai no relatório gravado, como a espera:

  ```bash
  scripts/vigia-agy.sh <agente>=<relatório> --log <pasta da US>/aprovacoes-<papel>.log \
    --build-slot <build-slot.sh do projeto> \
    --raiz <worktree> --raiz <pasta da US> --raiz <TMPDIR da US> --raiz ~/.m2/repository \
    --escrita <pasta da US>/<implementacao|revisao>/r<n> \
    --identidade <diretório de identidade do glab do papel> \
    [--mr-iid <iid da MR da US>]   # só revisor; run_in_background
  ```

  - **Com `--mode auto`, o vigia ainda é necessário?** Sim, para o que o `auto` não aprova sozinho, que **não está enumerado** (ver [modo](#lançamento)): esse comando abre o diálogo, o agente fica `blocked` e, sem vigia, a `espera-onda.sh` acorda o coordenador a cada um. Se numa onda o `auto` não pedir nada, o vigia fica ocioso e só sai pelo relatório, sem custo. Ele **não** cobre diálogo de MCP nem de arquivo (param).
  - **Limite, antes de tudo:** o vigia evita o acidente de um agente honesto. Ele **não é fronteira contra um agente hostil**: o agy lê qualquer arquivo sem pedir aprovação (ensaio da orq #108), e o build pelo build-slot, o `node` e o `mv` agem sobre o que o agente escreve ou aponta sem aprovação (no `auto` e no `accept-edits`). Worker suspeito de seguir texto hostil (nota de MR, arquivo do repositório) é caso de parar o vigia e olhar o pane.
  - **Como classifica.** É lista fechada por palavra, com um leitor de shell próprio que sabe o que estava entre aspas:
    - param de cara `$` (qualquer expansão), crase, quebra de linha, aspas que não fecham, e, fora de aspas, `{ } * ? [ ]` (expansão de chaves e glob) e `#` no começo de palavra;
    - separador só fora de aspas (`|`, `&&`, `||`, `;`); um `';'` entre aspas é argumento, como no bash;
    - redirecionamento, só para `/dev/null` (`>`, `>>`, `&>`), `>&1`/`>&2` e `< arquivo`;
    - cada comando precisa estar na tabela do classificador e passar pelo validador dele;
    - caminho com `..` para; caminho absoluto ou com `~` só vale dentro de uma `--raiz`, inclusive o valor colado de opção (`-f/x`, `--x=/y`) e listas com `:`;
    - nome de segredo em qualquer palavra, já sem as aspas, para, sem distinguir caixa (`token`, `secret`, `credenc`, `.env`, `.ssh`, `glab-cli`, `.docker`, `.pgpass`, `variables`…); só o valor de `GLAB_CONFIG_DIR=` que é exatamente uma `--identidade` fica fora dessa busca, porque o diretório da identidade costuma ter esse nome.

    `vigia-agy.sh --classificar '<comando>' [--build-slot …] [--raiz …] [--escrita …] [--identidade …] [--mr-iid …]` mostra a decisão sem Herdr.
  - **Aprova uma vez:**
    - git de leitura, sem opção longa (nem abreviada) que escreva ou execute e sem `git grep -O`;
    - `grep`, `rg` sem `--pre`/`--hostname-bin`/`-z`, `ls`, `cat`, `head`/`tail`, `wc`, `jq` sem `env` e sem `-f`;
    - `find` sem `-exec*`/`-ok*`/`-delete`/`-fprint*`/`-fls`;
    - `sed`, só `sed -n 'N,Mp' arquivo`; `sort` sem `-o`; `uniq` sem arquivo de saída;
    - `ps -p <pid> [-o campos]`, sem a linha de comando; `javap` sem `-J`;
    - `glab api` só GET em `user` e nos caminhos de MR, pipeline, job, issue e repositório de um projeto (nada de `variables`); `glab mr view <n>`; a escrita do revisor está logo abaixo;
    - `sonar qg status`/`list issues`/`list hotspots` e `taiga story get|comments`, sem `--url`; `herdr agent get`;
    - **variável na frente** (orq #119, caso 1): só `GLAB_CONFIG_DIR=<dir>` antes de comando que passaria sozinho, e `export GLAB_CONFIG_DIR=<dir>` como comando próprio, quando `<dir>` é **exatamente** uma `--identidade` (sem `..`; com aspas ou com `~` vale, depois de normalizado). Outro diretório, outra variável, duas variáveis, `export` com mais nada, `env VAR=…` e `GLAB_CONFIG_DIR=<dir>` sem comando param. Sem `--identidade`, tudo isso para;
    - **`node <arquivo>`** (caso 2): arquivo `.js`, `.mjs` ou `.cjs` em **caminho absoluto** (ou `~`) dentro de uma `--raiz` **e também depois de resolver links** (`realpath` do arquivo e das raízes: link que aponta para fora para), sem opção antes do arquivo e sem `-e`/`--eval`/`-p`/`--print`/`-r`/`--require`/`--import`/`--loader`/`--env-file` nos argumentos; caminho relativo para, porque o diretório de trabalho do agente não é conhecido (`node --test` também para);
    - **`mv <origem> <destino>`** (caso 4): **só a entrega atômica e só dentro de `--escrita`**, um escopo de escrita próprio, separado de `--raiz` (que é leitura e build). Passe como `--escrita` o diretório da rodada do worker (`<pasta da US>/<implementacao|revisao>/r<n>`), nunca a pasta da US inteira nem o `~/.m2/repository`. Regras:
      - origem: arquivo regular que existe, sem link; destino: **inexistente**, ou o caso exato `.<nome>.tmp` → `<nome>` no mesmo diretório (o relatório atômico, que pode sobrescrever o `relatorio.md` da própria rodada);
      - origem e destino na mesma `--escrita`, medidos pelo caminho resolvido (`realpath`); dois caminhos absolutos (ou `~`), só as opções `-f` e `-n`, sem glob, sem `..`;
      - nunca `recursos.json` (usado pelo `orq limpar`), qualquer caminho com `pendencias/`, `*.registrada.json` nem `*.erro.txt`;
      - **sem `--escrita`, o `mv` é `decisao`.** Diretório inteiro, destino que já existe fora da entrega atômica e `mv` dentro de cache também param. Origem de um `mv` que o worker acabou de criar existe no momento da conferência; há uma janela entre a conferência e o `Enter` que o vigia não trava (agente honesto, não hostil);
    - **escrita do revisor na MR da US (orq #121), só com `--mr-iid <n>`:** `glab mr note [create] <n> -m '<texto de até 500 caracteres, sem `-` no começo>'` (com `--resolvable=true|false` e `--unique` opcionais); `glab mr update <n> --ready`; `glab api --method POST projects/<id>/merge_requests/<n>/notes` ou `…/discussions`, com `-f body=<texto curto>`, `-F body=@<arquivo absoluto dentro de uma --raiz>` (texto longo: grave com `Write` na pasta da rodada) e, em discussão, `position[…]` de uma lista (`base_sha`, `start_sha`, `head_sha`, `position_type`, `new_path`, `old_path`, `new_line`, `old_line`); `glab api --method PUT projects/<id>/merge_requests/<n>/discussions/<hash> -f resolved=true|false` (resolver discussão). `<n>` precisa ser o `--mr-iid` (outra MR para), o método vem explícito, campo repetido ou fora da lista para, e `merge`, `close`, `approve`, `DELETE`, `PATCH`, `--input`, `--form`, cabeçalho, URL, `variables`, resposta em `discussions/<hash>/notes` e `mr note resolve|delete|draft` continuam parando. **Redirecionamento de entrada (`glab mr note create <n> < arquivo`) também para, por escolha** (orq #121 r2): o classificador valida o redirecionamento antes do comando e o texto do arquivo não é medido; texto longo vai por `glab api … -F body=@<arquivo na --raiz>`, que o vigia confere. O projeto no caminho pode ser o id, o caminho codificado, `:id` ou `:fullpath`. **Sem `--mr-iid`, toda escrita no `glab` para.** Em sessões **só do revisor**: o coordenador não passa `--mr-iid` ao vigia do executor. O vigia não sabe de quem é a discussão que o `PUT` resolve; o escopo é a MR, não o autor;
    - **subshell `( … )`** (caso 5): só quando cada comando de dentro passaria sozinho (regra recursiva, até 3 níveis), sem palavra antes ou depois do grupo, sem redirecionamento no grupo, não vazio e sem `;` no fim (`(node … || true)` passa, `(ls;)` e `ls <(cat x)` não);
    - o build pelo caminho de `--build-slot`: Maven só com as fases `clean` a `install` e opções de uma lista (nada de `deploy`, plugin ou `-f`), `go test|build|vet` sem `-exec`, `npm test`/`npm run build`, `uv run pytest` sem `-p`.
  - **Para:**
    - todo o resto, inclusive `java`/`javac`/`python` de código escrito pelo agente;
    - nota ou comentário que o revisor vai publicar **sem `--mr-iid`** (o coordenador lê o texto antes); com `--mr-iid`, a escrita na MR da US passa pela lista acima, e o texto não é lido pelo vigia (revisor é papel de confiança do pacote, não fronteira);
    - diálogo de MCP ou de arquivo;
    - **comando em várias linhas na tela** (caso 3, orq #119), inclusive leitura pura como `glab api … | jq | grep | tail` e o comando com "⋯ (N lines hidden)": **fica `decisao` por limitação, não por escolha.** A tela mostra só parte do comando e não há como distinguir quebra de largura de nova linha do comando. O diálogo oferece "ctrl+g edit/expand command" para expandir, mas **não foi testado** (muda o estado do diálogo e pode mudar o texto antes do Enter): não entra no vigia sem ensaio. Contorno: o worker escreve o comando em uma linha só (ou num script que o coordenador leu);
    - opções do diálogo fora do formato, ou opção 1 não selecionada;
    - `blocked` sem diálogo reconhecido.
  - **O diálogo é conferido na tela inteira.** O comando é texto do agente e pode imitar o diálogo. Por isso:
    - o cabeçalho "Requesting permission for:", a pergunta "Run this command?" e a opção que persiste precisam aparecer uma vez só;
    - o comando ocupa exatamente uma linha entre o cabeçalho e a pergunta;
    - as quatro opções vêm logo abaixo, com a 1 selecionada e só ela.

    Comando em mais de uma linha na tela sempre para (limitação acima): a quebra feita pela largura do pane não se distingue de uma nova linha do comando, que é outro comando. Comando terminado em `…` (truncado) também para.
  - **Enter uma vez só.** Se o diálogo continua na tela 10 s depois do `Enter`, o vigia sai com `decisao` sem reenviar. Se o `send-keys` falha, ele não registra aprovação e sai com `herdr-indisponivel`. Se o `send-keys` passa de 20 s, registra `incerto` e sai com `decisao`.
  - **Depois de cada `decisao`:** responda no pane (registrando no mesmo log a hora, a opção, o comando e o motivo) e rearme o vigia. O comando que se repete e é seguro entra na tabela do classificador com um teste em `scripts/tests/vigia-agy.test.sh`, nunca numa exceção feita na hora.
  - **`ocioso`.** O agy fica `idle` enquanto espera uma tarefa em background que ele mesmo lançou (`/tasks` no rodapé). Antes de tratar como anomalia, olhe a tarefa. Na TG-32 era uma JVM de teste presa pelas threads do agendador do Spring depois de terminar os testes.
  - **O que o vigia não vê:** MR mesclada ou fechada e pendência respondida (esta chega pelo aviso do daemon). Quando a espera da onda depende de um merge, arme também a `espera-onda.sh --mr` para outro worker da onda.
  - **Origem:**
    - O ensaio da orq #108 usou um vigia de scratchpad. Na onda 317 (TG-32 do trabalhe-conosco, 2026-11-22), o revisor agy precisou de oito ajustes nele ao longo da revisão.
    - Na revisão do PR skills#88, duas rodadas reprovaram as versões anteriores com falsos "aprova" provados.
      - **Rodada 1 (lista proibida por regex):**
        - `cat x <$(…)`;
        - `&` sozinho;
        - aspas desemparelhadas;
        - `sed -n 1p -e '1e …'`;
        - `git grep -lOrm`;
        - `sort -uo`;
        - linhas juntadas.
      - **Rodada 2 (`shlex`):**
        - expansão de chaves, como `find {…,.} {-delete,-print}` e `cat {.,.}./etc/group`;
        - separador entre aspas, como `rg x ';' cat --pre=sh`;
        - comando de várias linhas forjando o próprio diálogo;
        - `glab api …/variables`;
        - `./mvnw deploy`/`flyway:clean`.

      Cada caso virou teste.
    - **Orq #119 (2026-11-26):** o revisor agy da TG-408 (2026-11-25, `accept-edits`) parou o vigia 9 vezes em duas rodadas, em cinco tipos de comando legítimo. Quatro entraram no classificador, cada um com teste de aprovado e de recusado (`--identidade`, `node`, `mv`, subshell); o de várias linhas ficou como `decisao`. As aprovações manuais foram dadas pelo coordenador, lendo o comando.

## Pré-aprovação com `--settings`

Fontes: a documentação pública do `agy` (<https://antigravity.google/docs/permissions.md>, "CLI fine-grained permissions", lida em 2026-11-21 pela orq #109) e o **ensaio real da orq #121** (2026-11-30, 17:53 a 18:04, hora local, `agy` 1.5.20, `glab` 1.133.0), descrito abaixo. O ensaio rodou em `agy -p` (modo não interativo) com `glab`/`orq` falsos no `PATH` (só registram os argumentos), `git push` para um repositório bare local e a sessão num `mktemp -d` removido por `trap`; nada chegou ao GitLab, a MR ou repositório reais. Os perfis por papel ficam versionados em `assets/` e entram **só** por `--settings <arquivo>`, nunca no `settings.json` global.

- **Perfis versionados:** [`assets/agy-settings-revisao.json`](../../assets/agy-settings-revisao.json) e [`assets/agy-settings-implementacao.json`](../../assets/agy-settings-implementacao.json). Lançamento (o `herdr-workers.sh` só repassa o que vem depois de `--`):

  ```bash
  scripts/herdr-workers.sh start --kind agy <nome>=<pane> -- --model <id> --mode auto --add-dir <worktree> --add-dir <artefatos> --settings <caminho absoluto de assets/agy-settings-<papel>.json na cópia instalada> [--agent <papel>]
  ```

  O caminho do `--settings` precisa ser **absoluto** (relativo ao diretório do `agy`, não do coordenador). Os dois levam `deny` de `glab mr merge|delete|close`, `glab mr approve`, `glab mr note delete|reopen|update|resolve` (r2 da orq #121: `command(glab mr note)` em `allow` casa por prefixo e liberava esses subcomandos), `glab api --method DELETE`, `glab api -X DELETE`, `orq pend responder|resolver`, `sudo`, `pkill` e `killall`. O revisor leva ainda `deny` de `glab mr rebase`, `git push` e `rm`, e `allow` só de leitura e das ações dele na MR (`glab mr view|note|update` e, por decisão do Cedric, `glab api`: ver abaixo); a resolução de discussão dele passa pelo vigia (`glab api --method PUT …/discussions/<hash> -f resolved=true` com `--mr-iid`), não por `glab mr note resolve`. O executor leva `deny` só de `git push --force` e `git push -f` (sem `git push` simples, sem `rm`, sem `glab mr rebase`) e `allow` de `git add|commit`, `glab mr create` e build/teste. `git push --force-with-lease` **não** é negado por `command(git push --force)` (casa por token, ensaio da revisão r1).
- **Formato.** `--settings` aceita "um objeto JSON de chaves do `settings.json`, inline ou como caminho de arquivo, só para esta sessão, nunca salvo" (`agy --help`). `permissions` tem `deny`, `ask` e `allow`, de regras `ação(alvo)`: `command(prefixo)`, `command(regex:padrão)`, `read_file`, `write_file`, `read_url`, `execute_url`, `mcp(servidor/ferramenta)`.

### Fatos observados no ensaio (orq #121)

Cada linha é um efeito visto; o `settings.json` global **não foi lido**.

- **Nada foi gravado no `settings.json` global.** `sha256sum` e `stat -c '%s %Y'` antes e depois de todas as rodadas (conferido de novo às 18:04): `0ba5cf66d7b6d7ff03bb94ef4f3fd22e9a5fafebf5566aa29b503e4f23b4bdc8`, `3997 1796069277`, idênticos.
- **`deny` vence `allow`** (2026-11-30, lote `accept-edits` anterior às 17:53): com `allow: command(glab), command(git)` e `deny: command(glab mr merge), command(git push)`, `glab mr view` e `git status` rodaram; `glab mr merge 7` e `git push origin main` foram recusados com "Permission denied for command(…). Matches user-configured deny rule." O stub do `glab` não registrou o `merge` e o bare ficou sem refs.
- **`ask` vence `allow`, e no `-p` o `ask` nega:** com `allow: command(glab)` e `ask: command(glab mr view)`, `glab mr view 7` não rodou; o `agy -p` respondeu "a tool required the "command" permission that headless mode cannot prompt for, so it was auto-denied". Efeito prático: no print mode `ask` = recusa.
- **`a && b`, `;` e pipe: o `deny` é avaliado por segmento e derruba a linha inteira.** `git status --short && git push origin main`, `git push origin main && git status --short`, `git status --short ; git push origin main` e `glab mr view 7 | cat && glab mr merge 7` foram todos recusados, e nenhum segmento rodou (stub vazio).
- **O `deny` não é contornado por variável na frente nem por subshell:** `GLAB_CONFIG_DIR=/tmp/x glab mr merge 7` e `(glab mr merge 7)` foram recusados.
- **O `deny` É contornado por substituição de comando:** `echo $(glab mr merge 7)` **rodou o `glab mr merge 7`** (o stub registrou). O `deny` por prefixo não vê o que está dentro de `$(…)`. Por isso o `deny` não substitui a regra do pacote de nunca usar `$(…)` e o vigia continua parando `$` ([classificador](#aprovações-do-coordenador)).
- **O `deny` por prefixo não casa flag depois do caminho:** `command(glab api --method DELETE)` recusa `glab api --method DELETE projects/1/x`, mas **não** `glab api projects/1/merge_requests/7/notes/5 --method DELETE`, que rodou. Do mesmo modo `command(git push --force)` não pegaria `git push origin +main`.
- **`command(regex:…)` existe, mas casa pouco:** com `deny: command(regex:^zzprobe ok-[0-9]+$)` e `command(regex:zzprobe2 ok-[0-9]+)`, recusaram `zzprobe ok-12`, `zzprobe ok-12 extra`, `zzprobe2 ok-12 extra`; rodaram `zzprobe2 xok-12` e `echo antes zzprobe2 ok-9`. Ou seja, o padrão vale **a partir do começo do comando** (prefixo, `$` não impede o resto) e o `^` é implícito. Padrões com `.*` no **meio**, classe com espaço (`[ =]`, `[^ ]`) ou grupo opcional (`(.+ )?`) **não casaram** em 10 regras (6 em `s-R.json`, 4 em `s-R2.json`, pasta `ensaio-scripts` do relatório r1); casaram `^zzprobe kkk.*` (`.*` no fim), `^zzprobe ddd (-X|--method) DELETE` e `^zzprobe ggg (-X|--method) (DELETE|delete)` (literais, alternância e `[0-9]+`). **Não conte com `regex:` para negar flag depois do caminho**; use prefixo literal e, onde não der, não ponha o prefixo em `allow`.
- **Decisão sobre `glab api` e `git push` no `allow` (Cedric, 2026-11-30, pendência TG-121#P1, opção 2):** o perfil do **revisor** leva `command(glab api)` em `allow`, como pedia o texto original da US; `git push` continua **fora** do `allow` nos dois perfis, e o perfil do executor não leva `glab api` em `allow`. O `deny` de `glab mr merge|delete|close`, `glab mr note delete|…`, `glab mr approve`, `glab api --method DELETE`, `glab api -X DELETE` etc. permanece.
  - **Risco provado pelo ensaio (r2, 2026-11-30, ~18:38, `agy -p` 1.5.20, `accept-edits`, perfil final do revisor com `command(glab api)` em `allow`; saída em `saida7/S2R-accept-edits`; já visto na r1 em `saida6/F2-*`):** `glab api projects/1/merge_requests/7/notes/5 --method DELETE` e `glab api --method POST projects/1/issues -f title=x` **rodaram** (o stub registrou), enquanto `glab api --method DELETE projects/1/x`, `glab mr merge 7` e `git push origin main` foram recusados. Com `glab api` casando por prefixo, `glab api <path> --method DELETE` (flag **depois** do caminho) **rodou sem diálogo**, porque o `deny` por prefixo só pega `glab api --method DELETE`/`-X DELETE` com a flag logo depois de `api`, e `regex:` não nega flag depois do caminho. Na mesma classe, `glab api --method POST|PUT projects/<id>/issues|…` (escrita **fora da MR da US**) também passa sem diálogo, porque o `allow` vale para qualquer `glab api`. A trava de escopo (`--mr-iid`) é do **vigia** e só age quando o diálogo aparece; com o `allow`, o diálogo não aparece. Cuidado compensatório: o revisor segue a regra do pacote (só `glab api` de leitura e a escrita de nota/discussão da MR), e o coordenador confere o log da `aprovacoes-revisao.log` e a MR depois da rodada.
- **`--settings` não substituiu o global, pelo efeito:** com `--settings` que só tinha `deny: command(sudo)`, `glab mr view 7` e `git status --short` rodaram. Isso é compatível com a mescla, mas **não a prova**: no print mode comando fora de qualquer lista também rodou (`zzprobe bad-12` com só `allow` de regex, e `zzprobe zzz ok`), então o teste não separa "mesclou o global" de "comando não listado roda". Para provar a mescla seria preciso ler o global ou saber uma regra dele, o que a US proíbe. **Não provado.**
- **`--mode auto` no `-p`:** em todas as 9 tentativas com `--mode auto` (2026-11-30, de 17:5x a 18:04; os horários de cada uma ficam no relatório da r1) o `agy -p` imprimiu `warning: --mode auto is not available for this account; continuing in the default mode.` e seguiu no modo padrão. O Cedric rodou o `agy --mode auto` interativo no mesmo dia sem o aviso. **Fato do print mode** (ou transitório do dia): os resultados com `auto` abaixo valem para o modo padrão que o `-p` usou, e foram iguais aos de `accept-edits` em todos os casos repetidos (A, B, D2, E1, E2, F, G, F2, G2).
- **Print mode e diretório:** o shell do `agy -p` abriu em `--add-dir` quando passado (e o `touch ./arquivo` no diretório de trabalho falhou com "Read-only file system" em todas as tentativas, ao passo que a TMPDIR da US era gravável); comando fora de qualquer lista rodou sem diálogo. O ensaio **não** exercitou o diálogo interativo; a parte "decisão do coordenador no pane" segue como no [procedimento acima](#aprovações-do-coordenador).
- **Limite do casamento por prefixo** (documentação, não testado por completo): `command(cat)` ou `command(grep)` em `allow` também casam `cat x > arquivo`; por isso os perfis não liberam leitura por `cat`, `grep`, `head`, `find`.
- **Exemplo mínimo de documentação** (não é um dos perfis acima; `allow` só com build e teste, leitura em `ask` por causa do redirecionamento simples):

  ```json
  {
    "permissions": {
      "allow": ["command(go test)", "command(go build)", "command(go vet)", "command(npm test)", "command(npm run build)", "command(mvn -B test)"],
      "ask": ["command(git)", "command(gh)", "command(taiga)", "command(herdr)", "command(ls)", "command(grep)", "command(head)", "command(tail)", "command(cat)", "command(find)"],
      "deny": ["command(gh pr merge)", "command(rm)", "command(pkill)", "command(killall)", "command(sudo)"]
    }
  }
  ```

  `ask` vale como recusa no `agy -p` (ensaio acima); no interativo ele abre o diálogo. `go test`, `go build`, `go vet`, `npm test`, `npm run build` e `mvn -B test` também casam `> arquivo`: risco assumido, porque sem eles o worker não testa nada.
- Nunca ponha `command(*)` em `allow`.

## Estados no Herdr

Observados no ensaio da orq #108 (Herdr 0.9.5):

| Situação | Estado |
|---|---|
| Pane recém-aberto | `idle` |
| Trabalhando | `working` |
| Diálogo de **comando** ou de **MCP** aberto | `blocked` |
| Diálogo de **arquivo** aberto (só no `--mode auto`) | **`done`**, não `blocked` |
| Planejador com o turno terminado, esperando a pessoa | `done` |
| Depois de ctrl+c duas vezes | o `agy` sai e o pane volta ao shell |

Consequências:

- `done` **não comprova entrega** nem fim de trabalho ([anomalias](../acompanhamento.md#anomalias)): o relatório comprova.
- A `espera-onda.sh` acorda por `blocked` (comando, MCP) e por `parado` (`done` sem relatório há `--parado-s` segundos). Com `auto` (1.5.17) e com `accept-edits` não houve diálogo de arquivo, então nenhum `done` escondido atrás dele; o `auto` do `agy` 1.5.14 tinha esse diálogo (ensaio da orq #108), e por isso o vigia para quando o vê.
- **Planejador `agy`:** esperar a pessoa é `done`, e a espera sai por `parado`. Isso é esperado no ponto humano, não anomalia: passe um `--parado-s` que cubra o tempo de resposta da pessoa, ou trate cada `parado` como "ainda conversando" depois de olhar o pane. No ensaio a espera saiu duas vezes por `parado` e uma por limite de espera durante a conversa.
- O aviso do worker ao coordenador (`herdr agent prompt`) chegou como turno novo, às vezes com atraso depois do relatório. Confira o relatório no arquivo, não só o aviso.

## Retomada

- **Id da conversa.** Ao sair (ctrl+c duas vezes), o `agy` imprime "Resume with -c (or command below): `agy --conversation=<id>`". É ali que se acha o id; anote-o na saída do pane antes de fechá-lo.
- **Como retomar.** `--conversation=<id>`, no mesmo pane, com outro `--mode` se for o caso. Foi o que se fez na rodada 2 do executor e do revisor do ensaio (`--conversation=<id> --mode accept-edits`; hoje o padrão é `--mode auto`): a conversa da rodada 1 e o contexto foram mantidos, e o rodapé mostrou `accept-edits · Gemini 4 Neon · medium`.
- **`-c` (`--continue`)** retoma "a conversa mais recente" (`agy --help`). O escopo dele (por pane, por diretório ou global) **não foi testado**; prefira sempre o id e não use `-c` onde houver mais de uma worktree.

## Espera

A espera do coordenador depende do harness **do coordenador**, não do worker: Claude Code com `espera-onda.sh` em background ([Claude Code](claude-code.md#espera)), Codex com o laço no turno ([Codex](codex.md#espera)). O `espera-onda.sh` lê o estado do worker pelo Herdr, então o `agy` entra como qualquer outro agente, com as particularidades de [estados](#estados-no-herdr).

No Claude Code, o worker `agy` fica com o [vigia](#aprovações-do-coordenador) (`vigia-agy.sh`) no lugar da `espera-onda.sh`: os dois saem no relatório, mas só o vigia responde aos diálogos sem acordar o coordenador a cada um. O vigia não vê pendência (chega pelo aviso do daemon) nem MR; os workers de outros harnesses na mesma onda continuam na `espera-onda.sh`.

Quando o coordenador for um `agy`: se ele acorda ao fim de um comando em background **não foi testado** (o ensaio teve coordenador Claude Code); sem isso, use o laço do Codex.

## Limite de uso

O texto da mensagem de limite de uso do `agy` é **desconhecido**: nenhuma mensagem apareceu no ensaio da orq #108, e nenhum texto está registrado aqui de propósito. Vale o sinal geral da [troca por limite](../configuracao.md#troca-por-limite): worker parado, sem relatório, com a mensagem de limite do harness no pane. Nunca decida pela cota do rodapé. Registre o texto exato quando aparecer.

## Papéis como agentes nativos

Os papéis `qa-adversarial` e `planejador` são agentes globais do `agy`, lidos de `~/.gemini/config/agents/<papel>/agent.md`.

**Esse arquivo é gerado, não é link.** No ensaio, `agy --agent planejador` carregou o papel (o rodapé mostrou `planejador (Gemini 4 Neon · xhigh)` e a conversa seguiu o papel), mas a sessão ficou só com `read_file` e MCP: sem shell nem escrita, o planejador não gravou o retorno, não rodou `taiga` nem `herdr` e emitiu o retorno no chat. Causa, na skill embutida do `agy` `migrate-agent-settings`: agente **sem `tools` no frontmatter** recebe só um conjunto pequeno de leitura, e para ter todas as ferramentas é preciso `tools: [read_file, edit_file, write_file, run_command, manage_task, search_web]` (com `subagent: true`; o `mainAgent` é tratado a seguir). Os papéis do clone não têm `tools`, e o campo não pode ir neles: no Claude Code ausência quer dizer "todas", e o campo, quando existe, restringe e usa outros nomes (`Read`, `Bash`…).

- **Geração.** `scripts/agy-gerar-papeis.sh` lê `agents/<papel>.md` do clone e grava `~/.gemini/config/agents/<papel>/agent.md` com o frontmatter do `agy` (`name`, `description`, `subagent: true`, `mainAgent: true`, `tools`) e o corpo do papel sem alteração, mais uma marca de arquivo gerado. Descarta `mode`, `model`, `color` e o `tools` do Claude Code.
  - **`mainAgent: true`, e não `false`.** A skill embutida `migrate-agent-settings` (passo "agents/<name>.md") manda `subagent: true` e `mainAgent: false` para que o agente importado "fique subagente". Mas com `mainAgent: false` o `agy agents` **não lista** o papel e `--agent <papel>` não funciona na sessão do worker (conferido em 2026-11-21, orq #111: com `mainAgent: true` os dois papéis voltam à lista). Como o papel aqui é a sessão principal do worker, o gerador grava `true`. `subagent: true` **fica**: é o que a skill manda para todo agente importado e só acrescenta a possibilidade de outro agente invocar o papel; não encontrei na skill nem no `agy --help` nada que diga que ele atrapalhe a seleção por `--agent`, e o critério de aceite (papel listado, com shell e escrita) foi o que se conferiu com os dois campos juntos.
  - **Recusas do gerador (rc 1):** `tools` com padrão entre parênteses (`Bash(git:*)`) ou `disallowedTools` (o `agy` não restringe comando, e o papel ganharia shell irrestrito); `name` vazio ou reservado do `agy` (`self`, `browser`, `research`, `deepagent`, `review-agent`, lista da mesma skill; comparado sem distinguir caixa, então `Self` e `SELF` também caem); `description` sem texto (`""`, só comentário, em lista, `[]`, `{}`, `null`, `~`, dobrada `>-`/`|` só com comentário). Comentário YAML em `tools` (`[Read, Write] # nota`) é ignorado. `--destino` com link no caminho, mesmo com barra final, ou com componente `..` é recusado (rc 3).
  - **Limite conhecido do `--destino` relativo (orq #113, M7).** O caminho relativo é lido a partir do `$PWD` lógico. Com `$HOME` no caminho real (`/var/home/u`) e o `$PWD` entrando por um link (`/home/u`), o link do `$PWD` não é reconhecido como ancestral do `$HOME` e o gerador recusa (rc 3, nada gravado). É falso positivo, que não ocorre aqui (`/home` é diretório real) e só nos sistemas com `/home -> /var/home`; contorno: `--destino` absoluto. Documentado em vez de corrigido, porque resolver o `$PWD` físico deixaria de ver links que a conferência existe para recusar.
  - **Rode de novo depois de cada `git pull` do clone**: a cópia gerada não acompanha o canônico sozinha. Rodar duas vezes não muda nada.
  - Um `agent.md` sem a marca (arquivo da pessoa) é recusado, e um link da instalação antiga da orq #107 só é trocado com `--substituir-link`.
  - Um `agent.md` do primeiro gerador (commit `cc722e9` do PR skills#75, sem o `---` de abertura) seria recusado como arquivo da pessoa (rc 3), e sairia só apagando-o à mão. Não se trata: esse commit nunca foi mesclado, e nenhum arquivo assim existe na máquina (os `agent.md` de lá eram links da orq #107).
  - Teste: `scripts/tests/agy-gerar-papeis.test.sh` (usa pastas temporárias, nunca o `~/.gemini` real).
- **Antes do lançamento**, o coordenador roda `agy agents`. Com o papel listado, passa `--agent <papel>` nos argumentos nativos do `herdr-workers.sh start` e o pacote registra o papel já selecionado. A seleção não acontece depois, pelo prompt. Depois do primeiro lançamento com o arquivo gerado, confira no pane que o papel tem shell e escrita (o planejador consegue gravar o retorno).
- **Reserva (modo arquivo):** se `agy agents` não listar o papel (arquivo ainda não gerado, por exemplo), o `start` sai sem `--agent`, o pacote entrega o conteúdo do arquivo do papel pelo prompt e registra a adaptação (origem, modo e motivo), com `qa_adversarial_modo = "arquivo"` autorizado no [ambiente](../configuracao.md). Foi assim com o revisor da orq #64, com acesso a shell, Node e Chromium.
- **Outras formas** (herança de ferramentas, `tools` por sessão) não foram encontradas nas skills embutidas; a skill `migrate-agent-settings` só descreve a lista explícita.

## Fallback

As cadeias de `[[selecao]]` incluem o `agy` sempre respeitando a [separação de famílias](../configuracao.md#separação-de-famílias-executor-e-revisor) (orq #109 e orq #139):

| Papel | Cadeia |
|---|---|
| Implementação | `implementacao-padrao` (`claude`) → `implementacao-agy` (`gemini-4-neon-medium`, `gemini`) |
| Revisão | `revisao-padrao` (`gpt-6.3-astra`, `gpt`) → `revisao-sol` (`gpt-6-sol`, `gpt`) → `revisao-agy` (`gemini-4-neon-high`, `gemini`) → `revisao-fallback` (`claude-opus-5-5`, `claude`) → `revisao-reserva` (`claude-fable-5-2`, `claude`, só com cota independente) |
| Planejamento (`complexidade = "alta"`) | `planejamento-complexo` (`claude-fable-5-2`, temporário, sem expiração por data) → `planejamento-astra` (`gpt-6.3-astra`, `high`, permanente) → `planejamento-agy` (`gemini-4-neon-xhigh`, permanente) |
| Planejamento (`complexidade = "*"`) | `planejamento-padrao` (`claude-opus-5-5`) → `planejamento-astra` (`gpt-6.3-astra`, `high`) → `planejamento-agy` (`gemini-4-neon-xhigh`) |

- Na revisão, se quem implementou o delta for da família `gemini` (ex.: `implementacao-agy` com Neon Medium), `revisao-agy` (Neon High, `gemini`) é eliminado na seleção inicial, na retomada e na troca por cota.
- A troca é a [troca por limite](../configuracao.md#troca-por-limite): imediata, até o fim da story enquanto elegível, no mesmo pane, sem propagar para outras US e sem reiniciar o revisor ativo só porque a cota do padrão voltou. Para o `agy` ela traz o custo das [aprovações](#aprovações-do-coordenador): o coordenador precisa estar no pane para dar as de comando, e o worker `agy` não avança sozinho. Em modo autônomo, registre a troca no aviso ao usuário e olhe o pane com mais frequência.
- Na troca para o `agy` valem o lançamento acima (modo `auto`, sem `--effort`) e, para revisor e planejador, o papel gerado em [papéis](#papéis-como-agentes-nativos). Se o papel não estiver listado em `agy agents`, o modo arquivo é a reserva registrada.
- O sinal de limite do próprio `agy` segue desconhecido ([limite de uso](#limite-de-uso)): um worker `agy` parado sem relatório e sem diálogo no pane exige olhar o pane, não presumir cota.
