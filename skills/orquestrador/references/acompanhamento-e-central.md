# Acompanhamento e Central (`orq`)

## Espera armada e anomalias

Consulte estado com `orq worker estado <nome> [--filhos]` e saída com `orq worker ler <nome> [--fonte visivel|recente]`. `done`/`idle` não comprova entrega. Com worker ativo, **não encerre o turno sem espera armada**, pela capacidade do runtime ([harnesses.md](harnesses.md#mecânica-de-espera-por-capacidade-do-runtime)):

- **Background reativo:**
  - **Herdr Desktop (`hc`/`herdr-app`) ou eventos da Central:** `orq onda acompanhar [<id>] [--limite-s <n>]` em background (cursor persistente via API) ou `scripts/vigia-agy.sh` para `agy` (usa `orq worker *` nos dois backends).
  - **`herdr` TUI:** `orq onda esperar <agente>=<relatório> [--onda <id>] [--mr <url>]` em background (ou `scripts/vigia-agy.sh` para `agy`).
- **Sem wakeup de background:** delegue ao daemon `orq` (sinaliza via `herdr` no TUI ou via receptor dedicado `orq runtime receptor` no `herdr-core`/`hc`) ou rode `orq onda acompanhar --limite-s` / `orq onda esperar --limite-s` curto no turno; sem panes auxiliares.

**Notificação única:** com espera armada ou daemon ativo, o worker grava atomicamente (`<arquivo>.tmp` → `mv`) e **não** envia prompts ao coordenador.

- **Sinais:** `--sha`/`--rodada`/`--inicio-epoch` valida via `orq relatorio validar`; filhos em shell (`orq worker estado <nome> --filhos`) contam em `--background-s` (3600 s). Após fim de background sem relatório, acione `orq us retomar` (TUI) ou reconcilie com `orq worker estado|ler|enviar` (`hc`). `--mr <url>` dispara pós-merge; `--onda` consome pendências uma vez.
- **Anomalias e cota:** `idle`/`done` sem relatório nem filho após `--parado-s` (600 s) = anomalia. `agy` `blocked` é esperado ([harnesses.md](harnesses.md#agy-antigravity-cli)). Filtro do provedor: peça o coletado; se repetir, fallback. Limite de uso aciona **troca imediata pelo fallback** via `orq alias selecionar` (família distinta, `--cota-esgotada` com `reavaliar_em`), sem propagar para outras US e sem reiniciar revisor ativo quando a cota voltar. Retomada pós-pendência exige `working` sustentado antes de `orq us evento … retomada`.

## Pendências pelo arquivo

Toda decisão/autorização humana (mesmo com a pessoa na sessão) vai em `<pasta da US>/pendencias/.<slug>.md.tmp` (exceção: conversa ao vivo de planejamento; sem US em onda aberta, `missao.md`):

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

Publique com `orq pend abrir <pasta da US>/pendencias <slug>` (saída `3` → `"pendência não registrada: <arquivo>"`; importe com `orq pend importar`). **Proibido a workers/revisores:** `orq pend responder`/`resolver`. Autorização de escrita em produção é dada na sessão do coordenador.

Leia via `orq pend ver <chave>` (válido: `respondida_por` web/`local`/`chat` de fala da pessoa). Acuse em 1 linha, aja e feche (`orq pend resolver`). **Respondida não volta a "aguardando você"**; dúvida nova = nova `P<n>`. Fala fora da Central → `responder` + `resolver`; ação sem fala → só `resolver --resposta "<evidência>"`.

## Central (`orq`) e runtimes (`herdr` TUI e `herdr-core`/`hc`)

Confirme saúde e runtime com `orq doctor` e registre o coordenador com `orq coord registrar <nome> --modelo <id> [--esforco <e>] [--runtime herdr|herdr-core] [--receptor <id>]` (detecta `$HC_TERMINAL_ID` ou `$HERDR_PANE_ID`). Com Central ativa, não publique tokens manuais na sidebar.

- **Herdr Desktop (`herdr-core`/`hc`):** envios automáticos do daemon (avisos web/CI) e `orq despacho executar` exigem iniciar o coordenador sob `orq runtime receptor --instancia <id> --dir-estado "${ORQ_STATE_DIR:-$HOME/.local/state/orq}" -- <cmd>` e registrar `--runtime herdr-core --receptor <id>` **antes** de `orq onda criar` (`vinculo_instancia_id` é imutável na onda).
- **`orq.env`:** precedência ambiente do processo > `$XDG_CONFIG_HOME/orq/orq.env` (`~/.config/orq/orq.env`, `0600`) > legado `$(herdr plugin config-dir orq)/orq.env`.
- **Workers:** `orq worker abrir|enviar|tecla|estado|ler|renomear|fechar|listar|capacidades`.
- **Onda:** `orq onda criar|adicionar|ver|proxima|acompanhar|esperar|encerrar`; `orq snapshot`.
- **Despacho e reservas:** `orq despacho preflight|plano|executar|transicao|validar|conferir`; `orq reserva criar|renovar|liberar` (`renovar --status --modelo [--esforco]` persiste modelo/esforço atomicamente).
- **US:** `orq us status`, `orq us revisao`, `orq us achado`, `orq us pr-aprovar`, `orq us retomar`, `orq us evento`, `orq us espera`.
- **Alias, relatório e pendências:** `orq alias selecionar|validar`, `orq relatorio validar`, `orq pend abrir|ver|responder|resolver|importar`.
- **Recursos/MR/Limpeza:** `orq recursos gravar`, `orq mr add <ref> <url>`, `orq limpar`.

Em `done`, dê destino às pendências da US; encerre quando `orq onda proxima` indicar `encerramento.pronta`.
