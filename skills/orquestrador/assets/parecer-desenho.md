# Parecer de desenho (etapa prévia)

Modelo preenchido pelo revisor independente (de família distinta da do executor) no fluxo `antecipado` (complexidade `alta`), conforme [revisão prévia](../references/revisao-previa.md). Grave de forma atômica em `<pasta da US>/revisao-previa/parecer-desenho.md` (via `.parecer-desenho.md.tmp` e `mv`). Esta etapa é somente leitura: não edite código, não abra discussão em MR/PR de código e não consuma a revisão R1.

- **Identidade:** onda, US (`<projeto> #<ref>`), ciclo (ciclo da US na Central), complexidade (`alta`), fluxo (`antecipado`).
- **Revisor:** alias, harness, modelo, família (distinta da do executor), papel (`qa-adversarial`) e pane (`<workspace>/<pane>`, com o id entre parênteses, [como citar](../SKILL.md#como-citar-um-pane)).
- **Proposta avaliada:** caminho de `revisao-previa/proposta-desenho.md`, branch base e SHA base conferidos.
- **Janela do parecer:** `inicio` e `fim` com fuso em RFC3339 (`AAAA-MM-DDTHH:MM:SS±HH:MM`).
- **Veredito do desenho:** `convergente` | `ajustes_na_consolidacao` | `impasse_para_decisao`.

## Premissas frágeis

- Para cada premissa frágil encontrada na proposta: o que foi assumido, onde pode falhar no ambiente ou código real e qual retrabalho geraria se descoberta só na R1. ("Nenhuma" se todas as premissas críticas estiverem sustentadas.)

## Caminhos omitidos e riscos de desenho

- Fluxos de erro, estados intermediários, corridas de concorrência, fronteiras de identidade, recuperação após falha, migração ou integração entre repositórios não cobertos pela proposta.

## Lacunas na estratégia de testes

- Casos de borda, regressões ou reproduções que precisam entrar no plano de testes da R1.

## Ajustes recomendados para consolidação

- Ajustes objetivos que o coordenador pode consolidar diretamente em `contrato-comportamento.md` sem abrir nova rodada de análise.

## Divergências que exigem decisão humana

- Pontos em que a escolha altera comportamento, escopo, compatibilidade ou risco aceito e não está resolvida nos critérios ou ADRs: opções, prós/contras, recomendação e o que fica bloqueado até a decisão. ("Nenhuma" quando convergente ou resolúvel na consolidação.)

## Fronteira com a revisão de código

- Este parecer pertence à etapa prévia (análise única no ciclo da US na Central), não conta como revisão de código, não registra aprovação por SHA e preserva integralmente a revisão completa na R1, a verificação das correções e do delta nas rodadas seguintes e a autonomia do revisor para apontar defeitos reais.

## Aviso ao coordenador

- Resultado do envio do aviso após gravar o arquivo (somente se o coordenador estiver `idle` ou `done`, conforme [despacho](../references/despacho.md#aviso-ao-coordenador)).
