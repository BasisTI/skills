# Medição do piloto de revisão antecipada (US orq #155)

Ferramenta de leitura independente (`scripts/medir-piloto.py`) para comparar custo total, rodadas de código, devoluções, recorrências por PR, regressões e defeitos relevantes após aprovação entre fluxos (`direto`, `roteiro`, `antecipado`) por complexidade (`simples`, `media`, `alta`), sem alterar a API nem o banco da Central (`orq`).

## Política de avaliação

- **Hipótese do piloto:** mediana de até **4 rodadas de código** nas próximas **5 US de alta complexidade** no fluxo `antecipado`, sem aumento dos defeitos relevantes após aprovação em relação à linha de base.
- **Sem teto à revisão:** a meta de até 4 rodadas é exclusivamente hipótese de avaliação do piloto. Ela nunca impõe limite de rodadas nem autoriza aprovação sem correção.
- **Resultados futuros em aberto:** enquanto não houver amostra suficiente no fluxo `antecipado`, o relatório registra explicitamente `em_aberto` ou `amostra_insuficiente` e exibe os limites dos dados.

## Fontes de dados (somente leitura)

1. **Central (`orq`), exclusivamente leitura:**
   - `orq metricas --onda <id> --output json`
   - `orq us recorrencia --onda <id> --output json`
   - `orq diario --onda <id> --limite 0 --output json`
   - O script aceita os arquivos JSON salvos (`--metricas`, `--recorrencia`, `--diario`, repetíveis) ou consulta diretamente via `--coletar-orq --onda <id>` (somente leitura).
2. **Registro humano complementar `contrato-comportamento.md` (convenção do piloto):**
   - Arquivo na pasta de trabalho da US (`~/tmp/orquestrador/<projeto>/TG-<ref>/contrato-comportamento.md`).
   - **Não se confunde com o contrato JSON de execução** emitido por `scripts/selecionar-alias.py`.
   - O script lê **apenas** o cabeçalho delimitado (sem parser genérico de Markdown e sem varrer o corpo):
     - linhas `Chave: valor` antes da primeira seção `## `; **ou**
     - quando o arquivo começa por H1 e explicações (como na matriz preenchida da US #154), exclusivamente a seção `## Cabeçalho` (ex.: `## Cabeçalho (convenção do piloto)`) com bloco cercado `yaml` ou linhas `Chave: valor`, parando imediatamente ao encerrar o bloco/seção:
     - `Onda`: inteiro positivo
     - `US`: `<projeto>/<ref>`, `<projeto>#<ref>` ou `<projeto> #<ref>`
     - `Ciclo`: inteiro positivo
     - `Complexidade`: domínio fechado `simples`, `media` ou `alta`
     - `Fluxo`: domínio fechado `direto`, `roteiro` ou `antecipado`
     - `Início` e `Fim`: início e fim da análise antecipada em **RFC3339 com fuso obrigatório** (ex.: `2026-12-17T10:00:00-03:00` ou `...Z`); `fim` pode ficar vazio (`fim:`, `""`, `null`) em ciclo aberto, caso em que `planejamento_s` permanece `desconhecido` (sem inventar duração)
     - `Executor` e `Revisor`: papéis/modelos observados
   - Exemplo ilustrativo em [`assets/piloto-medicao-exemplo/contrato-comportamento.exemplo.md`](../assets/piloto-medicao-exemplo/contrato-comportamento.exemplo.md).
3. **Complemento estruturado JSON (`--complemento <arq.json>`):**
   - Permite informar, sem tocar na Central: `complexidade`, `fluxo`, `analise_antecipada` (`{inicio, fim}` em RFC3339 com fuso), `papeis`, intervalos adicionais por fase (`planejamento`, `execucao`, `revisao`, `ci`, `espera_humana`, `cota`) ou `tempos_s`, `defeitos_pos_aprovacao` e `pos_aprovacao_verificada: true`, `regressoes_extra` e `prs`.
   - Exemplo em [`assets/piloto-medicao-exemplo/complemento-exemplo.json`](../assets/piloto-medicao-exemplo/complemento-exemplo.json).

## Regras de contagem e proteção contra distorções

- **Identidade `(us, ciclo)`:** reaberturas (`ciclo 1`, `ciclo 2`) são medidas separadamente, sem misturar rodadas nem tempos.
- **Deduplicação de revisões corrigidas:** múltiplas entradas da mesma `(us, ciclo, rodada)` são consolidadas numa única rodada, prevalecendo a mais recente (`atualizada_em`, `registrada_em`, `id`).
- **Retries de CI não inflam rodadas de código:** devoluções puras de `ci` com `0/0/0` achados e eventos `ci.retry`/`ci.reexecutado` do diário ficam em `retries_ci_ignorados`, preservando `rodadas_codigo`.
- **Aprovação parcial e PRs canônicas:** URLs de PR são canonicalizadas (`https`, host minúsculo sem porta padrão `:443`/`:80` e sem ponto terminal, caminho sem barra final/query). Aprovar uma PR enquanto outra PR da mesma US/ciclo segue devolvida marca `aprovacao_parcial: true` e não fecha o ciclo.
- **União de intervalos:** intervalos simultâneos ou sobrepostos de planejamento, execução, revisão, CI, espera humana e cota são mesclados em UTC antes da soma, evitando dupla contagem.
- **Ciclos incompletos e lacunas:** ciclos com `ciclo_completo: false` ou despacho/revisão/bloqueio em aberto têm `tempo_decorrido_s = null` (`desconhecido`) e não entram na mediana de tempo decorrido de ciclos completos. Qualquer fase sem evidência ou pós-aprovação não verificada é marcada explicitamente como `desconhecido` (nunca inventada como zero).

## Procedimento reproduzível

### 1. Reproduzir o exemplo de linha de base (ondas 435 e 436)

A partir da raiz da skill `skills/orquestrador`:

```bash
python3 scripts/medir-piloto.py --metricas assets/piloto-medicao-exemplo/metricas-onda-435.json --metricas assets/piloto-medicao-exemplo/metricas-onda-436.json --complemento assets/piloto-medicao-exemplo/complemento-exemplo.json
```

O comando reproduz as 21, 17 e 14 rodadas de `orq/143`, `orq/144` e `orq/145`, 49 devoluções, mediana 17, a lacuna de ciclo incompleto em `orq/145` e o status `em_aberto` da hipótese do piloto ([`assets/piloto-medicao-exemplo/relatorio-exemplo.md`](../assets/piloto-medicao-exemplo/relatorio-exemplo.md)).

### 2. Medir ondas reais da Central (somente leitura) com registros do piloto

```bash
python3 scripts/medir-piloto.py --coletar-orq --onda 435 --onda 436 --onda 451 --us orq/143 --us orq/144 --us orq/145 --complemento /caminho/complemento.json --contrato-comportamento /caminho/contrato-comportamento.md --saida-md /caminho/relatorio-piloto.md --saida-json /caminho/relatorio-piloto.json
```

### 3. Executar a suíte de testes isolados

```bash
bash scripts/tests/medir-piloto.test.sh
```
