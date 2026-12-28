# Acompanhamento e Central (`orq`)

## Espera armada e anomalias

Consulte estado com `scripts/herdr-workers.sh estado <agente>` e saída com `herdr agent read`. `done`/`idle` não comprova entrega. Com worker ativo, **não encerre o turno sem espera armada**, pela capacidade do runtime ([harnesses.md](harnesses.md#mecânica-de-espera-por-capacidade-do-runtime)):

- **Background reativo:** `orq onda esperar <agente>=<relatório> [--onda <id>] [--mr <url>]` em background (ou `scripts/vigia-agy.sh` para `agy`).
- **Sem wakeup de background:** delegue ao daemon `orq` (sinaliza via `herdr agent prompt`) ou rode `orq onda esperar --limite-s` curto no turno; sem panes auxiliares.

**Notificação única:** com espera armada ou daemon ativo, o worker grava atomicamente (`<arquivo>.tmp` → `mv`) e **não** envia `herdr agent prompt` (restrito ao modo sem espera/Central).

- **Sinais:** `--sha`/`--rodada`/`--inicio-epoch` valida via `orq relatorio validar`; filho em shell (`herdr-workers.sh filhos`) conta em `--background-s` (3600 s); com `--sair-pos-background`, acione `orq us retomar`. `--mr <url>` dispara pós-merge; `--onda` consome pendências uma vez (`orq pend consumir-aviso`).
- **Anomalias e cota:** `idle`/`done` sem relatório nem filho após `--parado-s` (600 s) = anomalia. `agy` `blocked` é esperado ([harnesses.md](harnesses.md#agy-antigravity-cli)). Filtro do provedor: peça o coletado; se repetir, fallback. Limite de uso aciona **troca imediata pelo fallback** via `orq alias selecionar` (família distinta, `--cota-esgotada` com `reavaliar_em`), sem propagar para outras US e sem reiniciar revisor ativo quando a cota voltar. Retomada pós-pendência exige `working` sustentado antes de `orq us evento … retomada`.

## Pendências pelo arquivo

Toda decisão/autorização humana (mesmo com a pessoa no pane) vai em `<pasta da US>/pendencias/.<slug>.md.tmp` (exceção: conversa ao vivo de planejamento; sem US em onda aberta, `missao.md`):

```markdown
---
tipo: decisao # duvida | autorizacao | decisao | validacao
titulo: <uma linha>
autor: <agente>
opcoes: # decisao: >=2 (max 1 recomendada); autorizacao: sem opcoes
  - id: 1
    titulo: …
    descricao: …
    recomendada: true
---
## Contexto / ## Pergunta / ## Recomendação / ## O que fica bloqueado / ## Evidências
```

Publique com `orq pend abrir <pasta da US>/pendencias <slug>` (saída `3` → `"pendência não registrada: <arquivo>"`; importe com `orq pend importar`). **Proibido a workers/revisores:** `orq pend responder`/`resolver`. Autorização de escrita em produção é dada no pane.

Leia via `orq pend ver <chave>` (válido: `respondida_por` web/`local`/`chat` de fala da pessoa). Acuse em 1 linha, aja e feche (`orq pend resolver`). **Respondida não volta a "aguardando você"**; dúvida nova = nova `P<n>`. Fala fora da Central → `responder` + `resolver`; ação sem fala → só `resolver --resposta "<evidência>"`.

## Central (`orq`)

Confirme disponibilidade com `orq coord registrar` (exit 0); com Central ativa, não publique tokens manuais na sidebar.

- **Onda:** `orq onda criar|adicionar|ver|proxima|esperar|encerrar`; `orq snapshot`.
- **US:** `orq us status <ref> plan|exec|rev|done --pane <p> --papel <p> --rodada <n> --modelo <id> [--esforco <e>]`, `orq us revisao`, `orq us achado`, `orq us pr-aprovar`, `orq us retomar`, `orq us evento`, `orq us espera <ref> "<motivo>"` (`--limpar`).
- **Alias, relatório e pendências:** `orq alias selecionar|validar`, `orq relatorio validar`, `orq pend abrir|ver|responder|resolver|importar`.
- **Recursos/MR:** `orq recursos gravar`, `orq mr add <ref> <url>`.

`ORQ_WEB_URL` vem de `$(herdr plugin config-dir orq)/orq.env`. Em `done`, dê destino às pendências da US; encerre quando `orq onda proxima` indicar `encerramento.pronta`.
