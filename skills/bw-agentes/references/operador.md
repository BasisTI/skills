# Guia do operador

## Pré-requisitos e configuração

Ambiente Linux com `/usr/bin/python3` 3.11+ e a [CLI oficial do Bitwarden (`bw`)](https://bitwarden.com/help/cli/). Por segurança, o wrapper não descobre `bw` nem `git` pelo `PATH` herdado do projeto ou do `npm`: usa `/usr/bin/git` fixo e procura `bw` apenas nos diretórios confiáveis explícitos (`/home/linuxbrew/.linuxbrew/bin/bw`, `/usr/local/bin/bw` e `/usr/bin/bw`), nessa ordem. Se o `bw` estiver em outro local confiável, informe o caminho absoluto no campo opcional `bw` dentro de `[bitwarden]`.

Crie o diretório de estado com permissão `0700` (`mkdir -m 0700 -p ~/.local/state/bw-agentes`) e a configuração em `~/.local/state/bw-agentes/config.toml` com o servidor Vaultwarden, o nome exato da organização e os aliases de projeto:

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

## Vincular as duas contas

Confira o servidor (por exemplo, `https://vault.exemplo.invalid`) e a organização configurada em `~/.local/state/bw-agentes/config.toml`. Use duas contas dedicadas, membros comuns confirmados. A primeira deve visualizar itens sem ocultar senhas. A segunda deve editar os itens das coleções de destino. Reserve a conta proprietária para administração.

No terminal privado, execute uma vez `bw-agentes configurar`. Autentique primeiro a conta de leitura e em seguida a de escrita. Digite e-mail, senha e segundo fator localmente quando solicitados. O comando verifica identidades distintas, vínculo com a mesma organização e visibilidade das coleções. Bloqueia cada perfil ao terminar. Nenhum item é criado nessa etapa. A listagem da CLI não comprova permissão de edição. Para repetir apenas a conferência de escrita use `bw-agentes admin validar`.

Cada perfil tem seu próprio diretório, `leitura/` ou `escrita/`, com o estado do `bw` e um `conta.json` com a identidade vinculada. Não copie esses arquivos para repositórios, nuvem ou bases de notas. Evite redirecionar a saída de comandos interativos. Confira os perfis antes de informar as senhas.

## Cadastrar e testar uma credencial

No terminal privado, use uma coleção explícita. O exemplo a seguir cria um item persistente no servidor se você confirmar. Para testar, use apenas um valor fictício que nunca tenha sido uma senha real.

```sh
bw-agentes admin cadastrar --projeto app-exemplo development-validacao-api-token
```

O cadastro cria um Login de propriedade da organização em uma única coleção. Informe a identidade e o segredo nos prompts ocultos. Confirme o destino antes de digitar `criar`. O wrapper transmite o item por stdin ao `bw`, sincroniza e confere a gravação. Não substitui homônimos. Em caso de interrupção ou resultado incerto, confira o cofre antes de repetir. A sessão de escrita é bloqueada ao sair, sem abrir um socket.

- Use nomes em minúsculas como `production-pagamentos-api-token`, com prefixo `production`, `staging`, `development` ou `infra`. Os tipos de Login suportados são `api-token`, `api-key`, `login`, `oauth-client` e `webhook-secret`. Chaves SSH não são tratadas por este fluxo.
- Os campos `environment`, `service` e `credential_type` derivam do nome. A parte entre o prefixo e o tipo é o serviço, incluindo eventual qualificador. Os demais campos de texto são `scope`, `expires_at`, `owner` e `rotated_at`. Datas opcionais em `YYYY-MM-DD`. Não inclua segredos nos metadados.
- O nome de usuário ou Client ID vai em Usuário, o token, senha ou Client Secret em Senha. Para metadados opcionais sem valor, pressione Enter.

## Importar credenciais de arquivos locais

O operador executa o comando no terminal privado. Confira procedência, seletores e destinos antes de usar qualquer manifesto. Os caminhos são relativos à pasta do TOML, absolutos ou iniciados por `~/`. A fonte precisa ser um arquivo regular UTF-8 do operador, de até 4 MiB e sem acesso de grupo ou terceiros. Use modo `0600`. O wrapper rejeita links simbólicos como arquivo final, manifestos graváveis por terceiros e chaves desconhecidas.

```sh
bw-agentes admin importar importacao-exemplo.toml --validar-local
bw-agentes admin importar importacao-exemplo.toml --dry-run
bw-agentes admin importar importacao-exemplo.toml
```

- `--validar-local` confere a sintaxe, os caminhos, permissões, nomes, seletores, valores obrigatórios e duplicatas sem usar o servidor.
- `--dry-run` abre o perfil de escrita e compara os Logins visíveis após a sincronização. Exibe a origem, o destino, a decisão e os nomes dos campos divergentes. Não grava itens nem comprova permissão de edição.
- Sem opção, o comando refaz o plano completo. Se houver novos itens, digite `criar` uma vez para autorizar a criação deles. Enter nessa primeira pergunta cancela o lote inteiro. Para cada conflito, digite `atualizar` para editar aquele ID. Enter ou qualquer outra resposta mantém esse item e passa ao próximo. Não há autorização coletiva para atualizar.
- Cada execução com cofre pede um desbloqueio do perfil de escrita. O comando bloqueia o perfil ao terminar. O socket de leitura não participa da importação.

### Estrutura de um manifesto

```toml
[destino]
projeto = "app-exemplo"

[[credenciais]]
arquivo = "~/tmp/exemplo-fila-staging.txt"
nome = "staging-mensageria-login"
formato = "linhas"
usuario = 1
senha = 2
```

Cada entrada aceita `projeto` próprio, que prevalece sobre o padrão. A busca é restrita à coleção explícita da organização configurada. Não há fallback para compartilhado. `somente_simulacao = true` na seção `[destino]` permite apenas validação local e simulação.

| Formato | Seletores de usuário, senha e URI |
|---|---|
| `valor` | Uma linha usada como senha. Omita os seletores |
| `linhas` | Posição inteira começando em 1. Linhas em branco contam |
| `env` | Nome da variável em atribuições simples como `TOKEN_ID`. Aspas externas opcionais. Não executa shell nem expande variáveis |
| `rotulos` | Rótulo exato antes do primeiro sinal de dois-pontos, como `Client Secret` |
| `json` | Caminho como `dados.0.token` ou `subscriptions[topic=eventos_pedido].parameters.secret`. Índices começam em zero. O filtro exige um único resultado |

Exceto em `valor`, use `senha` como seletor obrigatório. Informe `usuario` para os tipos `login` e `oauth-client`. Use `uri` para adicionar uma URL HTTPS sem parâmetros, fragmento ou credenciais. Os seletores apontam para a fonte. Nunca inclua valores de autenticação no manifesto. Em `[credenciais.campos]` podem ser informados os metadados não secretos `scope`, `expires_at`, `owner` e `rotated_at`, com datas entre aspas no formato `YYYY-MM-DD`. Os demais campos são derivados do nome.

### Atualizações e retomada

A comparação usa os itens ativos que o perfil consegue listar pelo nome na coleção. Nomes ambíguos, conflito de maiúsculas, itens de várias coleções, senha oculta ou tipo incompatível impedem a execução do lote. Itens arquivados ou na lixeira podem ficar fora da listagem. Confira o histórico antes de recriar um item removido.

Os campos ausentes do padrão são adicionados mediante confirmação. O importador mantém a identidade quando omitida, metadados opcionais omitidos, URIs anteriores, notas, TOTP e outros campos. Não altera as permissões ou o projeto do item. Um campo opcional vazio não preenche automaticamente a data de rotação.

Antes de gravar, o importador relê a fonte e compara o estado atual do destino com o plano. Depois de cada operação sincroniza e verifica o resultado. Essa verificação reduz a janela de concorrência, mas não é uma transação entre clientes. Evite edições simultâneas. O resumo fica no terminal, sem relatório com valores. Se ocorrer uma falha, os itens já confirmados permanecem. Confira o último destino no cofre, corrija a causa e refaça a simulação. Os itens iguais serão ignorados. As fontes permanecem intactas.

## Consultar pelo perfil de leitura

Execute `bw-agentes abrir --minutos 30` e mantenha o terminal aberto. Em outro terminal, se tiver criado o exemplo, confira com `bw-agentes verificar development-validacao-api-token --projeto app-exemplo`. Depois do teste, o operador pode remover o item fictício pelo cofre web.

O parâmetro `--projeto` aceita uma coleção ou identificador completo listado em `[aliases]`. Sem esse parâmetro, o wrapper tenta reconhecer o projeto pelo `.ai-memory.toml` mais próximo e o remoto Git `origin`. A busca segue `buscar_em`, por padrão projeto e depois compartilhado. A verificação exige nome exato e para diante de coleção ausente ou ambígua. Listar e buscar mostram apenas caminhos no padrão. Os aliases e a ordem de busca facilitam a descoberta e não isolam projetos.

Encerre com Ctrl+C no terminal original ou execute `bw-agentes bloquear` em outro terminal do mesmo usuário. Confira a mensagem de bloqueio no terminal original. Um `SIGTERM` comum também aciona o bloqueio. Se o processo for interrompido à força com `SIGKILL` ou a confirmação falhar, bloqueie o perfil afetado no terminal privado com o comando correspondente.

```sh
env -u BW_SESSION BITWARDENCLI_APPDATA_DIR="$HOME/.local/state/bw-agentes/leitura" bw lock
env -u BW_SESSION BITWARDENCLI_APPDATA_DIR="$HOME/.local/state/bw-agentes/escrita" bw lock
```

## Executar um comando com credenciais

No início do expediente, execute `bw-agentes abrir --minutos 480` no seu terminal privado. Uma sessão iniciada com uma versão anterior precisa ser reaberta. Em cada repositório, o agente executa o consumidor de sua escolha sob as permissões do próprio harness. O comando fica no cliente. O servidor recebe apenas o projeto e os mapeamentos.

```sh
bw-agentes run --env API_TOKEN=app-exemplo/staging-pagamentos-api-token -- python3 consulta.py
bw-agentes run --projeto app-exemplo \
  --env CLIENT_ID=staging-integracao-oauth-client.username \
  --env CLIENT_SECRET=staging-integracao-oauth-client.password \
  -- python3 cliente.py
```

Os nomes de scripts são exemplos. Use `--env VAR=[coleção/]item[.campo]` antes de `--`, repetindo a opção conforme necessário. O campo padrão é `password`. O único outro campo permitido é `username`. A coleção explícita é exata e dispensa identificação do projeto. Sem ela o wrapper usa a ordem de busca configurada. Uma referência ambígua, ausente ou sem valor cancela toda a execução. O wrapper reserva as variáveis do perfil e do ambiente básico.

O processo herda o diretório, a entrada padrão e o ambiente do cliente, sem `BW_SESSION` e sem as variáveis `BW_` e `BITWARDEN*`. Os valores mapeados existem no ambiente do comando e podem ser herdados por seus filhos. A saída padrão e os erros passam por pipes com mascaramento de valores literais. Evite saída binária e programas que exijam TTY. O código de saída do comando é propagado. O encerramento da sessão impede novas consultas e não interrompe programas já iniciados.

## Limites de confiança

O socket pertence ao usuário Linux. Enquanto a sessão estiver aberta, qualquer processo com acesso ao socket pode solicitar os campos de Login disponíveis no perfil de leitura. O reforço da proteção do socket fica para uma versão posterior. Esta versão mantém o uso direto do wrapper, sem catálogo de ações parametrizadas. Os aliases organizam a busca e não isolam projetos. O mascaramento não protege logs gravados pelo processo, representações transformadas nem transmissões pela rede. Evite executar código desconhecido com o cofre aberto. A sessão do `bw` fica no processo de leitura e nos subprocessos do próprio `bw`.

Consulte a [CLI oficial](https://bitwarden.com/help/cli/) e as [permissões de coleção](https://bitwarden.com/help/collection-permissions/).
