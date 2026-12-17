# Relatório de Medição — Piloto de Revisão Antecipada

## Resumo geral

- US/ciclos medidos: **3** (3 US distintas; 3 com rodadas; 2 completos, 1 incompletos)
- Rodadas de código distintas: **52** (mediana: **17**)
- Devoluções: **49** (código: 49; retries de CI ignorados: 0)
- Classes recorrentes por PR: **desconhecido (0/3 cobertos)** · Regressões: **desconhecido (0/3 cobertos)**
- Defeitos relevantes após aprovação: **desconhecido (0/3 cobertos)**
- Mediana de tempo decorrido (ciclos completos): **desconhecido** · Mediana de caminho crítico (união): **6h38m14s (23894s)**

## Detalhe por US e ciclo

| Onda | US | Ciclo | Complexidade | Fluxo | Completo | Rodadas código | Devoluções | Classes rec. | Regressões | Defeitos pós-aprov. | Análise antecipada | Papéis |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 435 | `orq/143` | 1 | alta | direto | sim | 21 | 20 | desconhecido | desconhecido | desconhecido | desconhecido | executor=claude-fable-5-2, revisor=gpt-6.3-astra |
| 436 | `orq/144` | 1 | alta | direto | sim | 17 | 16 | desconhecido | desconhecido | desconhecido | desconhecido | executor=claude-fable-5-2, revisor=gpt-6.3-astra |
| 436 | `orq/145` | 1 | alta | direto | não | 14 | 13 | desconhecido | desconhecido | desconhecido | desconhecido | executor=claude-fable-5-2, revisor=gpt-6.3-astra, gemini-4-neon-high |

## Tempos separados por US e ciclo

| US | Ciclo | Tempo decorrido | Caminho crítico (união) | Planejamento | Execução | Revisão | CI | Espera humana | Pós-resposta | Cota | Lacunas |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `orq/143` | 1 | desconhecido | 3h40m29s (13229s) | desconhecido | 2h48m24s (10104s) | 52m05s (3125s) | desconhecido | desconhecido | desconhecido | desconhecido | recorrencia_sem_cobertura, tempo_decorrido_desconhecido, planejamento_desconhecido, ci_desconhecido, espera_humana_desconhecida, cota_desconhecida, defeitos_pos_aprovacao_desconhecidos |
| `orq/144` | 1 | desconhecido | 9h36m00s (34560s) | desconhecido | 5h32m09s (19929s) | 1h06m59s (4019s) | desconhecido | 2h54m00s (10440s) | 3m01s (181s) | desconhecido | recorrencia_sem_cobertura, tempo_decorrido_desconhecido, planejamento_desconhecido, ci_desconhecido, cota_desconhecida, defeitos_pos_aprovacao_desconhecidos |
| `orq/145` | 1 | desconhecido | 23h11m31s (83491s) | desconhecido | 12h13m31s (44011s) | 2h20m37s (8437s) | desconhecido | 7h17m17s (26237s) | 1h20m38s (4838s) | desconhecido | ciclo_incompleto, recorrencia_sem_cobertura, tempo_decorrido_desconhecido, planejamento_desconhecido, ci_desconhecido, cota_desconhecida, defeitos_pos_aprovacao_desconhecidos |

## Comparação por complexidade e fluxo

| Complexidade | Fluxo | US medidas / cadastradas | Completos / Incompletos | Mediana rodadas | Min–Max | Devoluções | Classes rec. | Regressões | Defeitos pós-aprov. | Limites dos dados |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| alta | direto | 3 / 3 | 2 / 1 | 17 | 14–21 | 49 | desconhecido (0/3 cobertos) | desconhecido (0/3 cobertos) | desconhecido (0/3 verificados) | amostra pequena (3 de 5 US distintas medidas); 1 ciclo(s) incompleto(s); 3/3 ciclo(s) sem cobertura de recorrência; 3/3 US medida(s) sem verificação pós-aprovação |

## Avaliação da hipótese do piloto

- **Hipótese:** Mediana de até 4 rodadas de código em US de alta complexidade no fluxo antecipado, sem aumento de defeitos relevantes após aprovação.
- **Status:** `em_aberto`
- **Denominadores (alta complexidade):** piloto `0/5` US distintas medidas (`0` cadastradas, `0` com pós-aprovação verificada); base `3` US medidas (`0` com pós-aprovação verificada)
- **Parecer:** Resultados futuros do piloto em aberto: nenhuma US de alta complexidade no fluxo antecipado foi registrada ainda.
- **Política de revisão:** A meta de até 4 rodadas é exclusivamente uma hipótese de avaliação do piloto; não impõe teto nem limite de rodadas à revisão independente.
