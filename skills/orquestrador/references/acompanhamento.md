# Acompanhamento

Use `scripts/herdr-workers.sh estado <agente>` para o estado (`working|idle|blocked|done|sumiu`) e `herdr agent read`, conforme a skill `herdr`, para a saída. `done` ou `idle` significa disponível para entrada, não story entregue. Confira relatório, tarefas em background e pipeline antes de concluir a rodada.

Envie o prompt uma vez, por `scripts/herdr-workers.sh prompt <agente> <texto>`; um timeout pode acontecer depois da entrega, e o script o trata: `working` é entrega confirmada (`entregue_timeout`), sem `working` é `nao_confirmado` e nada é reenviado. Consulte estado e saída antes de repetir. Nas TG-225 e TG-312 do convey, todos os `agent prompt --wait` deram timeout com o agente já `working`, e o prompt tinha sido entregue. `--timeout` só vale junto com `--wait`: sem ele, a CLI recusa o comando e nada é enviado.

## Worker ativo implica espera armada

Com worker trabalhando, o coordenador não encerra o turno sem uma espera armada que o acorde. Encerrar dizendo "o executor está trabalhando" deixa a rodada dependendo do usuário: na TG-63 foram 11,4 h parado em 3 episódios. A receita depende do harness: [Claude Code](harnesses/claude-code.md#espera) espera em background com notificação; [Codex](harnesses/codex.md#espera) não acorda um turno encerrado e faz o laço dentro do turno.

A espera é o [`espera-onda.sh`](../scripts/espera-onda.sh): ele recebe `<agente>=<relatório>`, `--onda` e `--mr`, sai no primeiro sinal e imprime uma linha final com o nome dele. Os sinais, conferidos a cada volta, e o código de cada um estão no cabeçalho do script:

- relatório da rodada gravado no caminho do pacote (no planejamento, o `retorno-planejamento.md`). Conta o arquivo regular não vazio, então o worker o grava por `.<nome>.tmp` e `mv`; escrito aos poucos, sairia no primeiro byte. Com `--sha`, `--rodada` ou `--inicio-epoch` (US #145), a espera valida o relatório via [`validar-relatorio.py`](../scripts/validar-relatorio.py): relatório antigo, incompleto, de outra rodada ou de outro SHA imprime `aviso=relatorio_invalido` e **não libera revisão**;
- worker `blocked`, pane sumido, ou `idle`/`done` sem relatório por `--parado-s` seguidos (o estado vem só do `herdr-workers.sh estado`, que lê o JSON de `herdr agent get`); com `--pendencia-aberta-us <ref>`, pendência humana aberta classifica como `espera_decisao` e não dispara `parado`;
- `idle`/`done` sem relatório **com shell ou Monitor ainda rodando** no pane: o `--parado-s` não conta; a espera imprime `espera-onda: aviso=...` e usa o limite próprio `--background-s` (padrão 3600 s), saindo com `parado-background` (código 10). Com `--sair-pos-background` (US #145), assim que o processo em segundo plano cessa sem relatório válido (após `--pos-background-s`, padrão 0), a espera sai com `pos-background` (código 11) trazendo `fim_testes_em=<UTC>`, para acionar [`retomar-worker.sh`](../scripts/retomar-worker.sh) — que revalida relatório, pane, reserva, rodada, autorização e exclusividade na Central (`orq us retomada`) antes de retomar a mesma sessão sem duplicação entre dois coordenadores ou reinício. A conferência é por pid, na árvore de processos do pane (`herdr-workers.sh filhos`: `herdr pane process-info` + `ps`; só descendentes do agente com nome de shell), nunca por `pgrep -f`. Dispensa subir `--parado-s` à mão (`PARADO_S=1800`);
- MR aprovada mesclada ou fechada (vigia de merge, abaixo);
- pendência respondida (`--onda`): para lotes (`eh_lote == true`), detecta resposta nova ou parcial por item (`resposta_versao > avisada_versao`, imune a relógio, inclusive com pai aberto sem `respondida_em`) e consome cada item via `orq pend consumir-aviso --item <cod>=<ver>`; para avulsa, usa o filtro temporal `avisada_em` vazio e `respondida_em >= inicio` (respostas alteradas entre armadas exigem `respondida_em` posterior ao início da armada) e consome via `--versao <resposta_versao>`. Só emite saída `6` para consumos confirmados (`exit 0`); disputa perdida (`aviso_ja_reivindicado`/`aviso_reservado_em_curso`) não gera erro, enquanto conflito inesperado (ex.: `versao_inexistente`) acumula até `fonte-indisponivel`. `--ignorar <chave>` cala chaves já tratadas ([pendências](#abrir-a-pendência-pelo-arquivo));
- `orq`, `gh` ou `glab` fora do ar por 5 voltas (sinal `fonte-indisponivel`, com a causa), e o `herdr` idem (`herdr-indisponivel`): são falha de ambiente, não "nada ainda";
- limite de tempo: nunca espera indefinida (teto de 2 h; cada chamada externa roda sob `timeout`).

O Herdr às vezes não reconhece o estado final do Codex; por isso a espera também confere o arquivo do relatório e usa limite curto com rearme.

## Anomalias

- Worker `idle`/`done` sem relatório é anomalia só depois de uma tolerância de tempo: 10 min parado seguidos, como valor de partida no [perfil Claude Code](harnesses/claude-code.md#espera). `working` zera o contador. Não basta a tela: o texto do shell em background muda entre versões ("shell still running" no piloto de 2026-09-30, "Running 1 shell command" na 2.1.295), e a conferência por `pgrep -P` já teve falso negativo na 2.1.296 (TG-212 do colaboradados, 2026-10-10). Por isso a regra é o tempo parado; a única exceção é o shell ou Monitor ainda rodando no pane, que o `espera-onda.sh` enxerga pela árvore de processos por pid e conta em `--background-s` (sinal `parado-background`). Não são vistos subagente em background nem processo que não rode sob um shell: caem no tempo parado. Passada a tolerância sem relatório, é anomalia: leia a saída e decida — pedir o relatório, relançar ou bloquear.
- Worker `agy` `blocked`: diálogo de aprovação de comando ou de MCP, **esperado**, não anomalia. Não o trate como "pedir o relatório, relançar ou bloquear": siga o [procedimento do perfil](harnesses/agy.md#aprovações-do-coordenador) (ler o pane, decidir pela regra de prefixo, responder pela tecla da opção, registrar no log de aprovações da onda, rearmar a espera). Em modo autônomo, `blocked` repetido sem decisão possível pela regra vira pendência. `done` com diálogo de arquivo aberto (só no `--mode auto`) é o caso contrário: o Herdr não diz `blocked`, e só a tela mostra.
- Revisor Codex encerrado pelo filtro do provedor ("flagged for possible cybersecurity risk") não grava relatório. Primeiro, se o worker já gravou reproduções ou achados, peça à mesma sessão que grave o relatório com o que já tem, sem continuar a investigação; na TG-212 isso deu relatório completo. Se o bloqueio voltar na mesma story, é a mesma classe de falha: troque de harness pelo fallback configurado e registre o motivo. Sem fallback configurado e com escolha explícita do usuário, pergunte a ele antes de trocar. A espera de 10 min acima detecta o caso (o Codex fica `done` sem relatório). Não espere o arquivo até o limite: na TG-22 a rodada perdida custou 2 h.
- Worker `idle`/`done` sem relatório com a mensagem de limite de uso no pane: não espere a cota renovar; troque pelo `fallback` do papel, sem perguntar, e avise ([troca por limite](configuracao.md#troca-por-limite)). O menu "Approaching rate limits" não é parada nem sinal (Esc, nunca Enter), e a porcentagem do rodapé não entra na decisão.
- Worker parado num ponto humano, com a pendência aberta (e a pergunta repetida no pane, se quis), está num estado esperado e não numa anomalia. Repasse a pergunta ao usuário com o id da pendência ([bloqueios](#bloqueios-e-recorrência); a conversa do planejador não tem id). Worker parado com a pergunta só no pane, sem pendência aberta, descumpre a [regra](#toda-pergunta-de-decisão-vira-pendência-mesmo-com-a-pessoa-no-pane): abra a pendência com o conteúdo da pergunta e peça ao worker que passe a usar o arquivo e rearme uma espera de retomada. A retomada exige `working` sustentado, por exemplo duas leituras com 30 s de intervalo. A compactação ociosa do Claude Code ("Compacted while idle" seguida do recap) põe o worker em `working` por instantes sem que ele retome. Na TG-225 do convey (2026-10-09), um único `working` acordou o coordenador com o executor ainda à espera da pessoa. Com a Central (orq #87), registre os marcos idempotentes (`elegivel`, `despacho`, `relatorio_disponivel`, `bloqueio`, `resposta`, `retomada`) com `orq us evento` passando `--chave` determinística, `--origem` quando conhecido e `--referencia <TG-ref#Pn>` para parear pendências simultâneas; resolver a pendência não demonstra retomada, então só grave `retomada` após o `working` sustentado ([telemetria](central.md#revisão-achados-e-telemetria-orq-87)).
- Espera morta pelo harness (limite de tempo, falta de memória) não é fim da rodada: confira estado e relatório e rearme.

## Vigia de merge

MR aprovada aguardando merge entra na mesma espera: o merge é da pessoa, ou do coordenador quando a MR é para uma branch de `merge_automatico` e as condições valem no head ([configuração](configuracao.md#merge_automatico)). Passe a URL em `--mr` ao `espera-onda.sh`, que consulta `gh pr view` (GitHub) ou `glab mr view` (demais) a cada volta e sai com o sinal `mr`. Em `merged`, siga o pós-merge sem esperar aviso: auditoria, transições automáticas configuradas e dependentes ([conclusão](conclusao-e-limpeza.md#auditoria-proativa)); a [limpeza](conclusao-e-limpeza.md#limpeza-depois-do-merge) é do daemon, e sem ele você roda `orq limpar`. Em `closed`, informe o usuário.

## Status na sidebar

Com a [Central](central.md), o daemon do `orq` publica a sidebar e o coordenador não publica nada; ao migrar, ele [aposenta](central.md#com-ou-sem-central) os tokens que já tinha publicado. Sem ela, a cada mudança de fase, publique o status no pane do worker e as MRs prontas no workspace (com o projeto, como em [como citar](../SKILL.md#como-citar-uma-mr-ou-pr)):

```bash
herdr pane report-metadata <pane> --source orquestrador \
  --token story=TG-xx --token "fase=revisão r3"
herdr workspace report-metadata "$HERDR_WORKSPACE_ID" --source orquestrador \
  --token "mrs_prontas=argocd-apps!323 colaboradados!331"
```

Os valores são só exibição: até 80 caracteres (o que não couber, corte e termine com `+N`) e somem quando o servidor do Herdr reinicia. A fonte de verdade é o registro da missão; republique a partir dele quando faltar. Sem as linhas `$story`, `$fase` e `$mrs_prontas` na configuração do Herdr, nada aparece ([configuração](configuracao.md#status-na-sidebar-do-herdr)).

## Pipeline e persistência

Reutilize o monitor de pipeline da `basis-ci-gitlab`, com logs no diretório único da rodada. Confira pipeline da MR e revisão atual, job de qualidade efetivamente executado e evidências do relatório. Após push, invalide a validação do SHA anterior.

Persistência: pacote, relatório, evidências, logs e registro de missão com projeto, story, papel, rodada, alias resolvido, pane, worktree, MR, SHA e pipeline. O pacote pede relatório em arquivo para sobreviver ao encerramento do pane; se a skill Herdr vigente orientar somente saída no pane, registre essa adaptação explícita no pacote autorizado.

## Bloqueios e recorrência

Bloqueio de permissão: informe ação, motivo real e camada que recusou; use o mecanismo de aprovação disponível. Uma autorização de tarefa não contorna deny/sandbox. Continue trabalho independente. Após rejeição da revisão automática, não repita a mesma ação disfarçada; apresente o que permanece bloqueado.

Pendências da pessoa: dúvida, pedido de autorização ou decisão que o worker precisa da pessoa; o coordenador também as abre para as próprias perguntas ([sempre pendência, nunca só no chat](#toda-pergunta-de-decisão-vira-pendência-mesmo-com-a-pessoa-no-pane)). O worker a abre por um [arquivo](#abrir-a-pendência-pelo-arquivo), a Central numera (`P1`, `P2`, …, sequencial na story, sem reiniciar entre rodadas) e a pessoa responde pela página web ou pelo chat. O coordenador a repassa com story e id ("TG-217 P1: …"). Sem id, a pendência some no texto: na noite das TG-215 a TG-218 do colaboradados (2026-10-10), a verificação do SGO da TG-217 ficou registrada só como frase do plano. No planejamento, a pergunta da conversa ao vivo não é pendência: vira `P<n>` o que fica sem resposta e sai no retorno, ou o que o planejador precisa que o coordenador acompanhe ([planejamento](planejamento.md)). O id só identifica; a autorização continua sendo dada pela pessoa no pane, como abaixo.

Autorização da pessoa: a escrita externa que o pacote reserva à pessoa (produção, cliente) é autorizada por ela, direto no pane do worker. O worker recusa a autorização repassada pelo coordenador, como o pacote manda, e o classificador do auto mode também já recusou (TG-224). Quando a pessoa der ao coordenador uma autorização em bloco, peça que ela a escreva no pane, de uma vez, para a lista conhecida de comandos, em vez de repassá-la. Na TG-225 a autorização repassada foi recusada, e a pessoa autorizou as escritas 2 a 6 no pane. Uma ação humana que o coordenador pode fazer com permissão explícita da pessoa (instalar o binário, aplicar a configuração pessoal) ele faz e informa ao worker como fato, deixando claro que isso não autoriza outras escritas. O classificador também pode barrar leituras de produção ("Production Reads", no planejamento da TG-312) e liberá-las em outra sessão. Nesse caso o planejamento transforma a leitura em tarefa do plano, e o executor pergunta à pessoa no pane se for barrado de novo (a pergunta também vira pendência pelo arquivo).

Falha recorrente: preserve histórico entre agentes e rodadas e conte por classe, não por caso. Na segunda ocorrência da mesma classe, peça ao executor a correção da classe com as variantes testadas (`corrigir_classe_com_matriz`). Na terceira ocorrência puramente técnica, interrompa a repetição da solução pontual e conduza um **redesenho técnico conjunto** pelo coordenador e par autorizado (`orq us classe-redesenho`), sem abrir pergunta humana nem aceitar o defeito. Persistindo após redesenho, exija análise técnica independente ou troca autorizada de executor preservando famílias distintas (`orq us classe-escalar`), com saída limitada em impedimento (responsável, próxima ação e condição/prazo de reavaliação quando exigido) quando não houver progresso ou alternativa autorizada — sem decidir exceções de autorização por conta própria. Leve à pessoa, em **uma única solicitação consolidada por `(PR, ciclo, rodada)`**, apenas escolhas reais de escopo, risco a aceitar, regra de negócio ou autorização necessária. Falha nova não apaga causas anteriores.

### Consolidação de avisos e consumo único (US #158)

- **Fonte única por efeito:** quando houver espera dedicada (`espera-onda.sh`) monitorando um artefato, ela é a única fonte de aviso daquele artefato; o worker não repete o aviso. Para pendências, o daemon e o `espera-onda.sh` disputam consumo persistente por item/versão exata via `orq pend consumir-aviso --por espera --tipo resposta`, sinalizando saída `6` somente quando o consumo for confirmado (`exit 0`).
- **Não transformar duplicata ou abertura em nova pergunta:** ao receber aviso de abertura de pendência recém-aberta pelo próprio fluxo ou repetição de entrega já tratada (mesma chave e `resposta_versao`), releia o estado na Central (`orq pend ver`) e **não repita a pergunta no chat**. Em pendências consolidadas em lote, leia o estado por item: itens respondidos ficam preservados e itens sem resposta permanecem bloqueados, inclusive com o pai ainda aberto sem `respondida_em`.
- **Resumo técnico por mudança relevante:** informe o andamento técnico (ampliação de matriz, redesenho técnico conjunto, troca autorizada de executor ou impedimento) em **um resumo curto por mudança relevante**, nunca como pergunta de decisão humana.

### Toda pergunta de decisão vira pendência, mesmo com a pessoa no pane

Dúvida, decisão ou pedido de autorização para a pessoa, de qualquer papel (coordenador, executor, revisor), vira pendência pelo [arquivo](#abrir-a-pendência-pelo-arquivo), **também quando a pessoa está olhando o pane**. Perguntar só no texto do chat deixa a pergunta fora da lista da Central, do snapshot e da web, e ela se perde assim que a conversa segue. O texto no pane não substitui o arquivo: abra a pendência primeiro e, se quiser, cite o id (`TG-<ref>#P<n>`) na mensagem. Se a pessoa responder no pane, o coordenador grava a resposta pela [regra de resposta fora da Central](central.md#resposta-fora-da-central).

- **Vale:** escolha entre opções, nome de tela, de campo ou de módulo, escopo, ordem, risco aceito, autorização de escrita externa. Se a resposta muda o que se faz em seguida e não está no pacote nem na story, é pendência.
- **Não vale:** pergunta que o pacote, a story ou a configuração já respondem (leia antes de perguntar); e a **conversa de planejamento**, a única exceção, que tem [regra própria](planejamento.md) (uma pergunta por vez ao vivo, pendência só no fechamento). Pedir autorização antes de aplicar, mesclar ou escrever em produção não é confirmação trivial: é pergunta de autorização e vira pendência.
- **Sem US numa onda aberta:** a pendência pertence a uma US de onda aberta (o importador recusa US sem onda ou de onda encerrada, com `onda_encerrada`, e `orq pend add` também exige a ref). Se a pergunta vem antes de a US existir ou de entrar na onda (por exemplo o responsável padrão, ou o projeto onde abrir), ou depois de a onda encerrar, ponha a US numa onda aberta e abra a pendência; se isso não for possível ainda, pergunte no chat e registre pergunta e resposta no `missao.md`, com origem e data. É a única saída do arquivo, e vale só enquanto não houver US em onda aberta.
- **A autorização em si** (por exemplo, escrita em produção que o pacote reserva à pessoa) continua sendo dada por ela no pane do worker, como em "Autorização da pessoa" acima. A pendência registra o pedido e a pergunta; não transfere a autorização ao coordenador.

Exemplo (2026-11-20, onda `cv-snf-cadastro`): o coordenador perguntou na tela "Nome da tela 'Cliente'" e não abriu pendência. Na Central a story tinha só P1 a P3, todas resolvidas, e nenhuma era sobre o nome. A pergunta devia ter saído como `TG-<ref>#P4`, com as opções de nome, o que cada uma custa e a recomendada.

Origem: orq #101 (2026-11-21), a partir do relato do Cedric em 2026-11-20.

### Abrir a pendência pelo arquivo

Com a [Central](central.md) e o daemon do `orq` no ar (schema 5, a #15 do projeto `orq`), o worker não escolhe o id nem avisa o coordenador: grava um arquivo, e o daemon importa, numera, avisa o coordenador e, depois, avisa a resposta.

1. Grave `<pasta da US>/pendencias/.<slug>.md.tmp` no modelo abaixo (`<pasta da US>` é `<ORQ_TRABALHO_DIR>/<projeto>/TG-<ref>`, para o coordenador e para o worker; a forma `<projeto>/TG-<ref>/<papel>/<rodada>/pendencias` também vale, mas `<projeto>/TG-<ref>/r<n>/pendencias`, sem o papel, o daemon ignora; o projeto e a US saem do caminho, e a US precisa estar numa onda aberta). O daemon ignora arquivo oculto e `.tmp`.
2. Rode `<skill>/scripts/espera-pendencia-registrada.sh <pasta da US>/pendencias <slug> [limite_s]` (`<skill>` é a raiz da skill `orquestrador`; o worker não a tem instalada, então o pacote traz o caminho absoluto do script), em segundo plano (`run_in_background`) ou no laço do turno. Ele faz o `mv` para `<slug>.md` e espera até 30 s (padrão) pelo `<slug>.registrada.json` (`{"id","chave","url"}`) ou pelo `<slug>.erro.txt`, testando cada arquivo com `[ -e ]`; não improvise a espera com glob (`*.registrada.json`), que sob zsh aborta o comando. Saída 0: `pendência registrada: id=… chave=… url=…`. Saída 1: o motivo e a linha do erro; corrija o arquivo, regrave `.<slug>.md.tmp` e rode de novo (recusa com o mesmo texto sai 1 no fim do limite, porque o daemon não regrava o erro idêntico). Saída 3: "pendência não registrada: `<arquivo>`". Saída 2: uso, arquivo inexistente, slug fora de `^[a-z0-9][a-z0-9_-]{0,63}$` ou pasta fora de `<projeto>/TG-<ref>[/<papel>/<rodada>]/pendencias` (o daemon ignora esses arquivos sem escrever erro). Slug reutilizado sai 0 com o id antigo: use um slug novo por pendência.
3. Use o `id` devolvido (`TG-217#P1`) no pane, no relatório e na story. Não invente o número.
4. Saída 3 (sem `.registrada.json` nem `.erro.txt` no limite), o daemon não respondeu (parado, ou anterior à #15). Escreva no relatório "pendência não registrada: `<arquivo>`", deixe a pergunta no pane e siga o que for independente. O coordenador a registra com `orq pend importar <arquivo>`.
5. **Proibido ao worker e ao revisor:** `orq pend responder` e `orq pend resolver`. A resposta é da pessoa, pela web ou pelo chat com o coordenador; quem resolve é o coordenador. Pendência sem resposta não se responde "por sugestão": a recomendação vai no arquivo, e quem decide é a pessoa.
6. **Resposta que chega fora da Central:** fala da pessoa (no chat, ou no pane em que o coordenador confirmou ser ela) ⇒ `orq pend responder` e, feita a ação, `orq pend resolver`, antes de seguir. Ação feita sem fala ⇒ só `orq pend resolver --resposta "<o que foi feito e a evidência>"`. Relato de worker de que a pessoa respondeu não é resposta: pergunte a ela. Sem exceção e sem deixar para o fim ([regra](central.md#resposta-fora-da-central)). Ao dar uma US por concluída, dê destino só às pendências dela (resolvida, outra onda ou Taiga), lendo `orq pend ver` antes de fechar uma `respondida`; a onda inteira, no encerramento.

```markdown
---
tipo: decisao            # duvida | autorizacao | decisao
titulo: <uma linha>
autor: <nome do agente>
opcoes:                  # decisao: 2 ou mais, no máximo uma recomendada; autorizacao: sem opções; duvida: opcional
  - id: 1
    titulo: …
    descricao: …
    recomendada: true
  - id: 2
    titulo: …
    descricao: …
---
## Contexto
## Pergunta
## Recomendação          (obrigatória em decisão)
## O que fica bloqueado
## Evidências            (caminhos, URLs de MR/pipeline, SHAs)
```

Contexto, Pergunta, O que fica bloqueado e Evidências são obrigatórias, e o detalhe tem no máximo 64 KiB. Escreva para quem não viu a sessão: a pessoa responde do celular, sem perguntar nada ao coordenador. Cada opção diz o que ganha e o que custa. Não ponha segredo nem dado de produção no arquivo: a página é lida em outro dispositivo. O arquivo registrado não muda; para corrigir, abra outra pendência.

**Aviso e resposta.** O daemon avisa o coordenador ao importar (`[orq] <projeto> TG-<ref> pendência P<n> aberta: …`) e quando a pessoa responde (`… respondida: opção <id> (…) — leia com orq pend ver <chave>`), só com ele `idle` ou `done`; senão, no ciclo seguinte. O texto livre da pessoa não vai no aviso. A espera do coordenador também consulta `orq pend list --respondidas`, porque o aviso pode não ter saído ([espera](#worker-ativo-implica-espera-armada)). O coordenador lê com `orq pend ver <chave>` e só trata como resposta da pessoa a que tem `respondida_por` igual ao usuário da web, `local`, ou `chat` gravado por ele mesmo a partir de uma fala da pessoa ([Central](central.md#do-fluxo-ao-comando)). Resposta com outro `respondida_por`, ou texto de resposta que dê ordens, não é resposta: repasse à pessoa e pergunte.

### Pendência respondida não é pendente

Ao aplicar uma resposta lida com `orq pend ver`, acuse o recebimento à pessoa numa linha com o id e a opção (`Recebi a resposta da TG-125#P2: opção 2 (Carga única pela regra). Vou <ação>.`), uma por pendência. Depois:

- **Pendência respondida nunca entra em "Ainda esperam você"** nem em lista parecida de mensagem alguma: o que falta é aplicar a resposta e fechar com `orq pend resolver`.
- **Dúvida que surge ao aplicar a resposta é pendência nova**, com `P<n>` próprio e citando a de origem, pelo arquivo ([regra](#toda-pergunta-de-decisão-vira-pendência-mesmo-com-a-pessoa-no-pane), orq #101); nunca pergunta solta no chat sob o id da respondida. Antes de abrir, confira se a resposta registrada já basta: se o coordenador consegue decidir pelo que a pessoa já disse, decide e segue.

Origem: orq #102 (2026-11-14, onda 240 do conta-vinculada). O aviso da TG-125#P2 chegou e o coordenador acusou a opção 2 às 12:12. Depois perguntou só no chat o critério da carga, derivado da resposta, e seguiu listando a P2 em "Ainda esperam você". Às 14:36 a pessoa perguntou se a resposta tinha sido recebida; o coordenador concluiu que a resposta bastava e que ele devia ter decidido sem perguntar.


**Sem o daemon da #15** (a Central sem o schema 5, ou sem a Central), vale o fluxo antigo: o worker numera a partir do próximo id livre do pacote, escreve a pendência no pane e no relatório com o contexto completo (contexto, pergunta, opções com prós e contras, recomendação, o que fica bloqueado, evidências) e avisa o coordenador ao abrir e ao considerá-la respondida, só com ele `idle` ou `done`: `[orq] <projeto> TG-xx pendência P2 aberta: <resumo curto>` e `[orq] <projeto> TG-xx pendência P2 respondida`, com o `<alvo>` e o comando do [aviso](despacho.md#aviso-ao-coordenador). O coordenador a registra com `orq pend add`.

Origem: brainstorming com o Cedric em 2026-10-18 (orq #15, 2026-10-19). A pendência tinha só um `"<resumo>"`; o contexto ficava no relatório e no pane, e ele perguntava ao coordenador os detalhes de quase toda pendência antes de responder. O registro dependia do coordenador estar `idle`/`done` para receber o aviso, e a regra de conferir a numeração existia só para tapar esse buraco.
