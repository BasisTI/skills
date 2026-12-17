# Relatório da rodada

- Identidade: missão, projeto, story, papel, rodada e pane (`<workspace>/<pane>`, com o id entre parênteses, [como citar](../SKILL.md#como-citar-um-pane)).
- Execução: alias, harness, modelo, família, esforço e adaptações autorizadas.
- Resultado: devolvida/aprovada/com achados/bloqueada/falhou, conforme o papel; na revisão, informe totais explícitos por severidade (`bloqueante=B, serio=S, menor=M`, inclusive `0/0/0` quando aprovada sem achados) e, se devolvida, a causa separada (`codigo`, `ci`, `rebase`, `evidencia_insuficiente`, `escopo`, `spec`, `outro`).
- Entrega: URL completa da MR ou PR e sua forma `<projeto>!<iid>`/`<repo>#<n>`, com link, como `[argocd-apps!650](url)` ([como citar](../SKILL.md#como-citar-uma-mr-ou-pr)), SHA, pipeline, versão testada e links.
- Evidências: testes executados, reproduções, leitura e caminhos persistentes. Quando houver `<pasta da US>/contrato-comportamento.md` ([modelo](contrato-comportamento.md)), informe o caminho, a versão/SHA evidenciada, o resumo por classificação (`sucesso`, `falha`, `nao_alcancou_etapa_alvo`) e controles/regressões incluídos na rodada; nunca reporte `nao_alcancou_etapa_alvo` como sucesso nem misture evidências de outro SHA.
- Decisões: justificativa, origem e autorização; propostas ainda pendentes.
- Pendências da pessoa: id `P<n>` devolvido pela Central (ou "pendência não registrada: `<arquivo>`"), tipo (dúvida, autorização, decisão), resumo, arquivo e se foi respondida.
- Achados/bloqueios: severidade, causa, recorrências e discussão correspondente.
- Recursos: processos pendentes, worktree e arquivos a preservar/limpar.
- Próximo passo concreto.
