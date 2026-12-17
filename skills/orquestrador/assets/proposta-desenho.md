# Proposta de desenho (etapa prévia)

Modelo preenchido pelo executor antes de codificar nas US classificadas como `media` (fluxo `roteiro`) ou `alta` (fluxo `antecipado`), conforme [revisão prévia](../references/revisao-previa.md). Grave de forma atômica em `<pasta da US>/revisao-previa/proposta-desenho.md` (via `.proposta-desenho.md.tmp` e `mv`). Esta etapa é somente leitura sobre o código alvo: não commite implementação nem abra MR/PR de código.

- **Identidade:** onda, US (`<projeto> #<ref>`), ciclo (ciclo da US na Central), complexidade (`media` | `alta`), fluxo (`roteiro` | `antecipado`).
- **Executor:** alias, harness, modelo, família e pane (`<workspace>/<pane>`, com o id entre parênteses, [como citar](../SKILL.md#como-citar-um-pane)).
- **Janela da proposta:** `inicio` e `fim` com fuso em RFC3339 (`AAAA-MM-DDTHH:MM:SS±HH:MM`).
- **Base lida:** story, critérios de aceite, branch base, SHA base, ADRs, arquivos e referências consultados.

## Caminhos e componentes afetados

- Arquivos a criar ou alterar (caminhos exatos) e papel de cada mudança.
- Arquivos e contratos explicitamente preservados (o que não será alterado).
- Integrações com outros repositórios, scripts, CLI ou serviços externos, se houver.

## Regras de comportamento e invariantes

- Fluxo principal e contratos de entrada/saída.
- Regras para bordas, erros e invariantes críticos (concorrência, identidade, recuperação, migração e integração entre repositórios, quando aplicáveis).
- Compatibilidade com o estado atual e decisões já vigentes.

## Limites e exclusões

- O que fica fora do escopo desta US.
- Premissas assumidas pelo executor e risco caso alguma premissa falhe.
- Pontos que dependem de confirmação ou decisão externa.

## Estratégia de testes

- Casos reproduzíveis planejados (caminho feliz, bordas, falhas e regressões).
- Comandos locais isolados e evidências esperadas para a R1.

## Dúvidas ou decisões pendentes

- Lista de pontos que exigem confirmação do revisor (no fluxo `antecipado`) ou decisão da pessoa (via pendência em `<pasta da US>/pendencias/`), ou "nenhuma".

## Aviso ao coordenador

- Resultado do envio do aviso após gravar o arquivo (somente se o coordenador estiver `idle` ou `done`, conforme [despacho](../references/despacho.md#aviso-ao-coordenador)).
