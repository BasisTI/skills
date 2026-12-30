---
name: basis-sgo-jira
description: >-
  Integração de apps Basis (Java Spring `@HttpExchange` ou Python `ks-jira`) com o SGO (Jira
  Server 6.3.13, REST v2, Basic Auth): ocorrências, `createmeta`/`editmeta`, TableGrid (iGrid),
  anexos, JQL e classificação de erros. Use ao implementar/depurar integração com SGO e antes
  de qualquer escrita de teste (sempre apontar para `sgo.stg.basis.com.br`).
---

# Integração com o SGO (Jira Server 6.3.13)

O SGO roda **Jira Server 6.3.13** (`/rest/api/2/…`, Basic Auth — sem `/rest/api/3`, sem ADF,
sem API token). Campos de tabela usam o plugin **idalko iGrid** (`/rest/idalko-igrid/1.0/…`) e
há post-functions que reescrevem campos após `201`.

**Regra crítica de ambiente:** produção (`https://sgo.basis.com.br`) e staging
(`https://sgo.stg.basis.com.br`) aceitam as **mesmas credenciais** — só a URL separa a fila
real do RH do ambiente de teste, e o default das aplicações costuma ser produção. Confira a URL
configurada no arranque antes de qualquer escrita.

Fronteiras: estrutura Spring em `basis-spring-app`, Python em `basis-python-app`, texto de nota
de incidente em `basis-relatorio-incidente`.

## 1. Identificadores e cliente

- `base-url`, `project-id`, `issue-type-id` e `grid-id` (= id do customfield do grid) vêm de
  **configuração**, nunca de constantes.
- IDs de customfield e opções de lista vêm do `createmeta` em runtime (nunca hardcoded).
- **Java:** `@HttpExchange` + `RestClient` com `HttpClient.Version.HTTP_1_1` explícito,
  `X-Atlassian-Token: no-check`, Basic Auth, config sob `application.sgo.*` ([`references/cliente-java.md`](references/cliente-java.md)).
- **Python:** `ks-jira` (`KS_SGO_USER`/`KS_SGO_PASSWORD`), que devolve `None` sem credencial
  (trate adiando o trabalho); endpoints não cobertos (`notifyUsers`, iGrid) usam `jira_client._session`
  ([`references/cliente-python.md`](references/cliente-python.md)).

## 2. Chamadas anônimas mentem

| Chamada sem credencial | Retorno real |
|---|---|
| `GET /rest/api/2/issue/createmeta` | `200` com catálogo (não prova credencial válida) |
| `POST /rest/api/2/search` | **`200` com `total: 0`** (falso "não existe") |
| `GET /rest/api/2/issue/{k}/editmeta` | Ocorrência sem `fields` |

Sempre valide presença de credencial antes de buscas de duplicidade e registre no startup se a
verificação está ativa.

## 3. Catálogo (`createmeta`/`editmeta`), payload e datas

- **`createmeta`** rege criação; **`editmeta`** rege edição (listas diferentes).
- `createmeta` não expõe opções desabilitadas pelo RH e rótulos podem conter lixo (`U+00A0`):
  **persista sempre o `id` numérico da opção**, nunca o rótulo. Versione fixtures de teste com
  data no nome e valide contagens.
- **Formas no `fields`:** `float` numérico (nunca `"R$ ..."`), `select`/`radiobuttons` como
  `{"id": "…"}`, `multiselect` como `[{"id": "…"}]` (array mesmo com 1 item), `cascadingselect`
  como `{"id": "pai", "child": {"id": "filho"}}`. Omita campos nulos, `tableGridCFType`,
  `scripted-field` e `message`.
- **Três formatos de data no mesmo envio:**
  - `datepicker`: `yyyy-MM-dd`
  - data-hora: `yyyy-MM-dd'T'HH:mm:ss.SSS-0300` (offset sem dois-pontos)
  - coluna de data do **TableGrid**: milissegundos de época no fuso configurado (`America/Sao_Paulo`,
    nunca UTC ou `ZoneId.systemDefault()`, senão a data anda 1 dia para trás em silêncio).
- Detalhes em [`references/campos-e-payload.md`](references/campos-e-payload.md).

## 4. TableGrid (iGrid) e anexos

- **iGrid:** `GET`/`POST /rest/idalko-igrid/1.0/grid/{gridId}/issue/{issueId}` usando o **id
  numérico** da issue (não a chave `PROJ-123`). Leitura pode vir em `values` ou `rows`; escrita
  envia escalar e leitura devolve `{"value": "..."}`. Distinga lista vazia de erro de rede.
  Ver [`references/tablegrid-igrid.md`](references/tablegrid-igrid.md).
- **Anexos:** `POST /rest/api/2/issue/{chave}/attachments` (multipart, campo `file`, 1 arquivo
  por chamada, `X-Atlassian-Token: no-check`). **`200` com `[]` significa que nada foi gravado.**
  Higienize o nome do arquivo, valide SHA-256 antes do upload e consulte existentes com
  `?fields=attachment`.

## 5. Classificação de erros (pelo corpo, não só pelo HTTP)

| Resposta | Classe | Ação |
|---|---|---|
| `400` com `errorMessages` | Permanente | Preserve e exiba a mensagem do Jira (sem alerta) |
| `400` com `errors` por campo | Permanente + alerta | Erro de mapeamento; logue **nomes dos campos**, nunca valores |
| `401` / `403` | **Transitório** + alerta | Credencial expirada/inválida — não descarte trabalho |
| `404` | Permanente + alerta | Projeto/ocorrência ausente |
| `429` / `5xx` / timeout | Transitório | Backoff exponencial |
| `200` com corpo de erro / não-JSON | Permanente (+ alerta se não-JSON) | Sempre valide o corpo antes de dar sucesso |

Detalhes de retry/backoff em [`references/falhas-e-retry.md`](references/falhas-e-retry.md).

## 6. Escrever com segurança e idempotência

- **Testes manuais apontam para `sgo.stg.basis.com.br`** (confira IDs no `createmeta` do staging).
- **Chave que desliga escrita:** checada **em runtime** no método, nunca por `@ConditionalOnProperty`
  (que congela no `process-aot` em imagem nativa).
- **Se for inevitável testar em produção:** combine com o dono da fila, reuse uma ocorrência de
  teste marcada (`[TESTE — IGNORAR]`) em campo que post-function não reescreva, e coloque trava
  em código recusando editar sem a marca.
- **Idempotência por etapa:** (1) criação da issue protegida por chave persistida localmente;
  (2) grid protegido por checagem "já tem linha?"; (3) anexos comparados por contagem `(nome, tamanho)`
  via `?fields=attachment`. Em Python, use outbox transacional. Esgotar tentativas **para e alerta**
  sem descartar o pedido.

## 7. Dados pessoais (LGPD)

- Nunca logue payload, JQL nem mensagem de exceção de busca (erro `400` devolve a JQL com CPF).
- Buscas com dado pessoal usam `POST /rest/api/2/search` (nunca `GET` com CPF na URL) e
  `maxResults: 0` quando a pergunta for só existência. Para CPF em JQL com `~`, busque com e sem
  pontuação (`OR`).
- Credenciais sempre fora do versionado; valide privilégios mínimos em `GET /rest/api/2/mypermissions`.

## References

- [`references/campos-e-payload.md`](references/campos-e-payload.md) — `createmeta`, cascatas, tipos, datas e PostgREST.
- [`references/tablegrid-igrid.md`](references/tablegrid-igrid.md) — plugin iGrid, `values`/`rows` e idempotência.
- [`references/cliente-java.md`](references/cliente-java.md) — `@HttpExchange`, `RestClient`, `@ConfigurationProperties` e saga.
- [`references/cliente-python.md`](references/cliente-python.md) — `ks-jira`, `_session`, webhooks e outbox.
- [`references/falhas-e-retry.md`](references/falhas-e-retry.md) — classificação de erros, backoff e alertas.
