# E-mails

Todo e-mail em HTML que uma aplicação da Basis envia usa a mesma moldura: fundo cinza-frio,
cartão branco de até 600px, logo sobre branco, faixa laranja de 4px, conteúdo em Carlito e
rodapé de mensagem automática. A moldura completa, com todos os componentes, está em
[`email-modelo.html`](email-modelo.html): copie-a e apague o que o e-mail não usa.

Capturas em [`assets/email/`](assets/email/), em 680px (`-desktop`) e 375px (`-celular`):
o modelo com todos os componentes, o acesso ao SGO, uma notificação curta, uma aplicação
pública e a tabela em colunas.

A referência em produção é o tema `basis` do Keycloak (`sso_keycloak_codigo_fonte`,
`theme/src/main/resources/theme/basis/email/html/template.ftl`), em FreeMarker. Os e-mails de
boas-vindas e de admissão do `webhook_create_user` (`argocd-apps`, ConfigMap `templates`)
são anteriores a este padrão: cabeçalho navy, Arial, 720px e paleta própria (`#0b2a4a`).
Ao mexer neles, migre para a moldura daqui.

## Por que não é o HTML da tela

E-mail não é página. O Outlook no Windows desenha com o motor do Word, que ignora `flex`,
`grid`, `max-width` e boa parte do CSS. O Gmail aceita `<style>` e classes, mas descarta o
`<style>` inteiro em alguns casos (conta que não é do Google no app, CSS com erro de sintaxe).
Nenhum cliente roda `<script>`. Por isso:

- **Layout em `<table role="presentation">`**, nunca `flex`, `grid` ou `float`. O
  `role="presentation"` impede o leitor de tela de anunciar a tabela de layout como tabela
  de dados.
- **Estilo inline em cada elemento.** O `<style>` do `<head>` só ajusta o respiro abaixo de
  600px, com `!important`, porque só ele supera o `style` inline. É refinamento: quando o
  cliente o descarta, o e-mail continua legível.
- **Nada de Tailwind, DaisyUI, HTMX ou JS.** As classes do tema não chegam ao cliente de e-mail.
- **Largura máxima de 600px**, com `width="100%"` e `max-width:600px`. O comentário
  condicional `<!--[if mso]>` prende 600px no Outlook, que ignora `max-width`.
- **`color-scheme: light`.** O modo escuro do cliente inverte as cores por conta própria e não
  há como testar todos os clientes. A moldura pede o tema claro, como faz o Keycloak.
- **Imagens por URL absoluta em `https://images.basis.com.br/`**, com `width`, `height` e
  `alt`. O cliente de e-mail não alcança o `static/` da aplicação, e anexo inline (CID) vira
  clipe de anexo em vários clientes. O logo da moldura é
  `https://images.basis.com.br/logos-basis/logo_basis_2021_200x88.png`, exibido a 120×53.

## Cores e fontes

As mesmas do tema [`basis-interno`](tema-interno.md), escritas em hexadecimal porque e-mail não
tem variável CSS. Contrastes medidos (WCAG 2.x):

| Papel | Cor | Token do tema | Contraste |
| --- | --- | --- | --- |
| Fundo externo | `#EDF1F5` | `base-200` | — |
| Cartão | `#FFFFFF` | `base-100` | — |
| Borda e divisória | `#D3DAE2` | `base-300` | — |
| Texto | `#1B2A38` | `base-content` | 14,6:1 no branco |
| Texto secundário (rótulo, rodapé) | `#5A6775` | ≈ `base-content/70` | 5,8:1 no branco; 5,1:1 no fundo |
| Título | `#071A2E` | `secondary` | 17,6:1 |
| Botão e link | `#0A2E5C`, texto branco | `primary` | 13,5:1 |
| Faixa do cabeçalho | `#F68B1F` | `accent` | só preenchimento, nunca texto |

Fontes: corpo em `Carlito,Calibri,'Segoe UI',Arial,sans-serif` e títulos em
`'Inter Tight',Carlito,Calibri,'Segoe UI',Arial,sans-serif`. O cliente de e-mail não baixa
fonte da aplicação; quem tem Calibri (Outlook, Windows) vê a métrica dos documentos da Basis, e
os demais caem em Segoe UI ou Arial. Não use `@font-face` nem Google Fonts: Outlook e Gmail
não carregam fonte externa, e a pilha de reserva já cobre os dois.

**Aplicação pública** (tema [`basis-publico`](tema-publico.md)): a moldura é a mesma, só o
botão muda para laranja `#F68B1F` com texto navy `#071A2E` (7,2:1), nunca texto branco sobre
laranja (2,4:1).

## Componentes

Todos estão em [`email-modelo.html`](email-modelo.html), na ordem em que costumam aparecer.

- **Sobretítulo e título.** O sobretítulo diz o sistema e o assunto (`SGO · Admissão`), em
  13px maiúsculo `#5A6775`. O título é um `<h1>` de 22px em `#071A2E`. Um `<h1>` por e-mail;
  seções usam `<h2>` de 17px.
- **Tabela de dados**, para login, protocolo, prazo e valor: rótulo à esquerda, em 13px
  maiúsculo secundário, e valor em negrito à direita. Login, senha, protocolo e código vão em
  fonte mono (`Consolas,Menlo,'Courier New',monospace`), para não confundir `l`, `1` e `I`.
- **Tabela em colunas**, para listas curtas (documentos, lançamentos, pendências): cabeçalho
  com fundo `#EDF1F5` e texto de 13px maiúsculo secundário (5,1:1), linhas separadas por
  `#D3DAE2`, número alinhado à direita, situação em negrito na cor do papel (as dos avisos,
  abaixo) e total em negrito na última linha. Aqui a tabela é de dados, então fica sem
  `role="presentation"` e com `<th>`. **No máximo 4 colunas**, para caber em 375px; abaixo de
  600px, a classe `colunas` reduz o respiro e o cabeçalho (11px, sem espaçamento entre letras),
  senão `LANÇAMENTOS` e `PENDENTES` empurram a tabela para fora da tela. Lista
  maior que umas 15 linhas, ou com mais colunas, vai em anexo (CSV ou PDF) ou em link para a
  tela; e-mail não é relatório.
- **Botão, um só, com a ação principal.** Uma `<td>` com o fundo e um `<a>` com `padding` e
  `display:inline-block`, para que toda a área seja clicável, inclusive no Outlook. Logo
  abaixo vai o endereço por extenso ("Se o botão não abrir, copie este endereço"), porque há
  cliente que bloqueia o botão e há quem leia o e-mail em texto puro.
- **Passos numerados:** círculo navy de 24px com o número, título em negrito e uma linha de
  detalhe em secundário.
- **Avisos**: borda lateral de 4px e rótulo na cor do papel, fundo num tom claro e texto na cor
  do corpo. Os papéis e as cores são os de `--color-info/success/warning/error` do tema:

  | Papel | Borda e rótulo | Fundo | Rótulo no fundo |
  | --- | --- | --- | --- |
  | Informação | `#0A6E9E` | `#E7F2F8` | 4,9:1 |
  | Concluído | `#137547` | `#E8F4EE` | 5,1:1 |
  | Atenção | `#8F5A00` | `#FBF3E4` | 5,3:1 |
  | Erro | `#B3261E` | `#FBEAE9` | 5,6:1 |

  O aviso de atenção é âmbar-escuro, não o laranja da marca, pelo mesmo motivo da tela: a
  atenção nunca pode se confundir com a identidade da Basis.
- **Rodapé, fora do cartão:** `Mensagem automática do <sistema>. Não responda a este e-mail.`
  e `Basis Tecnologia da Informação S.A.`, em 13px secundário. Se a mensagem tiver a quem
  responder, o contato vai no fim do conteúdo ("Dúvidas: …"), não no rodapé.

## Assunto, pré-cabeçalho e texto puro

- **Assunto com o prefixo do sistema entre colchetes**: `[SGO] Seu acesso ao SGO`,
  `[BASIS SSO] Redefinir senha`. O prefixo permite filtrar e reconhecer a origem na caixa de
  entrada. O `<title>` repete o assunto.
- **Pré-cabeçalho:** o primeiro `<div>` do `<body>`, oculto, com uma frase que resume a
  mensagem. Sem ele, o cliente mostra ao lado do assunto o primeiro texto que encontrar, em
  geral o `alt` do logo.
- **Mande também a versão em texto puro** (`multipart/alternative`). Ela é o que aparece em
  leitor de texto, relógio e notificação, e e-mail só com HTML pontua pior no filtro de spam.
  No Spring, `MimeMessageHelper.setText(texto, html)`.

## Thymeleaf no Spring

O modelo é um template Thymeleaf natural: o texto de exemplo fica no HTML e o `th:text` o
troca na hora do envio. Guarde os e-mails em `templates/email/` e processe com o
`TemplateEngine` que o Spring Boot já configura:

```java
Context ctx = new Context(Locale.forLanguageTag("pt-BR"));
ctx.setVariable("nome", pessoa.nome());
ctx.setVariable("link", link);
String html = templateEngine.process("email/acesso-sgo", ctx);
String texto = textoPuro(pessoa, link);   // ver abaixo

MimeMessageHelper msg = new MimeMessageHelper(mailSender.createMimeMessage(), true, "UTF-8");
msg.setSubject("[SGO] Seu acesso ao SGO");
msg.setText(texto, html);
```

O resolver que o Boot configura só lê `.html`, em modo HTML. Monte o texto puro no código:
são poucas linhas (saudação, o que aconteceu, o endereço por extenso).

**Comentário explicativo no template é `<!--/* ... */-->`**, que o Thymeleaf remove. O
comentário HTML comum (`<!-- ... -->`) vai junto no e-mail enviado. Os condicionais do Outlook
(`<!--[if mso]>`) são a exceção: precisam chegar ao cliente.

Textos fixos vêm do `messages.properties` (`th:text="#{email.acesso.titulo}"`), como na tela
(ver [`i18n.md`](i18n.md)). Valor vindo do usuário entra sempre por `th:text`, que escapa
HTML; `th:utext` só para HTML que o próprio código montou.

## Testar antes de enviar

- **Abra o arquivo no navegador**, em 600px e em 375px: o modelo é legível estático.
- **Envie no staging para o Mailpit** da aplicação (há instâncias em `argocd-apps`, como
  `manifests/mailpit`), que mostra HTML, texto puro e cabeçalhos sem entregar a ninguém.
  Teste nunca vai a destinatário real a partir da produção.
- **Confira no Outlook e no Gmail** quando o layout fugir da moldura: são os clientes que mais
  divergem.
