---
name: basis-web-frontend
description: >-
  UI web da Basis: Thymeleaf + HTMX + Tailwind v4 + DaisyUI 5, temas `basis-interno` e
  `basis-publico`, layout com sidebar, tabelas com cabeçalho/rodapé fixos, formulários, i18n,
  camada de espera, alertas (15 s), página de erro com `traceId` e e-mails HTML. Use ao criar
  ou alterar telas, fragmentos, CSS/JS ou templates de e-mail em apps Basis.
---

# Basis Web Frontend

Padrões de UI para apps web da Basis (pareada com `basis-spring-app`).

## 1. Stack e princípios

- **Thymeleaf** (SSR) + **HTMX** + **Tailwind v4** + **DaisyUI 5** (+ **List.js** quando houver
  ordenação/filtro client-side).
- Prefira componente DaisyUI → utilitário Tailwind → CSS próprio (`<style>` inline só com motivo).
- **Sem texto hardcoded:** todo rótulo vem de `#{chave}` (`messages.properties`).
- **Assets 100% locais (zero CDN):** JS vendored e fontes servidos pelo próprio app; gerados vão
  para `target/classes/static/` (nunca `src/`). Apenas `src/main/resources/static/images/` é versionado.

## 2. Identidade visual — `basis-interno` vs `basis-publico`

Toda aplicação Basis usa **obrigatoriamente** um dos dois temas institucionais (navy `#071A2E`,
laranja `#F68B1F`, Carlito e Inter Tight, com contraste WCAG medido):

| | **`basis-interno`** (autenticada) | **`basis-publico`** (sem login) |
|---|---|---|
| Layout | Sidebar navy à esquerda + header | Coluna única centrada, sem sidebar |
| Ação primária | Navy `#0A2E5C`, texto branco | Laranja `#F68B1F`, texto navy `#071A2E` |
| Referência | [`references/tema-interno.md`](references/tema-interno.md) | [`references/tema-publico.md`](references/tema-publico.md) |

- Defina o tema no `input.css` com `@plugin "daisyui" { themes: false; }` + `@plugin "daisyui/theme"`
  (`default: true`), removendo temas embutidos do bundle.
- Use cores semânticas (`bg-base-100`, `bg-base-200`, `text-base-content`, `text-primary`),
  nunca cores cruas (`bg-white`, `text-gray-700`).
- **Texto secundário:** use `text-base-content/70` (`/60` reprova contraste AA; evite `opacity-*`
  que acumula com transparência herdada).
- **Tokens de marca:** `--color-basis-navy: #071A2E; --color-basis-laranja: #F68B1F;`.
- **Logos** em `src/main/resources/static/images/` (cópias em [`references/assets/`](references/assets/)):
  branca no menu navy, assinatura completa em erro/login e marca quadrada (`marca-b-500.png`) em
  loader/favicon (`theme-color: #071A2E`).

## 3. Layout, tabelas e formulários

- **Layout interno (`templates/layout.html`):** `th:fragment="layout(content, activeMenu)"`
  recebendo `~{::section}`. Qualquer tag fora de `<section>` (ex.: `<script>` no fim do arquivo)
  é descartada em silêncio — mantenha `<script>` **dentro** de `<section>`.
  - Item ativo do menu via `th:aria-current="${activeMenu == 'x'} ? 'page'"` (nunca `.active`,
    que não existe no DaisyUI 5).
  - Contêineres fixos no layout: `#error-alert` e `#modal-root`. `appVersion` e `currentUser` vêm
    de `@ControllerAdvice` com `@ModelAttribute`.
  - **Cadeia de altura:** `h-screen overflow-hidden flex flex-col min-h-0` até o wrapper do
    conteúdo para que apenas as linhas da tabela rolem. Ver [`references/layout.md`](references/layout.md).
- **Tabelas:** cabeçalho (`thead`) e totais (`tfoot`) fixos com `table-pin-rows` +
  `border-separate border-spacing-0` + fundo opaco `bg-base-200`; apenas o `div` intermediário
  (`overflow-y-auto min-h-0`) rola. Barra de paginação é `div` irmã (`shrink-0`), nunca `<tfoot>`.
  Paginação server-side exige `ORDER BY` determinístico com desempate pela chave. Após List.js
  reordenar o DOM, chame `htmx.process(list.list)`. Ver [`references/tabelas.md`](references/tabelas.md).
- **Formulários:** `flex flex-col gap-4`, grid responsivo (`grid-cols-1 md:grid-cols-2 gap-4`),
  inputs `w-full`, `font-mono` em dados técnicos, erros abaixo do campo (`text-error text-sm` +
  `input-error`), Bean Validation no servidor. Ver [`references/formularios.md`](references/formularios.md).

## 4. i18n (`messages.properties`)

- Convenção `<entidade>.<elemento>.<propriedade>` (`funcao.campo.descricao`, `comum.*`, `app.*`),
  sem idioma na chave e sem reusar chave de formulário em cabeçalho de tabela.
- Inclua atributos (`th:title`, `th:placeholder`, `th:alt`, `th:hx-confirm`).
- Em `<script>`, **`th:inline="javascript"` é obrigatório** (`const msg = /*[[#{chave}]]*/ 'fallback';`);
  sem ele o comentário não é substituído e o fallback fica congelado. Nunca interpole `${dado}`
  dentro de template literal com crase (risco de XSS).
- Configure `spring.messages.encoding: UTF-8` e `fallback-to-system-locale: false`. Em mensagens
  com parâmetro (`MessageFormat`), dobre aspas simples (`''`) e formate anos/IDs como string.
- Detalhes em [`references/i18n.md`](references/i18n.md).

## 5. Erros, espera de tela, alertas, HTMX e e-mail

- **Página de erro (`templates/error.html`):** obrigatória (`server.error.whitelabel.enabled: false`,
  `include-stacktrace: never`, `include-message: never`), exibindo status, mensagem amigável,
  botão de retorno e **`traceId`** (Micrometer) em `font-mono`. Erros HTMX (`htmx:responseError`)
  renderizam alerta em `#error-alert`. Ver [`references/paginas-de-erro.md`](references/paginas-de-erro.md).
- **Espera e alertas:** toda ação lenta (POST, GET pesado e download) usa a camada de espera
  (`data-carregando` / `data-baixar`); alertas de erro/sucesso (`data-alerta`) têm botão X e
  fecham em 15 s (pausando em hover/foco/seleção). Ver [`references/espera-e-alertas.md`](references/espera-e-alertas.md).
- **HTMX + CSRF:** fragmentos dedicados (`-fragment.html`, sem layout) + envio do token CSRF em
  POST/PUT/DELETE com Spring Security.
- **E-mails HTML:** moldura em tabela + CSS inline de [`references/email-modelo.html`](references/email-modelo.html)
  (sem Tailwind/DaisyUI/JS), imagens em `images.basis.com.br`, 1 botão com URL por extenso e
  versão texto puro (`multipart/alternative`). Ver [`references/emails.md`](references/emails.md).

## References

- [`references/tema-interno.md`](references/tema-interno.md) · [`references/tema-publico.md`](references/tema-publico.md) — paletas, contrastes medidos e fontes.
- [`references/frontend-build.md`](references/frontend-build.md) — `input.css`, `package.json`, `frontend-maven-plugin`, `.gitignore` e watch mode.
- [`references/layout.md`](references/layout.md) · [`references/tabelas.md`](references/tabelas.md) · [`references/formularios.md`](references/formularios.md) — templates completos.
- [`references/i18n.md`](references/i18n.md) · [`references/paginas-de-erro.md`](references/paginas-de-erro.md) · [`references/espera-e-alertas.md`](references/espera-e-alertas.md).
- [`references/emails.md`](references/emails.md) · [`references/email-modelo.html`](references/email-modelo.html) · [`references/assets/`](references/assets/).
