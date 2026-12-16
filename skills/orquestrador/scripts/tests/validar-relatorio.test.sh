#!/bin/bash
# Testes de scripts/validar-relatorio.py (US #145).

set -euo pipefail

AQUI=$(cd "${BASH_SOURCE[0]%/*}" && pwd)
SCRIPT="$AQUI/../validar-relatorio.py"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

falhas=0
check() {
  local nome="$1" esp_rc="$2" esp_motivo="$3"
  shift 3
  local out rc=0
  out=$(python3 "$SCRIPT" "$@" 2>&1) || rc=$?
  local mot
  mot=$(jq -r '.motivo // ""' <<<"$out" 2>/dev/null || echo "")
  if [ "$rc" -eq "$esp_rc" ] && [ "$mot" = "$esp_motivo" ]; then
    echo "ok   $nome"
  else
    echo "FAIL $nome (rc=$rc esp=$esp_rc mot=$mot esp=$esp_motivo out=$out)"
    falhas=$((falhas + 1))
  fi
}

# 1. Ausente
check "relatório ausente" 1 ausente --arquivo "$TMP/nao-existe.md" --rodada 6 --sha 0bc4805

# 2. Vazio
: >"$TMP/vazio.md"
check "relatório vazio" 1 vazio --arquivo "$TMP/vazio.md" --rodada 6 --sha 0bc4805

# 3. Antigo (mtime anterior ao início da rodada)
cat >"$TMP/antigo.md" <<'EOF'
# Relatório R6
Rodada: 6
SHA: 0bc48059b5d9948237395c59d04a0d2dab65871c
Evidências: testes passaram
EOF
touch -d "2026-12-10 00:00:00 UTC" "$TMP/antigo.md"
check "relatório antigo" 1 antigo --arquivo "$TMP/antigo.md" --rodada 6 --sha 0bc4805 --inicio-epoch 1797200000

# 4. Incompleto
cat >"$TMP/incompleto.md" <<'EOF'
# Relatório R6
Rodada: 6
SHA: 0bc4805
Status: em andamento
EOF
check "relatório incompleto" 1 incompleto --arquivo "$TMP/incompleto.md" --rodada 6 --sha 0bc4805

# 5. Rodada divergente
cat >"$TMP/rodada_errada.md" <<'EOF'
# Relatório R5
Rodada: 5
SHA: 0bc48059b5d9948237395c59d04a0d2dab65871c
Evidências: testes passaram
EOF
check "rodada divergente" 1 rodada_divergente --arquivo "$TMP/rodada_errada.md" --rodada 6 --sha 0bc4805

# 6. SHA divergente
cat >"$TMP/sha_errado.md" <<'EOF'
# Relatório R6
Rodada: 6
SHA: deadbeef1234567890
Evidências: testes passaram
EOF
check "SHA divergente" 1 sha_divergente --arquivo "$TMP/sha_errado.md" --rodada 6 --sha 0bc4805

# 7. Válido (prefixo casa com SHA completo)
cat >"$TMP/valido.md" <<'EOF'
# Relatório R6
Rodada: 6
SHA: 0bc48059b5d9948237395c59d04a0d2dab65871c
Evidências: go test -race ./... verde
EOF
check "relatório válido com prefixo SHA" 0 ok --arquivo "$TMP/valido.md" --rodada 6 --sha 0bc4805

# 8. S1 regressão: frase 'Base da rodada R9: f85b180' NÃO pode validar R9/f85b180!
cat >"$TMP/falso_base.md" <<'EOF'
# Entrega R2
SHA: aaaaaaa
Base da rodada R9: f85b180
Evidências: ok
EOF
check "S1: base/histórico não libera R9/f85b180" 1 rodada_divergente --arquivo "$TMP/falso_base.md" --rodada 9 --sha f85b180

# 9. S1 regressão: relatório real no formato tabela + menção narrativa de 'em andamento' DEVE passar!
cat >"$TMP/real_r1.md" <<'EOF'
# Relatório de Implementação — R1 — US orq #145
- **Rodada:** 1 (R1)

## PRs Draft e SHAs
| Repositório | PR Draft | Branch | SHA Head |
| --- | --- | --- | --- |
| `BasisTI/orq` | orq#78 | feat/TG-145 | `f85b1800678e67f7b5e1429b150caf96786d0059` |

## Evidências
- Validador rejeita marcadores como `em andamento` no campo de status.
- Todos os testes passaram.
EOF
check "S1: relatório real R1 com tabela e narrativa 'em andamento' é aceito" 0 ok --arquivo "$TMP/real_r1.md" --rodada 1 --sha f85b1800678e67f7b5e1429b150caf96786d0059

# 10. S1 R3 regressão: 'Testes: aguardando testes' DEVE ser rejeitado como incompleto!
cat >"$TMP/aguardando.md" <<'EOF'
# Entrega R2
SHA: dd3bb69
Testes: aguardando testes
EOF
check "S1 R3: Testes aguardando testes é rejeitado" 1 incompleto --arquivo "$TMP/aguardando.md" --rodada 2 --sha dd3bb69

# 11. S1 R3 regressão: seção '## Testes' vazia DEVE ser rejeitada como incompleto!
cat >"$TMP/secao_vazia.md" <<'EOF'
# Entrega R2
SHA: dd3bb69
## Testes
EOF
check "S1 R3: seção ## Testes vazia é rejeitada" 1 incompleto --arquivo "$TMP/secao_vazia.md" --rodada 2 --sha dd3bb69

# 12. S1 R3 regressão: coluna Base da tabela NÃO pode casar como SHA Head!
cat >"$TMP/tabela_base.md" <<'EOF'
# Entrega R2
| PR | SHA Head | Base |
| --- | --- | --- |
| orq#78 | aaaaaaa | dd3bb69 |
## Testes
- go test -race ./... passou
EOF
check "S1 R3: coluna Base da tabela não libera SHA Head" 1 sha_divergente --arquivo "$TMP/tabela_base.md" --rodada 2 --sha dd3bb69

# 13. S1 R3: seção ## Testes com subseção ### repo preenchida é aceita
cat >"$TMP/subsecao_ok.md" <<'EOF'
# Entrega R3
SHA: 8ae06ff
## Testes e evidências
### BasisTI/orq
- go test -race ./... aprovado
EOF
check "S1 R3: seção ## Testes com subseção ### preenchida é aceita" 0 ok --arquivo "$TMP/subsecao_ok.md" --rodada 3 --sha 8ae06ff

# 14. S1 R4 (trocado): tabela com orq#78 = aaaaaaa e skills#101 = f85b180 NÃO libera orq#78 para f85b180!
cat >"$TMP/trocado.md" <<'EOF'
# Relatório R3
- Rodada: 3

| Repositório | PR | SHA Head |
| --- | --- | --- |
| BasisTI/orq | orq#78 | aaaaaaa |
| BasisTI/skills | skills#101 | f85b180 |

## Testes
- go test -race ./...: PASS
EOF
check "S1 R4: SHA de skills#101 na tabela não libera orq#78 (--pr)" 1 sha_divergente --arquivo "$TMP/trocado.md" --rodada 3 --sha f85b180 --pr orq#78
check "S1 R4: SHA de skills#101 na tabela não libera --repo orq" 1 sha_divergente --arquivo "$TMP/trocado.md" --rodada 3 --sha f85b180 --repo orq
check "S1 R4: SHA de skills#101 na tabela libera --pr skills#101" 0 ok --arquivo "$TMP/trocado.md" --rodada 3 --sha f85b180 --pr skills#101

# 15. S1 R4 (parcial): seção ## Testes apenas com 'Testes ainda em andamento.' DEVE ser rejeitada!
cat >"$TMP/parcial.md" <<'EOF'
# Relatório R3
Rodada: 3
SHA: 8ae06ff

## Testes
Testes ainda em andamento.
EOF
check "S1 R4: seção ## Testes apenas 'Testes ainda em andamento.' é rejeitada" 1 incompleto --arquivo "$TMP/parcial.md" --rodada 3 --sha 8ae06ff

# 16. S1 R4 (regressão inversa): 'Testes: todos passaram, nenhum teste pendente' DEVE ser aceito!
cat >"$TMP/negacao_ok.md" <<'EOF'
# Relatório R3
Rodada: 3
SHA: 8ae06ff
Testes: todos passaram, nenhum teste pendente
EOF
check "S1 R4: 'Testes: todos passaram, nenhum teste pendente' é aceito" 0 ok --arquivo "$TMP/negacao_ok.md" --rodada 3 --sha 8ae06ff

# 17. S1 R5 (prefixo): orq#760 na tabela NÃO casa --pr orq#76!
cat >"$TMP/prefixo.md" <<'EOF'
# Entrega R1
| PR | SHA Head |
| --- | --- |
| orq#760 | f85b180 |
Resultado: OK
EOF
check "S1 R5: orq#760 na tabela não libera --pr orq#76 (sem prefixo)" 1 sha_ausente --arquivo "$TMP/prefixo.md" --rodada 1 --sha f85b180 --pr https://github.com/BasisTI/orq/pull/76
check "S1 R5: orq#760 na tabela libera --pr orq#760" 0 ok --arquivo "$TMP/prefixo.md" --rodada 1 --sha f85b180 --pr https://github.com/BasisTI/orq/pull/760

# 18. S1 R6 (repo): organização diferente Outro/orq/pull/76 NÃO casa BasisTI/orq/pull/76!
cat >"$TMP/outra_org.md" <<'EOF'
# Entrega R1
| PR | SHA Head | Versão |
| --- | --- | --- |
| https://github.com/Outro/orq/pull/76 | f85b180 | 3 |
Resultado: OK
EOF
check "S1 R6: Outro/orq/pull/76 não libera BasisTI/orq/pull/76" 1 sha_ausente --arquivo "$TMP/outra_org.md" --rodada 1 --sha f85b180 --pr https://github.com/BasisTI/orq/pull/76
check "S1 R6: Outro/orq/pull/76 libera com mesma organização e extrai versao_encontrada" 0 ok --arquivo "$TMP/outra_org.md" --rodada 1 --sha f85b180 --pr https://github.com/Outro/orq/pull/76

# 19. S1 R6 (texto): relatório textual com PR: skills#76 + SHA: f85b180 NÃO libera BasisTI/orq/pull/76!
cat >"$TMP/texto_outra_pr.md" <<'EOF'
# Entrega R1
PR: skills#76
SHA: f85b180
Resultado: OK
EOF
check "S1 R6: relatório textual de skills#76 não libera BasisTI/orq/pull/76" 1 pr_divergente --arquivo "$TMP/texto_outra_pr.md" --rodada 1 --sha f85b180 --pr https://github.com/BasisTI/orq/pull/76

# 20. S1 R7 (relreal): tabela de operações com "32 hex" NÃO contamina versao_encontrada com 32!
cat >"$TMP/prose_32hex.md" <<'EOF'
# Relatório R6

| Repositório | PR | SHA Head |
| --- | --- | --- |
| BasisTI/orq | https://github.com/BasisTI/orq/pull/78 | `40ca1dc529a9754dfcd083615e26c8164c2c1793` |

## Contrato de operações
| Operação | Identidade obrigatória |
| --- | --- |
| `AtualizarRetomada` | `token_envio` (32 hex), `versao_entrega` |

Evidências: todos os testes passaram.
EOF
out_32=$(python3 "$SCRIPT" --arquivo "$TMP/prose_32hex.md" --rodada 6 --pr https://github.com/BasisTI/orq/pull/78 --sha 40ca1dc529a9754dfcd083615e26c8164c2c1793)
if [ "$(jq -r '.valido' <<<"$out_32")" = "true" ] && [ "$(jq -r '.versao_encontrada // "ausente"' <<<"$out_32")" = "ausente" ]; then
  echo "ok   S1 R7: tabela de operações com '32 hex' não contamina versao_encontrada"
else
  echo "FAIL S1 R7 (prose_32hex): $out_32"
  falhas=$((falhas + 1))
fi

# 21. S1 R7 (multiplas): duas linhas para a mesma PR pareiam (SHA, Versão) por linha!
cat >"$TMP/multiplas.md" <<'EOF'
# Entrega R1
| PR | SHA Head | Versão |
| --- | --- | --- |
| https://github.com/BasisTI/orq/pull/78 | aaaaaaa1111111 | 1 |
| https://github.com/BasisTI/orq/pull/78 | bbbbbbb2222222 | 2 |
Resultado: OK
EOF
out_m2=$(python3 "$SCRIPT" --arquivo "$TMP/multiplas.md" --rodada 1 --pr https://github.com/BasisTI/orq/pull/78 --sha bbbbbbb2222222)
if [ "$(jq -r '.valido' <<<"$out_m2")" = "true" ] && [ "$(jq -r '.versao_encontrada // 0' <<<"$out_m2")" = "2" ]; then
  echo "ok   S1 R7: múltiplas linhas da mesma PR pareiam SHA bbbbbbb2222222 -> versao 2"
else
  echo "FAIL S1 R7 (multiplas): $out_m2"
  falhas=$((falhas + 1))
fi

# 22. S1 R7 (campos): múltiplos blocos textuais PR:/SHA: não misturam SHA de skills em orq!
cat >"$TMP/campos.md" <<'EOF'
# Entrega R1
PR: https://github.com/BasisTI/orq/pull/78
SHA: aaaaaaa1111111
PR: https://github.com/BasisTI/skills/pull/101
SHA: bbbbbbb2222222
Resultado: OK
EOF
check "S1 R7: blocos textuais PR:/SHA: não atribuem SHA de skills a orq" 1 sha_divergente --arquivo "$TMP/campos.md" --rodada 1 --sha bbbbbbb2222222 --pr https://github.com/BasisTI/orq/pull/78
check "S1 R7: blocos textuais PR:/SHA: aceitam SHA do próprio bloco orq" 0 ok --arquivo "$TMP/campos.md" --rodada 1 --sha aaaaaaa1111111 --pr https://github.com/BasisTI/orq/pull/78

# 23. S1 R7 (forja): host diferente (GitLab vs GitHub) não casa!
cat >"$TMP/forja.md" <<'EOF'
# Entrega R1
| PR | SHA Head | Versão |
| --- | --- | --- |
| https://gitlab.exemplo/BasisTI/orq/-/merge_requests/78 | aaaaaaa1111111 | 1 |
Resultado: OK
EOF
check "S1 R7: MR GitLab não libera PR GitHub de mesma org/repo/num" 1 sha_ausente --arquivo "$TMP/forja.md" --rodada 1 --sha aaaaaaa1111111 --pr https://github.com/BasisTI/orq/pull/78

# 24. S1 R8: mesmo (PR, SHA) com versões conflitantes (1 e 3) rejeitado como versao_ambigua em AMBAS as ordens!
cat >"$TMP/ambigua_13.md" <<'EOF'
# Entrega R1
| PR | SHA Head | Versão |
| --- | --- | --- |
| https://github.com/BasisTI/orq/pull/76 | f85b180 | 1 |
| https://github.com/BasisTI/orq/pull/76 | f85b180 | 3 |
Resultado: OK
EOF
cat >"$TMP/ambigua_31.md" <<'EOF'
# Entrega R1
| PR | SHA Head | Versão |
| --- | --- | --- |
| https://github.com/BasisTI/orq/pull/76 | f85b180 | 3 |
| https://github.com/BasisTI/orq/pull/76 | f85b180 | 1 |
Resultado: OK
EOF
check "S1 R8: (PR, SHA) com v1 e v3 é rejeitado como versao_ambigua (ordem 1,3)" 1 versao_ambigua --arquivo "$TMP/ambigua_13.md" --rodada 1 --sha f85b180 --pr https://github.com/BasisTI/orq/pull/76
check "S1 R8: (PR, SHA) com v3 e v1 é rejeitado como versao_ambigua (ordem 3,1)" 1 versao_ambigua --arquivo "$TMP/ambigua_31.md" --rodada 1 --sha f85b180 --pr https://github.com/BasisTI/orq/pull/76

# 25. S1 R8: versão explícita inválida (v0) é rejeitada como versao_invalida (nunca vira v1)!
cat >"$TMP/v0.md" <<'EOF'
# Entrega R1
| PR | SHA Head | Versão |
| --- | --- | --- |
| https://github.com/BasisTI/orq/pull/76 | f85b180 | v0 |
Resultado: OK
EOF
check "S1 R8: versão explícita inválida v0 é rejeitada como versao_invalida" 1 versao_invalida --arquivo "$TMP/v0.md" --rodada 1 --sha f85b180 --pr https://github.com/BasisTI/orq/pull/76

# 26. S1 R9: bloco textual único com dois campos Versão conflitantes (1/3 e 3/1) rejeitado como versao_ambigua!
cat >"$TMP/texto_amb_13.md" <<'EOF'
# Entrega R1
PR: https://github.com/BasisTI/orq/pull/76
SHA: f85b180
Versão: 1
Versão: 3
Resultado: OK
EOF
cat >"$TMP/texto_amb_31.md" <<'EOF'
# Entrega R1
PR: https://github.com/BasisTI/orq/pull/76
SHA: f85b180
Versão: 3
Versão: 1
Resultado: OK
EOF
check "S1 R9: bloco textual com Versão 1 e 3 é rejeitado como versao_ambigua (ordem 1/3)" 1 versao_ambigua --arquivo "$TMP/texto_amb_13.md" --rodada 1 --sha f85b180 --pr https://github.com/BasisTI/orq/pull/76
check "S1 R9: bloco textual com Versão 3 e 1 é rejeitado como versao_ambigua (ordem 3/1)" 1 versao_ambigua --arquivo "$TMP/texto_amb_31.md" --rodada 1 --sha f85b180 --pr https://github.com/BasisTI/orq/pull/76

# 27. S1 R10: colunas equivalentes conflitantes (Versão | Version com 1/3 e 3/1) rejeitadas como versao_ambigua!
cat >"$TMP/cols_13.md" <<'EOF'
# Entrega R1
| PR | SHA Head | Versão | Version |
| --- | --- | --- | --- |
| https://github.com/BasisTI/orq/pull/76 | f85b180 | 1 | 3 |
Resultado: OK
EOF
cat >"$TMP/cols_31.md" <<'EOF'
# Entrega R1
| PR | SHA Head | Versão | Version |
| --- | --- | --- | --- |
| https://github.com/BasisTI/orq/pull/76 | f85b180 | 3 | 1 |
Resultado: OK
EOF
check "S1 R10: colunas equivalentes Versão=1 e Version=3 rejeitadas como versao_ambigua" 1 versao_ambigua --arquivo "$TMP/cols_13.md" --rodada 1 --sha f85b180 --pr https://github.com/BasisTI/orq/pull/76
check "S1 R10: colunas equivalentes Versão=3 e Version=1 rejeitadas como versao_ambigua" 1 versao_ambigua --arquivo "$TMP/cols_31.md" --rodada 1 --sha f85b180 --pr https://github.com/BasisTI/orq/pull/76

# 28. S1 R11: cabeçalhos conflitantes de PR (PR | Pull Request) e SHA (SHA Head | SHA Head) nas duas ordens
cat >"$TMP/s1_r11_pr_1.md" <<'EOF'
# Relatório R1
Rodada: 1

| PR | Pull Request | SHA Head | Versão |
|---|---|---|---|
| orq#76 | skills#76 | f85b180 | 3 |

## Evidências
- ok
EOF
check "S1 R11: PR=orq#76 e Pull Request=skills#76 rejeitado como pr_ambigua" 1 pr_ambigua \
  --arquivo "$TMP/s1_r11_pr_1.md" --rodada 1 --pr https://github.com/BasisTI/orq/pull/76 --sha f85b180

cat >"$TMP/s1_r11_pr_2.md" <<'EOF'
# Relatório R1
Rodada: 1

| PR | Pull Request | SHA Head | Versão |
|---|---|---|---|
| skills#76 | orq#76 | f85b180 | 3 |

## Evidências
- ok
EOF
check "S1 R11: PR=skills#76 e Pull Request=orq#76 rejeitado como pr_ambigua" 1 pr_ambigua \
  --arquivo "$TMP/s1_r11_pr_2.md" --rodada 1 --pr https://github.com/BasisTI/orq/pull/76 --sha f85b180

cat >"$TMP/s1_r11_sha_1.md" <<'EOF'
# Relatório R1
Rodada: 1

| PR | SHA Head | SHA Head | Versão |
|---|---|---|---|
| orq#76 | f85b180 | aabbccd | 3 |

## Evidências
- ok
EOF
check "S1 R11: duas colunas SHA Head conflitantes (f85b180 | aabbccd) rejeitado como sha_ambiguo" 1 sha_ambiguo \
  --arquivo "$TMP/s1_r11_sha_1.md" --rodada 1 --pr https://github.com/BasisTI/orq/pull/76 --sha f85b180

cat >"$TMP/s1_r11_sha_2.md" <<'EOF'
# Relatório R1
Rodada: 1

| PR | SHA Head | SHA Head | Versão |
|---|---|---|---|
| orq#76 | aabbccd | f85b180 | 3 |

## Evidências
- ok
EOF
check "S1 R11: duas colunas SHA Head conflitantes (aabbccd | f85b180) rejeitado como sha_ambiguo" 1 sha_ambiguo \
  --arquivo "$TMP/s1_r11_sha_2.md" --rodada 1 --pr https://github.com/BasisTI/orq/pull/76 --sha f85b180

cat >"$TMP/s1_r11_ok.md" <<'EOF'
# Relatório R1
Rodada: 1

| PR | Pull Request | SHA Head | Versão |
|---|---|---|---|
| https://github.com/BasisTI/orq/pull/76 | https://github.com/basisti/orq/pull/76 | f85b180 | 3 |

## Evidências
- ok
EOF
check "S1 R11: PR e Pull Request coincidentes com caixa distinta (BasisTI/basisti) aceito" 0 ok \
  --arquivo "$TMP/s1_r11_ok.md" --rodada 1 --pr https://github.com/BasisTI/orq/pull/76 --sha f85b180

# 29. S1 R12: número abreviado (#77 ou 77) numa coluna equivalente de PR é identidade comparável,
# nas duas ordens; o mesmo número (#76) é coerente.
for par in "orq#76 | #77" "#77 | orq#76" "orq#76 | 77" "77 | orq#76"; do
  printf '# Relatório R1\nRodada: 1\n\n| PR | Pull Request | SHA Head | Versão |\n|---|---|---|---|\n| %s | f85b180 | 3 |\n\n## Evidências\n- ok\n' "$par" >"$TMP/s1_r12_num.md"
  check "S1 R12: colunas de PR \"$par\" rejeitadas como pr_ambigua" 1 pr_ambigua \
    --arquivo "$TMP/s1_r12_num.md" --rodada 1 --pr https://github.com/BasisTI/orq/pull/76 --sha f85b180
done
printf '# Relatório R1\nRodada: 1\n\n| PR | Pull Request | SHA Head | Versão |\n|---|---|---|---|\n| orq#76 | #76 | f85b180 | 3 |\n\n## Evidências\n- ok\n' >"$TMP/s1_r12_num_ok.md"
check "S1 R12: orq#76 e #76 coerentes aceitos" 0 ok \
  --arquivo "$TMP/s1_r12_num_ok.md" --rodada 1 --pr https://github.com/BasisTI/orq/pull/76 --sha f85b180

# 30. S1 R12: dois SHAs incompatíveis no mesmo bloco textual da PR (em linhas "SHA:" diferentes ou na
# mesma linha), nas duas ordens, e SHA sem versão que contradiz a tabela da mesma PR: sha_ambiguo.
for shas in "f85b180 aabbccd" "aabbccd f85b180"; do
  set -- $shas
  printf '# Entrega R1\nRodada: 1\nPR: https://github.com/BasisTI/orq/pull/76\nSHA: %s\nSHA: %s\nVersão: 3\nResultado: OK\n' "$1" "$2" >"$TMP/s1_r12_bloco.md"
  check "S1 R12: bloco textual com SHA $1 e $2 rejeitado como sha_ambiguo" 1 sha_ambiguo \
    --arquivo "$TMP/s1_r12_bloco.md" --rodada 1 --pr https://github.com/BasisTI/orq/pull/76 --sha f85b180
done
printf '# Entrega R1\nRodada: 1\nPR: https://github.com/BasisTI/orq/pull/76\nSHA: f85b180 aabbccd\nVersão: 3\nResultado: OK\n' >"$TMP/s1_r12_linha.md"
check "S1 R12: dois SHAs na mesma linha SHA: rejeitados como sha_ambiguo" 1 sha_ambiguo \
  --arquivo "$TMP/s1_r12_linha.md" --rodada 1 --pr https://github.com/BasisTI/orq/pull/76 --sha f85b180
printf '# Entrega R1\nRodada: 1\n| PR | SHA Head | Versão |\n|---|---|---|\n| orq#76 | f85b180 | 3 |\nPR: https://github.com/BasisTI/orq/pull/76\nSHA: aabbccd\nResultado: OK\n' >"$TMP/s1_r12_cruzado.md"
check "S1 R12: SHA textual sem versão que contradiz a tabela da mesma PR rejeitado" 1 sha_ambiguo \
  --arquivo "$TMP/s1_r12_cruzado.md" --rodada 1 --pr https://github.com/BasisTI/orq/pull/76 --sha f85b180
printf '# Entrega R1\nRodada: 1\nPR: https://github.com/BasisTI/orq/pull/76\nSHA: f85b180\nVersão: 3\nResultado: OK\n' >"$TMP/s1_r12_bloco_ok.md"
check "S1 R12: controle — bloco textual com um SHA aceito" 0 ok \
  --arquivo "$TMP/s1_r12_bloco_ok.md" --rodada 1 --pr https://github.com/BasisTI/orq/pull/76 --sha f85b180
check "S1/O10 R12: --pr com porta padrão :443 casa a mesma PR" 0 ok \
  --arquivo "$TMP/s1_r12_bloco_ok.md" --rodada 1 --pr https://github.com:443/BasisTI/orq/pull/76 --sha f85b180

# A mesma PR e versão precisam ser coerentes em todo o documento.
for ordem in "f85b180 aabbccd" "aabbccd f85b180"; do
  read -r a b <<<"$ordem"
  for formato in linhas blocos misto texto; do
    {
      echo "# Entrega R1"
      case "$formato" in
        linhas|misto) printf '| PR | SHA | Versão |\n|---|---|---|\n| orq#76 | %s | 3 |\n' "$a" ;;
        blocos|texto) printf 'PR: orq#76\nSHA: %s\nVersão: 3\n' "$a" ;;
      esac
      case "$formato" in
        linhas) printf '| https://github.com.:443/BasisTI/orq/pull/76 | %s | 3 |\n' "$b" ;;
        blocos|misto) printf 'PR: orq#76\nVersão: 3\nSHA: %s\n' "$b" ;;
        texto) printf 'SHA: %s\n' "$b" ;;
      esac
      echo "Resultado: OK"
    } >"$TMP/doc.md"
    check "S1 R13 $formato $ordem" 1 sha_ambiguo --arquivo "$TMP/doc.md" --pr https://github.com/BasisTI/orq/pull/76 --sha f85b180
    check "S1 R13 sem filtro $formato $ordem" 1 sha_ambiguo --arquivo "$TMP/doc.md" --sha f85b180
    check "S1 R13 com repo $formato $ordem" 1 sha_ambiguo --arquivo "$TMP/doc.md" --repo orq --sha f85b180
  done
done
printf '# Entrega R1\n| PR | SHA | Versão |\n|---|---|---|\n| orq#76 | f85b180 | 3 |\n| orq#76 | f85b1801 | 3 |\n| skills#76 | aabbccd | 3 |\n| orq#76 | aabbccd | 2 |\nResultado: OK\n' >"$TMP/doc.md"
check "S1 R13 duplicata compatível, outra PR e outra versão" 0 ok --arquivo "$TMP/doc.md" --pr orq#76 --sha f85b180

printf 'PR: skills#76\nVersão: 3\nSHA: aabbccd\n' >>"$TMP/doc.md"
check "S1 R13 tabela alvo e bloco de outra PR" 0 ok --arquivo "$TMP/doc.md" --pr orq#76 --sha f85b180

# S1 R14. A grafia da referência e a posição no documento não mudam o vínculo.
github=https://github.com/BasisTI/orq/pull/76
gitlab=https://gitlab.basis.com.br/basis/orq/-/merge_requests/76
doc="$TMP/r14.md"
tabela() {
  printf '| PR/MR | SHA Head | Versão |\n|---|---|---|\n| %s | %s | 3 |\n' "$1" "$2"
}
bloco() {
  printf '+ **MR:** %s\n- **SHA:** %s\n- **Versão:** 3\n' "$1" "$2"
}
for curta in 'BasisTI/orq#76' 'orq #76' '**BASISTI / orq**  #  076' 'orq!76' '`basis/orq ! 76`'; do
  alvo=$github
  [[ $curta == *'!'* ]] && alvo=$gitlab
  for ordem in ab ba; do
    a=("$alvo" f85b180); b=("$curta" aabbccd)
    if [[ $ordem == ba ]]; then a=("$curta" aabbccd); b=("$alvo" f85b180); fi
    for formato in linhas blocos tabela-texto texto-tabela; do
      {
        echo '# Entrega R1'
        case "$formato" in
          linhas) tabela "${a[@]}"; printf '| %s | %s | 3 |\n' "${b[@]}" ;;
          blocos) bloco "${a[@]}"; bloco 'skills#101' 7c2806f; bloco "${b[@]}" ;;
          tabela-texto) tabela "${a[@]}"; bloco "${b[@]}" ;;
          texto-tabela) bloco "${a[@]}"; tabela "${b[@]}" ;;
        esac
        echo 'Resultado: OK'
      } >"$doc"
      check "S1 R14 $formato $ordem $curta" 1 sha_ambiguo --arquivo "$doc" --pr "$alvo" --sha f85b180
    done
  done
done

entrega() {
  printf '# Entrega R1\n%s\nResultado: OK\n' "$1" >"$doc"
}
entrega "$(tabela 'skills#101' 7c2806f)"
check 'S1 R14 alvo qualificado filtra outra PR' 1 sha_ausente --arquivo "$doc" --pr BasisTI/orq#76 --sha 7c2806f
for alvo in '' '???' 'org/repo#0' 'orq#76 e skills#101' "$github"abc; do
  check "S1 R14 alvo inválido [$alvo]" 2 pr_esperada_invalida --arquivo "$doc" --pr "$alvo" --sha 7c2806f
done
for ref in '???' 'orq#76 / skills#101' "[skills#101]($github)"; do
  entrega "$(tabela "$ref" f85b180)"
  check "S1 R14 célula ambígua $ref" 1 pr_ambigua --arquivo "$doc" --pr "$github" --sha f85b180
done
entrega $'PR: skills#101\nSHA: 7c2806f\nPR: ???\nSHA: f85b180'
check 'S1 R14 bloco inválido não herda PR' 1 pr_ambigua --arquivo "$doc" --pr skills#101 --sha 7c2806f
for linha in "$github | BasisTI/skills#101" "BasisTI/skills#101 | $github"; do
  entrega "$(printf '| PR | Pull Request | SHA |\n|---|---|---|\n| %s | f85b180 |' "$linha")"
  check 'S1 R14 colunas divergentes com organização' 1 pr_ambigua --arquivo "$doc" --pr "$github" --sha f85b180
done
entrega $'PR: https://github.com/BasisTI/orq/pull/76\nVersão: 3\nSHA: f85b180\nPR: skills#101\nSHA: 7c2806f\nPR: BasisTI/orq#76\nVersão: 3\nSHA: aabbccd'
for filtro in '--pr BasisTI/orq#76' '--repo orq' ''; do
  read -r -a args <<<"$filtro"
  check "S1 R14 blocos independentes $filtro" 1 sha_ambiguo --arquivo "$doc" "${args[@]}" --sha f85b180
done
entrega $'| Repo | MR | SHA | Versão |\n|---|---|---|---|\n| grupo/sub/orq | ! 76 | f85b180 | 3 |\n| outro/sub/orq | !76 | aabbccd | 3 |'
check 'S1 R14 subgrupos e número separado' 0 ok --arquivo "$doc" --pr 'grupo/sub/orq !76' --sha f85b180
check 'S1 R14 duas organizações com alvo incompleto' 1 pr_ambigua --arquivo "$doc" --pr 'orq!76' --sha f85b180
entrega $'| PR | SHA | Versão |\n|---|---|---|\n| BasisTI/orq#76 | f85b180 | 3 |\n| Outro/orq#76 | aabbccd | 3 |\n| BasisTI/orq#77 | aabbccd | 3 |\n| BasisTI/orq#76 | aabbccd | 2 |\nPR: [orq #76](https://github.com/BasisTI/orq/pull/76)\nSHA: f85b1801\nVersão: 3\nA PR BasisTI/orq #76 tinha SHA: aabbccd na revisão anterior.\nEm prosa, MR: orq!76 e SHA: aabbccd.'
check 'S1 R14 outra organização, PR, versão e prosa' 0 ok --arquivo "$doc" --pr "$github" --sha f85b180
check 'S1 R14 filtro por organização distinta' 0 ok --arquivo "$doc" --pr 'Outro/orq # 76' --sha aabbccd
entrega $'PR: BasisTI/orq#76\nVersão: 1\nSHA: aabbccd\nVersão: 3\nSHA: f85b180'
check 'S1 R14 versões explícitas com SHAs próprios no texto' 0 ok --arquivo "$doc" --pr "$github" --sha f85b180
entrega $'MR: basis/orq!76\nSHA: f85b180\nVersão: 3\nMR: outro/orq!76\nSHA: aabbccd\nVersão: 3'
check 'S1 R14 MR GitLab com mesma numeração em outro grupo' 0 ok --arquivo "$doc" --pr "$gitlab" --sha f85b180

entrega $'PR | SHA | Versão\n---|---|---\nBasisTI/orq#76 | f85b180 | 3\nPR # 076 | aabbccd | 3'
check 'S1 R14 tabela sem barras externas e número com prefixo' 1 sha_ambiguo --arquivo "$doc" --pr "$github" --sha f85b180
entrega $'PR: orq#76\nSHA: f85b180\nVersão: 3\n- _Pull Request_: _BasisTI/orq #76_\n- _Versão_: 3\n- _SHA_: aabbccd'
check 'S1 R14 campos em itálico' 1 sha_ambiguo --arquivo "$doc" --pr "$github" --sha f85b180
entrega $'PR: orq#76\nVersão: 3\nSHA: f85b180\nPR: outro__grupo/orq#76\nVersão: 3\nSHA: aabbccd'
check 'S1 R14 sublinhados internos fazem parte do nome' 0 ok --arquivo "$doc" --pr 'outrogrupo/orq#76' --sha f85b180
entrega $'PR: orq#76\nVersão: 3\nSHA: f85b180\nPR: repo#1\nVersão: 1\nSHA: bbbbbbb\n-PR: BasisTI/orq#76\n-SHA: aabbccd\n-Versão: 3'
check 'S1 R14 marcadores sem espaço' 1 sha_ambiguo --arquivo "$doc" --pr "$github" --sha f85b180
entrega "$(tabela 'skills#101' 7c2806f)"
check 'S1 R14 alvo ausente mesmo sem --sha' 1 sha_ausente --arquivo "$doc" --pr "$github"
entrega "$(tabela '' f85b180)"
check 'S1 R14 coluna de PR sem identidade' 1 pr_ambigua --arquivo "$doc" --pr "$github" --sha f85b180
entrega $'PR: orq#76\nVersão: 3\nSHA: f85b180\n| PR | SHA | Versão |\n|---|---|---|\n| [orq #76](https://github.com/BasisTI/orq/pull/76/files) | aabbccd | 3 |'
check 'S1 R14 texto e link de tabela' 1 sha_ambiguo --arquivo "$doc" --pr "$github" --sha f85b180

entrega $'PR: orq#76\nSHA: f85b180\nVersão: 3\nPR: skills#101\nSHA: 7c2806f\n**PR / MR:** BasisTI/orq#76\nVersão: 3\nSHA: aabbccd'
check 'S1 R14 campo combinado encerra a PR anterior' 1 sha_ambiguo --arquivo "$doc" --pr "$github" --sha f85b180
entrega $'| PR | SHA | Versão | Origem |\n|---|---|---|---|\n| orq#76 | f85b180 | 3 | envio |\n| BasisTI/orq#76 | aabbccd | 3 | head |'
check 'S1 R14 dado de outra coluna não inicia uma tabela' 1 sha_ambiguo --arquivo "$doc" --pr "$github" --sha f85b180
entrega $'PR: a__b/orq#76\nSHA: f85b180\nVersão: 3\nPR: ab/orq#76\nSHA: aabbccd\nVersão: 3'
check 'S1 R14 grupo com sublinhados e filtro qualificado' 0 ok --arquivo "$doc" --repo a__b/orq --sha f85b180
entrega $'| PR | SHA | Versão |\n|---|---|---|\n| orq#76 | f85b180 | 3 |\n## Evidências\nO texto cita BasisTI/orq#76, orq #76, MR: orq!76 e SHA: aabbccd.\n| Observação | Exemplo |\n|---|---|\n| PR: orq #76 | SHA: aabbccd |'
check 'S1 R14 menções em prosa e tabela sem coluna de entrega' 0 ok --arquivo "$doc" --pr "$github" --sha f85b180

if [ "$falhas" -gt 0 ]; then
  echo "FALHOU: $falhas caso(s)"
  exit 1
fi
echo "OK: todos os casos de validar-relatorio.py passaram"
