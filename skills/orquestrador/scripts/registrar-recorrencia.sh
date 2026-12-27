#!/bin/bash
# Registra achado de revisão por classe de causa e PR na Central (`orq`) diferenciando
# recorrência técnica (`--natureza tecnica`, padrão) de decisão humana (`--natureza decisao_humana`).
#
# - 1ª ocorrência: `corrigir_caso`
# - 2ª ocorrência: `corrigir_classe_com_matriz` (ampliar contrato-comportamento.md)
# - 3ª ocorrência técnica: `redesenhar_tecnico` (zero pendência humana; redesenho conjunto por PR/ciclo)
# - Persistência pós-redesenho: `escalar_tecnico` (análise independente ou troca autorizada preservando famílias)
# - Persistência pós-intervenção ou sem alternativa: `bloquear_impedimento` (saída limitada terminal)
# - Episódio humano/legado já aberto que prevalece sobre entrada técnica: preserva a decisão/veto
#   sem rotular CLI incompatível nem auditar/reconciliar automaticamente (`episodio_previo_preservado: true`)
# - Decisão humana real: fechamento único da rodada com `--fechar-lote-decisao`, validando destino
#   completo (raiz, projeto, ref, onda aberta, titular e ciclo vigente via `orq snapshot` + vínculos
#   via `orq us recorrencia`) antes de publicar, canonizando slug e conteúdo conforme `IdentidadePR`,
#   preservando opções conclusivas do catálogo em itens vinculados e comprovando importação estruturada.
# - Aprovação de PR no SHA (`--aprovar-pr`) impede reabertura com SHA inalterado (saída 3).
#
# Uso:
#   registrar-recorrencia.sh --us <projeto/ref> --rodada <n> --pr <url> --classe <slug>
#                            --severidade bloqueante|serio|menor --variante <texto>
#                            (--justificativa <texto> | --evidencia <texto>)
#                            [--natureza tecnica|decisao_humana] [--decisao-humana]
#                            [--ciclo <n>] [--sha <sha>] [--modelo <id>] [--esforco <e>]
#                            [--familia <fam>] [--regressao] [--falso-aceite] [--coord <nome>]
#   registrar-recorrencia.sh --fechar-lote-decisao --us <projeto/ref> --ciclo <n> --rodada <n>
#                            --pr <url> --itens-json <arq.json> --pendencias-dir <dir>
#                            [--autor <nome>] [--coord <nome>]
#   registrar-recorrencia.sh --aprovar-pr --us <ref> --rodada <n> --pr <url> --sha <sha>
#                            [--ciclo <n>] [--modelo <id>] [--coord <nome>]
#
# Códigos de saída:
#   0  registrado / lote fechado / pr_aprovada / replay_ignorado
#   3  PR já aprovada no mesmo SHA (reabertura recusada)
#   4  `orq` incompatível com fluxo v16+ (parada orientada para atualização, sem gerar perguntas antigas)
#   2  uso / ambiente / destino incompatível antes da publicação
#   1  erro da Central, conflito de classificação, lote divergente, resposta inválida ou importação incerta

set -euo pipefail

APROVAR_PR=0
FECHAR_LOTE=0
US=""
CICLO=""
RODADA=""
PR_URL=""
CLASSE=""
SEVERIDADE=""
VARIANTE=""
SHA=""
MODELO=""
ESFORCO=""
FAMILIA=""
REGRESSAO=0
FALSO_ACEITE=0
EVIDENCIA=""
NATUREZA="tecnica"
NATUREZA_SET=0
JUSTIFICATIVA=""
DECISAO_IMEDIATA=0
PENDENCIAS_DIR=""
AUTOR="coordenador"
ITENS_JSON=""
COORD=""

TMP_WORK=$(mktemp -d "${TMPDIR:-/tmp}/registrar-recorrencia.XXXXXX")
TMP_PEND_LINK=""
limpar_recursos() {
  [ -n "$TMP_PEND_LINK" ] && rm -f "$TMP_PEND_LINK"
  rm -rf "$TMP_WORK"
}
trap limpar_recursos EXIT

novo_tmp() {
  mktemp "$TMP_WORK/tmp.XXXXXX"
}

emitir() {
  jq -cn "$@"
}

uso() {
  emitir --arg sinal uso --arg resumo "$1" '{sinal: $sinal, resumo: $resumo}'
  exit 2
}

# Extrai .error.code do envelope estruturado de erro do orq (priorizando stderr, tolerando avisos
# de versão da API antes do JSON e JSON multilinha; fallback para stdout).
extrair_codigo_erro() {
  local err_txt="${1:-}"
  local out_txt="${2:-}"
  local cod=""
  for txt in "$err_txt" "$out_txt"; do
    [ -n "$txt" ] || continue
    cod=$(jq -rn --arg s "$txt" '
      ($s | indices("{")) as $idxs |
      [ $idxs[] | ($s[.:] | try fromjson catch null)
        | select(type == "object" and (.error.code? | type == "string" and length > 0))
        | .error.code ]
      | first // ""
    ' 2>/dev/null || true)
    if [ -n "$cod" ]; then
      printf '%s' "$cod"
      return 0
    fi
  done
  printf ''
}

# Canoniza URL de PR/MR com paridade exata a orq internal/refs/refs.go (ParseMR + IdentidadePR):
# esquema https, host em minúsculas sem ponto final nem porta padrão (443/80), caminho em
# minúsculas preservando host e subgrupos, rejeitando segmentos vazios internos (//), IID decimal
# sem zeros à esquerda e sem subpáginas/query.
canonizar_pr_url() {
  local raw="$1"
  jq -rn --arg raw "$raw" '
    ($raw | gsub("^\\s+|\\s+$"; "")) as $s |
    if ($s | test("^https?://")) | not then error("esquema invalido") else . end |
    ($s | sub("^https?://"; "")) as $sem_esq |
    ($sem_esq | split("?")[0] | split("#")[0]) as $sem_q |
    ($sem_q | index("/")) as $barra |
    if $barra == null then error("sem caminho") else . end |
    ($sem_q[0:$barra]) as $autoridade |
    ($sem_q[($barra + 1):]) as $path_bruto |
    if ($autoridade == "" or ($autoridade | contains("@"))) then error("autoridade invalida") else . end |
    (
      if ($autoridade | startswith("[")) then
        if ($autoridade | test("^\\[[^\\]]+\\](:[0-9]+)?$")) | not then error("ipv6 invalido") else . end |
        ($autoridade | capture("^\\[(?<h>[^\\]]+)\\](:(?<p>[0-9]+))?$")) |
        {h: (.h | ascii_downcase | sub("\\.+$"; "")), p: (.p // ""), ipv6: true}
      else
        if ($autoridade | test("^[^:]+(:[0-9]+)?$")) | not then error("host invalido") else . end |
        ($autoridade | capture("^(?<h>[^:]+)(:(?<p>[0-9]+))?$")) |
        {h: (.h | ascii_downcase | sub("\\.+$"; "")), p: (.p // ""), ipv6: false}
      end
    ) as $hp |
    if $hp.h == "" then error("host vazio") else . end |
    ($hp.p | sub("^0+"; "")) as $porta |
    ((if $hp.ipv6 then "[\($hp.h)]" else $hp.h end) +
     (if ($porta != "" and $porta != "443" and $porta != "80") then ":\($porta)" else "" end)) as $host |
    # Remove barras apenas nas extremidades (como strings.Trim(u.Path, "/")), preservando vazios internos!
    ($path_bruto | sub("^/+"; "") | sub("/+$"; "")) as $path_trim |
    if $path_trim == "" then error("caminho vazio") else . end |
    ($path_trim | split("/")) as $segs |
    (
      [range(0; ($segs | length) - 1) | select($segs[.] == "-" and $segs[. + 1] == "merge_requests")] | first
    ) as $idx_gl |
    (
      if $idx_gl != null then
        {path: $segs[0:$idx_gl], tail: $segs[($idx_gl + 2):], github: false}
      elif ($segs | length) >= 4 and $segs[2] == "pull" then
        {path: $segs[0:2], tail: $segs[3:], github: true}
      else
        error("formato de PR/MR invalido")
      end
    ) as $m |
    if (($m.path | length) == 0 or ($m.tail | length) == 0) then error("caminho incompleto") else . end |
    if ($m.path | any(. == "" or . == "." or . == ".." or . == "-")) then error("segmento invalido") else . end |
    ($m.tail[0]) as $iid_raw |
    if ($iid_raw | test("^[0-9]+$")) | not then error("iid invalido") else . end |
    ($iid_raw | sub("^0+"; "")) as $iid_str |
    if $iid_str == "" then error("iid zero") else . end |
    ($m.path | map(ascii_downcase) | join("/")) as $pp |
    ($m.path[-1] | ascii_downcase | gsub("[^a-z0-9_-]"; "-")) as $repo |
    (if $m.github then "https://\($host)/\($pp)/pull/\($iid_str)" else "https://\($host)/\($pp)/-/merge_requests/\($iid_str)" end) as $url |
    {url: $url, repo: $repo, pr_num: $iid_str, projeto_path: $pp}
  ' 2>/dev/null
}

# Sonda positiva e fail-closed de capacidade ponta a ponta (CLI >= 16 + servidor compatível alcançável)
# antes de gravar achado ou publicar lote, separando stdout de stderr.
conferir_capacidade_v16() {
  local v_err v_out v_api p_err p_out p_err_txt p_cod p_junto p_rc=0
  local cargs=()
  [ -n "$COORD" ] && cargs+=(--coord "$COORD")

  v_err=$(novo_tmp)
  if ! v_out=$(orq version --output json 2>"$v_err"); then
    jq -cn --arg sinal central_indisponivel --arg erro "$(cat "$v_err" 2>/dev/null || true)" \
      '{sinal: $sinal, acao_requerida: "não foi possível consultar a versão da CLI orq; verifique a instalação antes de continuar", erro: $erro}'
    exit 1
  fi
  v_api=$(jq -r '.api // 0' <<<"$v_out" 2>/dev/null || echo 0)
  if ! [[ "$v_api" =~ ^[0-9]+$ ]] || [ "$v_api" -lt 16 ]; then
    jq -cn --arg sinal orq_desatualizado --argjson api "${v_api:-0}" \
      '{sinal: $sinal, api: $api, acao_requerida: "atualize o servidor e a CLI do orq para API v16+ (orq upgrade) antes de usar o fluxo consolidado"}'
    exit 4
  fi

  p_err=$(novo_tmp)
  p_out=$(orq pend avisos-entrega "${cargs[@]}" --output json 2>"$p_err") || p_rc=$?
  p_err_txt=$(cat "$p_err" 2>/dev/null || true)
  p_junto="${p_out}${p_err_txt}"
  if [ "$p_rc" -ne 0 ]; then
    p_cod=$(extrair_codigo_erro "$p_err_txt" "$p_out")
    if [[ "$p_cod" =~ ^(servidor_desatualizado|cliente_desatualizado|operacao_incompativel_versao|metodo_desconhecido)$ ]] || \
       grep -qE "servidor_desatualizado|cliente_desatualizado|operacao_incompativel_versao|metodo_desconhecido|unknown command" <<<"$p_junto"; then
      jq -cn --arg sinal orq_desatualizado --arg erro "$p_junto" \
        '{sinal: $sinal, acao_requerida: "atualize o servidor e a CLI do orq para versão compatível (orq upgrade) antes de usar o fluxo consolidado", erro: $erro}'
      exit 4
    fi
    jq -cn --arg sinal central_indisponivel --arg erro "$p_junto" \
      '{sinal: $sinal, acao_requerida: "verifique a conectividade e saúde do orq servidor antes de publicar ou registrar na Central", erro: $erro}'
    exit 1
  fi
  if ! jq -e 'type == "array"' <<<"$p_out" >/dev/null 2>&1; then
    jq -cn --arg sinal central_indisponivel --arg erro "$p_junto" \
      '{sinal: $sinal, acao_requerida: "resposta inesperada da Central ao conferir capacidade v16+", erro: $erro}'
    exit 1
  fi
}

# Resolve caminho físico de um diretório mesmo quando os últimos segmentos ainda não existem,
# garantindo ausência de ".." e symlinks escapando da raiz.
resolver_dir_seguro() {
  local p="$1"
  [[ "$p" = /* ]] || return 1
  case "/$p/" in
    *"/.."/*|*"/."/*) return 1 ;;
  esac
  local cur="$p"
  local suf=""
  while [ ! -d "$cur" ] && [ "$cur" != "/" ]; do
    local base
    base=$(basename "$cur")
    if [ -L "$cur" ]; then
      return 1
    fi
    suf="/${base}${suf}"
    cur=$(dirname "$cur")
  done
  [ -d "$cur" ] || return 1
  local phys
  phys=$(cd "$cur" && pwd -P) || return 1
  if [ "$phys" = "/" ]; then
    printf '%s' "${suf:-/}"
  else
    printf '%s%s' "$phys" "$suf"
  fi
}

# Valida que opções com acao == "resolver_episodio" em itens vinculados a um episódio preservam
# exatamente os pares (acao, titulo, descricao) do catálogo da Central (opcoesEpisodio(classe)).
validar_opcoes_itens_lote() {
  local erro_opt
  erro_opt=$(jq -r '
    def norm_tit: ascii_downcase | gsub("^\\s+|\\s+$"; "") | gsub("\\s+"; " ") | sub("[.!\\s]+$"; "");
    def valida_resolver($classe; $o):
      ($o.titulo // "") as $t |
      ($o.descricao // "") as $d |
      if $d == "" then
        ($t | norm_tit) as $nt |
        ([
          ("redesenhar a invariante da classe \($classe) antes de nova rodada" | norm_tit),
          ("aceitar limite documentado e isolar a variante residual" | norm_tit),
          "redesenhar agora",
          "redesenhar a invariante",
          "aceitar limite documentado"
        ] | index($nt)) != null
      else
        ($t == "Redesenhar a invariante da classe \($classe) antes de nova rodada" and $d == "Unifica a fonte de verdade da classe.") or
        ($t == "Aceitar limite documentado e isolar a variante residual" and $d == "Encerrar o episódio e registrar o limite e a variante residual.") or
        ($t == "Redesenhar agora" and $d == "Redesenhar agora.")
      end;
    [ .[] | select((.escalada_codigo // "") != "") | . as $it |
      ($it.opcoes[] | select((.acao // "") == "resolver_episodio") |
        select(valida_resolver($it.classe_causa; .) | not) |
        "item \($it.codigo): opção \"\(.titulo)\" com acao=resolver_episodio fora do catálogo da Central (use os pares exatos de .avaliacao.opcoes)"
      )
    ] | first // ""
  ' "$ITENS_JSON" 2>/dev/null || true)
  if [ -n "$erro_opt" ]; then
    uso "$erro_opt"
  fi
}

# Valida destino completo do lote (raiz, projeto, ref, onda aberta, titular, ciclo vigente e
# existência/elegibilidade dos vínculos de escalada) ANTES de criar qualquer arquivo.
DEST_RAIZ=""
DEST_PEND_DIR=""
US_PROJETO=""
US_REF=""
validar_destino_lote() {
  local pr_canonica="$1"
  local slug_esperado="$2"
  local eh_replay_local="$3"

  if [[ "$US" =~ ^([a-zA-Z0-9][a-zA-Z0-9._-]*)/([1-9][0-9]*)$ ]]; then
    US_PROJETO="${BASH_REMATCH[1]}"
    US_REF="${BASH_REMATCH[2]}"
  else
    emitir --arg sinal destino_incompativel \
      --arg erro "--fechar-lote-decisao exige --us no formato <projeto>/<ref> (recebido: $US)" \
      '{sinal: $sinal, erro: $erro}'
    exit 2
  fi

  local dir_limpo="${PENDENCIAS_DIR%/}"
  if ! DEST_PEND_DIR=$(resolver_dir_seguro "$dir_limpo"); then
    emitir --arg sinal destino_incompativel \
      --arg erro "caminho de --pendencias-dir inválido, relativo ou com symlink/.. não permitido: $PENDENCIAS_DIR" \
      '{sinal: $sinal, erro: $erro}'
    exit 2
  fi

  local dir_proj="" dir_ref=""
  if [[ "$DEST_PEND_DIR" =~ ^(.+)/([^/]+)/TG-([1-9][0-9]*)/pendencias$ ]]; then
    DEST_RAIZ="${BASH_REMATCH[1]}"
    dir_proj="${BASH_REMATCH[2]}"
    dir_ref="${BASH_REMATCH[3]}"
  elif [[ "$DEST_PEND_DIR" =~ ^(.+)/([^/]+)/TG-([1-9][0-9]*)/([^/.][^/]*)/([^/.][^/]*)/pendencias$ ]]; then
    DEST_RAIZ="${BASH_REMATCH[1]}"
    dir_proj="${BASH_REMATCH[2]}"
    dir_ref="${BASH_REMATCH[3]}"
  else
    emitir --arg sinal destino_incompativel \
      --arg erro "--pendencias-dir fora do padrão <raiz>/<projeto>/TG-<ref>[/<papel>/<rodada>]/pendencias: $DEST_PEND_DIR" \
      '{sinal: $sinal, erro: $erro}'
    exit 2
  fi

  if [ "$dir_proj" != "$US_PROJETO" ] || [ "$dir_ref" != "$US_REF" ]; then
    emitir --arg sinal destino_incompativel \
      --arg erro "destino divergente: --us aponta para ${US_PROJETO}/${US_REF}, mas --pendencias-dir pertence a ${dir_proj}/${dir_ref}" \
      '{sinal: $sinal, erro: $erro}'
    exit 2
  fi

  if [ -n "${ORQ_TRABALHO_DIR:-}" ]; then
    local raiz_env
    if ! raiz_env=$(resolver_dir_seguro "${ORQ_TRABALHO_DIR%/}"); then
      emitir --arg sinal destino_incompativel \
        --arg erro "ORQ_TRABALHO_DIR inválido: $ORQ_TRABALHO_DIR" \
        '{sinal: $sinal, erro: $erro}'
      exit 2
    fi
    if [ "$DEST_RAIZ" != "$raiz_env" ]; then
      emitir --arg sinal destino_incompativel \
        --arg erro "destino fora de ORQ_TRABALHO_DIR ($raiz_env): $DEST_PEND_DIR" \
        '{sinal: $sinal, erro: $erro}'
      exit 2
    fi
  fi

  local cargs=()
  [ -n "$COORD" ] && cargs+=(--coord "$COORD")

  # 1. Prova positiva de US, onda aberta, coordenador efetivo (precedência --coord > ORQ_COORD > HERDR_PANE_ID)
  #    e ciclo vigente via `orq snapshot`.
  local coord_efetivo="${COORD:-${ORQ_COORD:-}}"
  local pane_env="${HERDR_PANE_ID:-}"
  local s_err s_out s_err_txt s_cod s_junto s_rc=0
  s_err=$(novo_tmp)
  s_out=$(orq snapshot "${cargs[@]}" --output json 2>"$s_err") || s_rc=$?
  s_err_txt=$(cat "$s_err" 2>/dev/null || true)
  s_junto="${s_out}${s_err_txt}"
  if [ "$s_rc" -ne 0 ]; then
    s_cod=$(extrair_codigo_erro "$s_err_txt" "$s_out")
    if [[ "$s_cod" =~ ^(servidor_desatualizado|cliente_desatualizado|operacao_incompativel_versao|metodo_desconhecido)$ ]]; then
      jq -cn --arg sinal orq_desatualizado --arg erro "$s_junto" \
        '{sinal: $sinal, acao_requerida: "atualize o servidor e a CLI do orq para versão compatível (orq upgrade)", erro: $erro}'
      exit 4
    fi
    case "$s_cod" in
      nao_encontrado|coordenador_divergente|onda_encerrada|escopo_divergente|uso)
        jq -cn --arg sinal destino_incompativel --arg erro "$s_junto" '{sinal: $sinal, erro: $erro}'
        exit 2
        ;;
      *)
        jq -cn --arg sinal central_indisponivel --arg erro "$s_junto" '{sinal: $sinal, erro: $erro}'
        exit 1
        ;;
    esac
  fi
  if ! jq -e 'type == "object" and (.coordenadores | type == "array")' <<<"$s_out" >/dev/null 2>&1; then
    jq -cn --arg sinal central_indisponivel --arg erro "resposta inválida de orq snapshot: $s_junto" \
      '{sinal: $sinal, erro: $erro}'
    exit 1
  fi

  local snap_check
  snap_check=$(jq -r \
    --arg proj "$US_PROJETO" \
    --argjson ref "$US_REF" \
    --argjson ciclo "$CICLO" \
    --arg coord "$coord_efetivo" \
    --arg pane "$pane_env" \
    --arg slug "$slug_esperado" '
    (.coordenadores // []) as $coords |
    # Resolve coordenador efetivo pela precedência da CLI: --coord > ORQ_COORD > HERDR_PANE_ID
    (
      if $coord != "" then $coord
      elif $pane != "" then
        ([$coords[] | select((.pane_id // "") == $pane) | .nome] | first // "__PANE_NAO_ENCONTRADO__")
      else "" end
    ) as $coord_alvo |
    [ $coords[] | .nome as $cnome |
      (.ondas // [])[] | .id as $oid |
      (.us // [])[] | select(.projeto == $proj and .ref == $ref) |
      {coord: $cnome, onda_id: $oid, ciclo: (.ciclo // 0),
       pend_slug: ([(.pendencias // [])[] | select(.slug == $slug) | .chave] | first // "")}
    ] as $matches |
    if $coord_alvo == "__PANE_NAO_ENCONTRADO__" then
      "erro:pane \($pane) não corresponde a nenhum coordenador registrado no snapshot; informe --coord"
    elif ($matches | length) == 0 then
      "erro:US \($proj)/\($ref) não encontrada em onda aberta na Central"
    elif ($coord_alvo != "" and ([$matches[] | select(.coord == $coord_alvo)] | length) == 0) then
      "erro:coordenador divergente: efetivo \($coord_alvo), dono da US \([$matches[].coord] | join(", "))"
    elif ($coord_alvo == "" and ($coords | length) > 1) then
      "erro:múltiplos coordenadores ativos no snapshot sem --coord, ORQ_COORD ou HERDR_PANE_ID; informe --coord"
    elif ($coord_alvo == "" and ($matches | length) > 1) then
      "erro:US \($proj)/\($ref) aparece em múltiplos contextos sem --coord explícito"
    else
      (if $coord_alvo != "" then [$matches[] | select(.coord == $coord_alvo)][0] else $matches[0] end) as $m |
      if $m.ciclo != $ciclo then
        "erro:ciclo divergente: US \($proj)/\($ref) está no ciclo vigente \($m.ciclo), mas foi solicitado ciclo \($ciclo)"
      else
        "ok:\($m.coord):\($m.onda_id):\($m.pend_slug)"
      end
    end
  ' <<<"$s_out" 2>/dev/null || echo "erro:falha ao inspecionar snapshot")

  if [[ "$snap_check" != ok:* ]]; then
    jq -cn --arg sinal destino_incompativel --arg erro "${snap_check#erro:}" \
      '{sinal: $sinal, erro: $erro}'
    exit 2
  fi
  local pend_chave_slug="${snap_check##*:}"

  # 2. Prova positiva dos vínculos de escalada via `orq us recorrencia`.
  local r_err r_out r_err_txt r_cod r_junto r_rc=0
  r_err=$(novo_tmp)
  r_out=$(orq us recorrencia "$US" --ciclo "$CICLO" "${cargs[@]}" --output json 2>"$r_err") || r_rc=$?
  r_err_txt=$(cat "$r_err" 2>/dev/null || true)
  r_junto="${r_out}${r_err_txt}"
  if [ "$r_rc" -ne 0 ]; then
    r_cod=$(extrair_codigo_erro "$r_err_txt" "$r_out")
    if [[ "$r_cod" =~ ^(servidor_desatualizado|cliente_desatualizado|operacao_incompativel_versao|metodo_desconhecido)$ ]]; then
      jq -cn --arg sinal orq_desatualizado --arg erro "$r_junto" \
        '{sinal: $sinal, acao_requerida: "atualize o servidor e a CLI do orq para versão compatível (orq upgrade)", erro: $erro}'
      exit 4
    fi
    case "$r_cod" in
      nao_encontrado|coordenador_divergente|onda_encerrada|ciclo_divergente|escopo_divergente|uso)
        jq -cn --arg sinal destino_incompativel --arg erro "$r_junto" '{sinal: $sinal, erro: $erro}'
        exit 2
        ;;
      *)
        jq -cn --arg sinal central_indisponivel --arg erro "$r_junto" '{sinal: $sinal, erro: $erro}'
        exit 1
        ;;
    esac
  fi
  if ! jq -e 'type == "object" and (.decisoes | type == "array")' <<<"$r_out" >/dev/null 2>&1; then
    jq -cn --arg sinal central_indisponivel --arg erro "$r_junto" '{sinal: $sinal, erro: $erro}'
    exit 1
  fi

  # Para cada item vinculado (escalada_codigo preenchido), comprova existência, ciclo, PR, classe,
  # natureza humana e elegibilidade (separando replay comprovado de novo fechamento).
  local conflito_vinc
  conflito_vinc=$(jq -r \
    --arg pr "$pr_canonica" \
    --argjson ciclo "$CICLO" \
    --argjson rodada "$RODADA" \
    --arg pend_slug "$pend_chave_slug" \
    --argjson replay_loc "$eh_replay_local" \
    --slurpfile itens "$ITENS_JSON" '
    (.decisoes // []) as $decs |
    [ ($itens[0] // [])[] | select((.escalada_codigo // "") != "") | . as $it |
      ([$decs[] | select(.escalada_codigo == $it.escalada_codigo)]) as $encontradas |
      if ($encontradas | length) == 0 then
        "escalada \($it.escalada_codigo) não encontrada na Central para esta US/ciclo"
      else
        $encontradas[0] as $d |
        if ($d.ciclo // 0) != $ciclo then
          "escalada \($it.escalada_codigo) pertence ao ciclo \($d.ciclo), não ao ciclo \($ciclo)"
        elif (($d.pr_url // "") | ascii_downcase) != $pr then
          "escalada \($it.escalada_codigo) pertence à PR \($d.pr_url), não a \($pr)"
        elif ($d.classe_causa // "") != $it.classe_causa then
          "escalada \($it.escalada_codigo) pertence à classe \($d.classe_causa), não a \($it.classe_causa)"
        elif ($d.natureza // "") != "decisao_humana" then
          "escalada \($it.escalada_codigo) tem natureza \($d.natureza), não decisao_humana"
        elif ($d.escalada_rodada != null and $d.escalada_rodada != $rodada) then
          "escalada \($it.escalada_codigo) pertence à rodada \($d.escalada_rodada), diferente da rodada \($rodada)"
        elif ($d.escalada_rodada == null and $d.rodada != null and $d.rodada != $rodada) then
          "escalada \($it.escalada_codigo) pertence à rodada \($d.rodada), diferente da rodada \($rodada)"
        elif (($d.status // "aberta") != "aberta") then
          if ($replay_loc == 1 and $pend_slug != "" and ($d.pendencia_chave // "") == $pend_slug) then empty
          else "escalada \($it.escalada_codigo) não está aberta (status=\($d.status))" end
        elif (($d.estagio // "aguardando_decisao") != "aguardando_decisao") then
          "escalada \($it.escalada_codigo) não está elegível para decisão (estagio=\($d.estagio))"
        elif (($d.pendencia_chave // "") != "" and ($pend_slug == "" or ($d.pendencia_chave != $pend_slug))) then
          "escalada \($it.escalada_codigo) já vinculada a outra pendência (\($d.pendencia_chave))"
        else
          empty
        end
      end
    ] | first // ""
  ' <<<"$r_out" 2>/dev/null || echo "falha ao validar vínculos de escalada")

  if [ -n "$conflito_vinc" ]; then
    jq -cn --arg sinal destino_incompativel --arg erro "$conflito_vinc" \
      '{sinal: $sinal, erro: $erro}'
    exit 2
  fi
}

while [ $# -gt 0 ]; do
  case "$1" in
    --aprovar-pr) APROVAR_PR=1; shift ;;
    --fechar-lote-decisao) FECHAR_LOTE=1; shift ;;
    --us) US="${2:-}"; shift 2 ;;
    --ciclo) CICLO="${2:-}"; shift 2 ;;
    --rodada) RODADA="${2:-}"; shift 2 ;;
    --pr) PR_URL="${2:-}"; shift 2 ;;
    --classe) CLASSE="${2:-}"; shift 2 ;;
    --severidade) SEVERIDADE="${2:-}"; shift 2 ;;
    --variante) VARIANTE="${2:-}"; shift 2 ;;
    --sha) SHA="${2:-}"; shift 2 ;;
    --modelo) MODELO="${2:-}"; shift 2 ;;
    --esforco) ESFORCO="${2:-}"; shift 2 ;;
    --familia) FAMILIA="${2:-}"; shift 2 ;;
    --regressao) REGRESSAO=1; shift ;;
    --falso-aceite) FALSO_ACEITE=1; shift ;;
    --evidencia) EVIDENCIA="${2:-}"; shift 2 ;;
    --natureza) NATUREZA="${2:-}"; NATUREZA_SET=1; shift 2 ;;
    --justificativa) JUSTIFICATIVA="${2:-}"; shift 2 ;;
    --decisao-humana) DECISAO_IMEDIATA=1; shift ;;
    --itens-json) ITENS_JSON="${2:-}"; shift 2 ;;
    --pendencias-dir) PENDENCIAS_DIR="${2:-}"; shift 2 ;;
    --autor) AUTOR="${2:-coordenador}"; shift 2 ;;
    --coord) COORD="${2:-}"; shift 2 ;;
    -h|--help)
      awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"
      exit 0 ;;
    *) uso "opção desconhecida: $1" ;;
  esac
done

for cmd in jq orq sha256sum; do
  command -v "$cmd" >/dev/null 2>&1 || uso "falta $cmd no PATH"
done

[ -n "$US" ] || uso "falta --us"
[[ "$RODADA" =~ ^[0-9]+$ ]] && [ "$RODADA" -ge 1 ] || uso "--rodada deve ser inteiro >= 1"
[ -n "$PR_URL" ] || uso "falta --pr"
if [ -n "$CICLO" ] && { ! [[ "$CICLO" =~ ^[0-9]+$ ]] || [ "$CICLO" -lt 1 ]; }; then
  uso "--ciclo deve ser inteiro >= 1"
fi

if ! pr_info=$(canonizar_pr_url "$PR_URL"); then
  uso "URL de PR/MR inválida: $PR_URL"
fi
PR_CANONICA=$(jq -r '.url' <<<"$pr_info")
PR_REPO=$(jq -r '.repo' <<<"$pr_info")
PR_NUM=$(jq -r '.pr_num' <<<"$pr_info")

if [ "$APROVAR_PR" -eq 1 ]; then
  [ -n "$SHA" ] || uso "--aprovar-pr exige --sha"
  args=(us pr-aprovar "$US" --rodada "$RODADA" --pr "$PR_CANONICA" --sha "$SHA" --output json)
  [ -n "$CICLO" ] && args+=(--ciclo "$CICLO")
  [ -n "$MODELO" ] && args+=(--modelo "$MODELO")
  [ -n "$COORD" ] && args+=(--coord "$COORD")
  errf=$(novo_tmp)
  if out=$(orq "${args[@]}" 2>"$errf"); then
    vigente=$(jq -r '.vigente // false' <<<"$out" 2>/dev/null || echo "false")
    replay=$(jq -r '.replay_ignorado // false' <<<"$out" 2>/dev/null || echo "false")
    if [ "$replay" = "true" ] || [ "$vigente" != "true" ]; then
      vig_bool=false
      [ "$vigente" = "true" ] && vig_bool=true
      jq -cn --arg sinal replay_ignorado --argjson vigente "$vig_bool" --argjson resultado "$out" \
        '{sinal: $sinal, vigente: $vigente, resultado: $resultado}'
      exit 0
    fi
    jq -cn --arg sinal pr_aprovada --argjson vigente true --argjson resultado "$out" \
      '{sinal: $sinal, vigente: $vigente, resultado: $resultado}'
    exit 0
  else
    err_txt=$(cat "$errf" 2>/dev/null || true)
    jq -cn --arg sinal erro --arg erro "${err_txt:-$out}" '{sinal: $sinal, erro: $erro}'
    exit 1
  fi
fi

# Sonda positiva fail-closed de capacidade v16+ antes de qualquer escrita ou publicação de lote.
conferir_capacidade_v16

# Fechamento único de rodada para decisões humanas genuínas.
if [ "$FECHAR_LOTE" -eq 1 ]; then
  [ -n "$PENDENCIAS_DIR" ] || uso "--fechar-lote-decisao exige --pendencias-dir"
  [ -n "$ITENS_JSON" ] && [ -f "$ITENS_JSON" ] || uso "--fechar-lote-decisao exige --itens-json com arquivo JSON válido"
  [[ "$CICLO" =~ ^[0-9]+$ ]] && [ "$CICLO" -ge 1 ] || uso "--fechar-lote-decisao exige --ciclo explícito (>= 1)"
  qtd_itens=$(jq -r 'if type == "array" then length else 0 end' "$ITENS_JSON" 2>/dev/null || echo 0)
  [ "$qtd_itens" -ge 1 ] || uso "--itens-json precisa conter ao menos 1 item"

  if ! jq -e 'all(.[]; (.codigo|type=="string" and length>0) and (.titulo|type=="string" and length>0) and (.efeito|type=="string" and length>0) and (.recomendacao|type=="string" and length>0) and ((.opcoes|type=="array") and (.opcoes|length)>=2))' "$ITENS_JSON" >/dev/null 2>&1; then
    uso "--itens-json incompleto: cada item precisa de codigo, titulo, efeito, recomendacao e ao menos 2 opcoes"
  fi
  if ! jq -e 'all(.[]; ((.escalada_codigo // "") == "") or ((.classe_causa // "") != ""))' "$ITENS_JSON" >/dev/null 2>&1; then
    uso "--itens-json inválido: todo item com escalada_codigo precisa informar classe_causa correspondente"
  fi

  # Valida opções conclusivas do catálogo em itens vinculados antes de qualquer efeito.
  validar_opcoes_itens_lote

  hash6=$(printf '%s|%s|%s' "$PR_CANONICA" "$CICLO" "$RODADA" | sha256sum | cut -c1-6)
  base_slug=$(printf 'lote-%s-pr%s-c%s-r%s' "$PR_REPO" "$PR_NUM" "$CICLO" "$RODADA" | tr '[:upper:]' '[:lower:]' | tr -c 'a-z0-9_-' '-' | sed -E 's/-+/-/g; s/^-//; s/-$//' | cut -c1-52 | sed 's/-$//')
  slug="${base_slug}-${hash6}"

  # Monta conteúdo canônico em TMP_WORK antes de validar destino/replay, sem tocar PENDENCIAS_DIR!
  itens_yaml=$(jq -r 'sort_by(.codigo) | map(
    "  - codigo: " + .codigo + "\n" +
    "    titulo: " + (.titulo | tojson) + "\n" +
    (if (.classe_causa // "") != "" then "    classe_causa: " + .classe_causa + "\n" else "" end) +
    (if (.escalada_codigo // "") != "" then "    escalada_codigo: " + .escalada_codigo + "\n" else "" end) +
    "    efeito: " + (.efeito | tojson) + "\n" +
    "    recomendacao: " + (.recomendacao | tojson) + "\n" +
    "    opcoes:\n" +
    (.opcoes | map(
      "      - id: \(.id)\n        titulo: \(.titulo | tojson)\n        descricao: \(.descricao | tojson)\n        recomendada: \(.recomendada // false)\n        acao: \(.acao // "")"
    ) | join("\n"))
  ) | join("\n")' "$ITENS_JSON")
  itens_md=$(jq -r 'sort_by(.codigo) | map(
    "- **[" + .codigo + "] " + .titulo + "**\n  - Efeito: " + .efeito + "\n  - Recomendação: " + .recomendacao
  ) | join("\n")' "$ITENS_JSON")

  conteudo_tmp=$(novo_tmp)
  {
    printf -- '---\n'
    printf 'tipo: decisao\n'
    printf 'titulo: Decisões consolidadas da PR %s#%s (ciclo %s, rodada %s, %s itens)\n' "$PR_REPO" "$PR_NUM" "$CICLO" "$RODADA" "$qtd_itens"
    printf 'autor: %s\n' "$AUTOR"
    printf 'lote:\n'
    printf '  pr_url: %s\n' "$PR_CANONICA"
    printf '  ciclo: %s\n' "$CICLO"
    printf '  rodada: %s\n' "$RODADA"
    printf 'itens:\n'
    printf '%s\n' "$itens_yaml"
    printf -- '---\n'
    printf '## Contexto\n'
    printf 'Consolidação única de %s decisão(ões) humana(s) da PR %s (US %s, ciclo %s, rodada %s).\n\n' "$qtd_itens" "$PR_CANONICA" "$US" "$CICLO" "$RODADA"
    printf '%s\n\n' "$itens_md"
    printf '## Pergunta\n'
    printf 'Escolha a opção para cada item listado acima. Itens com escolhas distintas podem ser respondidos individualmente; itens sem resposta permanecem bloqueados.\n\n'
    printf '## Recomendação\n'
    printf 'Seguir a opção marcada como recomendada em cada item, salvo escolha específica distinta.\n\n'
    printf '## O que fica bloqueado\n'
    printf 'Apenas as decisões pendentes desta PR (%s) no ciclo %s, rodada %s. Demais PRs e itens já decididos permanecem preservados.\n\n' "$PR_CANONICA" "$CICLO" "$RODADA"
    printf '## Evidências\n'
    printf -- '- PR: %s\n- Ciclo: %s | Rodada: %s\n- Itens consolidados: %s\n' "$PR_CANONICA" "$CICLO" "$RODADA" "$qtd_itens"
  } >"$conteudo_tmp"

  eh_replay_local=0
  if [ -f "${PENDENCIAS_DIR%/}/${slug}.md" ] && cmp -s "$conteudo_tmp" "${PENDENCIAS_DIR%/}/${slug}.md"; then
    eh_replay_local=1
  fi

  # Valida destino completo (raiz, projeto, ref, onda aberta, titular, ciclo vigente e vínculos)
  # ANTES de criar qualquer arquivo no diretório de pendências!
  validar_destino_lote "$PR_CANONICA" "$slug" "$eh_replay_local"

  mkdir -p "$DEST_PEND_DIR"
  pend_arquivo="${DEST_PEND_DIR}/${slug}.md"
  tmp=$(mktemp "${DEST_PEND_DIR}/.${slug}.XXXXXX.tmp")
  TMP_PEND_LINK="$tmp"
  cp "$conteudo_tmp" "$tmp"

  arquivo_criado_agora=0
  replay_bool=false
  if ln "$tmp" "$pend_arquivo" 2>/dev/null; then
    # Conserva o hardlink oculto ($tmp) vivo até o fim da decisão de limpeza, impedindo
    # reaproveitamento de inode e garantindo prova física de identidade via `-ef`.
    arquivo_criado_agora=1
  else
    if [ -f "$pend_arquivo" ] && cmp -s "$tmp" "$pend_arquivo"; then
      rm -f "$tmp"
      TMP_PEND_LINK=""
      replay_bool=true
    else
      rm -f "$tmp"
      TMP_PEND_LINK=""
      jq -cn --arg sinal lote_divergente --arg pendencia_arquivo "$pend_arquivo" \
        --arg erro "já existe fechamento de lote em $pend_arquivo com conteúdo divergente; reconcilie explicitamente antes de republicar" \
        '{sinal: $sinal, pendencia_arquivo: $pendencia_arquivo, erro: $erro}'
      exit 1
    fi
  fi

  if [ ! -f "$pend_arquivo" ] || [ ! -s "$pend_arquivo" ]; then
    jq -cn --arg sinal erro --arg erro "falha ao publicar lote consolidado em $pend_arquivo" '{sinal: $sinal, erro: $erro}'
    exit 1
  fi

  # Comprova positivamente a importação na Central (inclusive em replay após timeout anterior).
  imp_err=$(novo_tmp)
  imp_rc=0
  imp_args=(pend importar "$pend_arquivo" --output json)
  [ -n "$COORD" ] && imp_args+=(--coord "$COORD")
  if [ -z "${ORQ_TRABALHO_DIR:-}" ]; then
    imp_out=$(ORQ_TRABALHO_DIR="$DEST_RAIZ" orq "${imp_args[@]}" 2>"$imp_err") || imp_rc=$?
  else
    imp_out=$(orq "${imp_args[@]}" 2>"$imp_err") || imp_rc=$?
  fi
  imp_err_txt=$(cat "$imp_err" 2>/dev/null || true)
  imp_junto="${imp_out}${imp_err_txt}"

  if [ "$imp_rc" -ne 0 ]; then
    imp_cod=$(extrair_codigo_erro "$imp_err_txt" "$imp_out")
    case "$imp_cod" in
      pendencia_invalida|escopo_divergente|lote_divergente|vinculo_duplicado|episodio_nao_elegivel|uso|symlink_fora_da_raiz)
        # Remove SOMENTE o .md criado nesta chamada se o vínculo físico (`-ef`: mesmo device+inode,
        # ancorado por $tmp vivo) E o conteúdo ainda forem idênticos. Nunca remove .erro.txt (pode
        # ser diagnóstico preexistente ou gravado concorrentemente por outro processo).
        if [ "$arquivo_criado_agora" -eq 1 ] && [ -n "$TMP_PEND_LINK" ] && [ -f "$pend_arquivo" ] && \
           [ "$pend_arquivo" -ef "$TMP_PEND_LINK" ] && cmp -s "$TMP_PEND_LINK" "$pend_arquivo"; then
          rm -f "$pend_arquivo"
        fi
        [ -n "$TMP_PEND_LINK" ] && { rm -f "$TMP_PEND_LINK"; TMP_PEND_LINK=""; }
        jq -cn --arg sinal erro_importacao_lote --arg pendencia_arquivo "$pend_arquivo" --arg erro "$imp_junto" \
          '{sinal: $sinal, pendencia_arquivo: $pendencia_arquivo, erro: $erro}'
        exit 1
        ;;
      *)
        # Desfecho incerto (timeout, perda de rede, erro não estruturado): preserva arquivo.
        [ -n "$TMP_PEND_LINK" ] && { rm -f "$TMP_PEND_LINK"; TMP_PEND_LINK=""; }
        jq -cn --arg sinal importacao_incerta --arg pendencia_arquivo "$pend_arquivo" --arg erro "$imp_junto" \
          '{sinal: $sinal, pendencia_arquivo: $pendencia_arquivo, erro: $erro}'
        exit 1
        ;;
    esac
  fi
  [ -n "$TMP_PEND_LINK" ] && { rm -f "$TMP_PEND_LINK"; TMP_PEND_LINK=""; }

  # Valida retorno estruturado: exige JSON válido, estado registrada|ja_registrada, chave do destino
  # e ausência de divergência (.alterado ou .conteudo_divergente).
  if ! jq -e 'type == "object"' <<<"$imp_out" >/dev/null 2>&1; then
    jq -cn --arg sinal importacao_incerta --arg pendencia_arquivo "$pend_arquivo" \
      --arg erro "orq pend importar retornou saída 0 sem JSON estruturado: $imp_junto" \
      '{sinal: $sinal, pendencia_arquivo: $pendencia_arquivo, erro: $erro}'
    exit 1
  fi
  imp_alt=$(jq -r '(.alterado // false) or (.conteudo_divergente // false)' <<<"$imp_out" 2>/dev/null || echo "false")
  imp_est=$(jq -r '.estado // ""' <<<"$imp_out" 2>/dev/null || true)
  imp_chave=$(jq -r '.chave // ""' <<<"$imp_out" 2>/dev/null || true)
  if [ "$imp_alt" = "true" ]; then
    jq -cn --arg sinal lote_divergente --arg pendencia_arquivo "$pend_arquivo" --arg chave "$imp_chave" \
      --arg erro "a Central já possui registro deste lote com conteúdo divergente do arquivo atual; reconcilie antes de republicar" \
      '{sinal: $sinal, chave: (if $chave == "" then null else $chave end), pendencia_arquivo: $pendencia_arquivo, erro: $erro}'
    exit 1
  fi
  if [ "$imp_est" != "registrada" ] && [ "$imp_est" != "ja_registrada" ]; then
    jq -cn --arg sinal importacao_incerta --arg pendencia_arquivo "$pend_arquivo" \
      --arg erro "estado inesperado no retorno de orq pend importar: '${imp_est:-vazio}'" \
      '{sinal: $sinal, pendencia_arquivo: $pendencia_arquivo, erro: $erro}'
    exit 1
  fi
  chave_esperada_prefixo="${US_PROJETO}/${US_REF}#P"
  if [[ "$imp_chave" != "${chave_esperada_prefixo}"* ]] || ! [[ "${imp_chave#${chave_esperada_prefixo}}" =~ ^[1-9][0-9]*$ ]]; then
    jq -cn --arg sinal importacao_incerta --arg pendencia_arquivo "$pend_arquivo" --arg chave "$imp_chave" \
      --arg erro "chave retornada pela Central ('$imp_chave') não corresponde ao destino esperado (${US_PROJETO}/${US_REF}#P<n>)" \
      '{sinal: $sinal, chave: (if $chave == "" then null else $chave end), pendencia_arquivo: $pendencia_arquivo, erro: $erro}'
    exit 1
  fi
  if [ "$imp_est" = "ja_registrada" ]; then
    replay_bool=true
  fi
  jq -cn \
    --arg sinal lote_decisao_publicado \
    --arg chave "$imp_chave" \
    --arg estado "$imp_est" \
    --arg pr_url "$PR_CANONICA" \
    --arg pendencia_arquivo "$pend_arquivo" \
    --argjson itens "$qtd_itens" \
    --argjson replay "$replay_bool" \
    '{sinal: $sinal, chave: $chave, estado: $estado, pr_url: $pr_url, pendencia_arquivo: $pendencia_arquivo, itens: $itens, replay: $replay}'
  exit 0
fi

# Registro de achado de revisão (recorrência técnica por padrão ou decisão humana explícita).
[ -n "$CLASSE" ] || uso "falta --classe"
[ -n "$SEVERIDADE" ] || uso "falta --severidade"
[ -n "$VARIANTE" ] || uso "falta --variante"
if [ "$NATUREZA" != "tecnica" ] && [ "$NATUREZA" != "decisao_humana" ]; then
  uso "--natureza deve ser tecnica ou decisao_humana"
fi
if [ "$DECISAO_IMEDIATA" -eq 1 ]; then
  if [ "$NATUREZA_SET" -ne 1 ] || [ "$NATUREZA" != "decisao_humana" ]; then
    uso "--decisao-humana exige --natureza decisao_humana explícito"
  fi
fi

just_limpa=$(printf '%s' "$JUSTIFICATIVA" | tr '\n\r' '  ' | sed -E 's/[[:space:]]+/ /g; s/^ //; s/ $//')
ev_limpa=$(printf '%s' "$EVIDENCIA" | tr '\n\r' '  ' | sed -E 's/[[:space:]]+/ /g; s/^ //; s/ $//')

if [ "$NATUREZA" = "decisao_humana" ] && [ -z "$just_limpa" ]; then
  uso "--natureza decisao_humana exige --justificativa verificável"
fi
if [ -z "$just_limpa" ]; then
  if [ -n "$ev_limpa" ]; then
    just_limpa="$ev_limpa"
  else
    uso "informe --justificativa verificável (ou --evidencia concreta) para classificar o achado"
  fi
fi

# Valida limites individuais de 500 caracteres antes do envio (espelha validarNovoAchado da Central).
just_len=$(jq -rn --arg s "$just_limpa" '$s | length')
if [ "$just_len" -gt 500 ]; then
  uso "--justificativa excede o limite de 500 caracteres da Central (${just_len})"
fi
ev_in_len=$(jq -rn --arg s "$ev_limpa" '$s | length')
if [ "$ev_in_len" -gt 500 ]; then
  uso "--evidencia excede o limite de 500 caracteres da Central (${ev_in_len})"
fi

# Fixa classificação, abertura imediata, justificativa e evidência dentro do limite de 500 chars
# da Central sem truncar silenciosamente a distinção (inclui hash determinístico quando > 500).
evidencia_bruta="[nat=${NATUREZA};imed=${DECISAO_IMEDIATA};just=${just_limpa}]${ev_limpa:+ ${ev_limpa}}"
ev_len=$(jq -rn --arg s "$evidencia_bruta" '$s | length')
if [ "$ev_len" -le 500 ]; then
  evidencia_final="$evidencia_bruta"
else
  ev_hash=$(printf '%s|%s|%s|%s' "$NATUREZA" "$DECISAO_IMEDIATA" "$just_limpa" "$ev_limpa" | sha256sum | cut -c1-12)
  ev_pref="[nat=${NATUREZA};imed=${DECISAO_IMEDIATA};h=${ev_hash};just="
  evidencia_final=$(jq -rn --arg pref "$ev_pref" --arg just "$just_limpa" --arg ev "$ev_limpa" '
    ($pref + ($just[0:220]) + "]" + (if ($ev | length) > 0 then " " + ($ev[0:220]) else "" end))[0:500]
  ')
fi

args=(us achado "$US" --rodada "$RODADA" --pr "$PR_CANONICA" --classe "$CLASSE" --severidade "$SEVERIDADE" --variante "$VARIANTE" --natureza "$NATUREZA" --justificativa "$just_limpa" --evidencia "$evidencia_final" --output json)
[ -n "$CICLO" ] && args+=(--ciclo "$CICLO")
[ -n "$SHA" ] && args+=(--sha "$SHA")
[ -n "$MODELO" ] && args+=(--modelo "$MODELO")
[ -n "$ESFORCO" ] && args+=(--esforco "$ESFORCO")
[ -n "$FAMILIA" ] && args+=(--familia "$FAMILIA")
[ "$REGRESSAO" -eq 1 ] && args+=(--regressao)
[ "$FALSO_ACEITE" -eq 1 ] && args+=(--falso-aceite)
[ "$DECISAO_IMEDIATA" -eq 1 ] && args+=(--decisao-humana)
[ -n "$COORD" ] && args+=(--coord "$COORD")

errf=$(novo_tmp)
rc=0
out=$(orq "${args[@]}" 2>"$errf") || rc=$?
err_txt=$(cat "$errf" 2>/dev/null || true)

if [ "$rc" -ne 0 ]; then
  junto="${out}${err_txt}"
  cod=$(extrair_codigo_erro "$err_txt" "$out")
  if [ "$cod" = "pr_ja_aprovada_mesmo_sha" ]; then
    jq -cn --arg sinal pr_ja_aprovada_mesmo_sha --arg pr "$PR_CANONICA" --arg sha "$SHA" --arg erro "${err_txt:-$out}" \
      '{sinal: $sinal, pr_url: $pr, sha: $sha, erro: $erro}'
    exit 3
  fi
  if [[ "$cod" =~ ^(servidor_desatualizado|cliente_desatualizado|operacao_incompativel_versao)$ ]] || \
     grep -qE "unknown flag: --natureza|servidor_desatualizado|cliente_desatualizado|operacao_incompativel_versao" <<<"$junto"; then
    jq -cn --arg sinal orq_desatualizado --arg erro "$junto" \
      '{sinal: $sinal, acao_requerida: "atualize o servidor e a CLI do orq para versão compatível (orq upgrade) antes de usar o fluxo consolidado", erro: $erro}'
    exit 4
  fi
  if [ "$cod" = "chave_idempotente_divergente" ]; then
    jq -cn --arg sinal conflito_classificacao --arg erro "${err_txt:-$out}" \
      '{sinal: $sinal, erro: $erro}'
    exit 1
  fi
  jq -cn --arg sinal erro --arg erro "${err_txt:-$out}" '{sinal: $sinal, erro: $erro}'
  exit 1
fi

if ! jq -e 'type == "object" and (.avaliacao | type == "object")' <<<"$out" >/dev/null 2>&1; then
  jq -cn --arg sinal resposta_invalida --arg erro "saída de orq us achado sem objeto avaliacao válido: ${out:-$err_txt}" \
    '{sinal: $sinal, erro: $erro}'
  exit 1
fi

acao=$(jq -r '.avaliacao.acao // ""' <<<"$out")
nat_out=$(jq -r '.avaliacao.natureza // ""' <<<"$out")
estagio_out=$(jq -r '.avaliacao.estagio // ""' <<<"$out")
esc_cod_out=$(jq -r '.avaliacao.decisao_unica.escalada_codigo // ""' <<<"$out")
episodio_previo=false
divergencia_natureza=false

case "$acao" in
  corrigir_caso|corrigir_classe_com_matriz|redesenhar_tecnico|escalar_tecnico|bloquear_impedimento|interromper_e_decidir|decisao_resolvida) ;;
  *)
    jq -cn --arg sinal resposta_invalida --arg acao "$acao" --argjson resultado "$out" \
      '{sinal: $sinal, erro: "ação ausente ou desconhecida na resposta da Central", acao: (if $acao == "" then null else $acao end), resultado: $resultado}'
    exit 1
    ;;
esac

# Detecção de servidor pré-v16: resposta legada interromper_e_decidir sem campo .avaliacao.natureza.
if [ "$NATUREZA" = "tecnica" ] && [ "$acao" = "interromper_e_decidir" ] && [ -z "$nat_out" ]; then
  jq -cn --arg sinal orq_desatualizado --argjson resultado "$out" \
    '{sinal: $sinal, acao_requerida: "servidor orq incompatível com recorrência técnica v16+; atualize antes de prosseguir", resultado: $resultado}'
  exit 4
fi

# Valida domínio de natureza ANTES de qualquer exceção.
if [ "$nat_out" != "tecnica" ] && [ "$nat_out" != "decisao_humana" ]; then
  jq -cn --arg sinal resposta_invalida --arg natureza "$nat_out" --argjson resultado "$out" \
    '{sinal: $sinal, erro: "natureza ausente ou inválida na resposta da Central", natureza: (if $natureza == "" then null else $natureza end), resultado: $resultado}'
  exit 1
fi

# Valida coerência exata (natureza, estágio, ação) conforme avaliarClasseDeAchados da Central
# (orq/internal/central/recorrencia.go:484-585), sem inferências por contagem.
episodio_efetivo=0
case "$acao" in
  corrigir_caso)
    if [ -n "$estagio_out" ]; then
      jq -cn --arg sinal resposta_invalida --arg acao "$acao" --arg estagio "$estagio_out" --argjson resultado "$out" \
        '{sinal: $sinal, erro: "corrigir_caso não admite estágio preenchido", acao: $acao, estagio: $estagio, resultado: $resultado}'
      exit 1
    fi
    ;;
  corrigir_classe_com_matriz)
    if [ -z "$estagio_out" ]; then
      : # 2ª ocorrência sem episódio aberto (válida para ambas as naturezas quando compatível com a pedida)
    elif [ "$nat_out" = "tecnica" ] && [ -n "$esc_cod_out" ] && \
         { [ "$estagio_out" = "redesenho_registrado" ] || [ "$estagio_out" = "analise_independente" ] || [ "$estagio_out" = "troca_executor" ]; }; then
      # Episódio técnico aberto na mesma rodada da intervenção (redesenho/análise/troca)
      episodio_efetivo=1
    else
      jq -cn --arg sinal resposta_invalida --arg acao "$acao" --arg natureza "$nat_out" --arg estagio "$estagio_out" --argjson resultado "$out" \
        '{sinal: $sinal, erro: "corrigir_classe_com_matriz incoerente com natureza/estágio/episódio retornados", acao: $acao, natureza: $natureza, estagio: $estagio, resultado: $resultado}'
      exit 1
    fi
    ;;
  redesenhar_tecnico)
    if [ "$nat_out" != "tecnica" ] || [ "$estagio_out" != "redesenho_tecnico" ] || [ -z "$esc_cod_out" ]; then
      jq -cn --arg sinal resposta_invalida --arg acao "$acao" --arg natureza "$nat_out" --arg estagio "$estagio_out" --argjson resultado "$out" \
        '{sinal: $sinal, erro: "redesenhar_tecnico exige natureza=tecnica, estagio=redesenho_tecnico e escalada_codigo", acao: $acao, natureza: $natureza, estagio: $estagio, resultado: $resultado}'
      exit 1
    fi
    episodio_efetivo=1
    ;;
  escalar_tecnico)
    if [ "$nat_out" != "tecnica" ] || [ "$estagio_out" != "analise_pendente" ] || [ -z "$esc_cod_out" ]; then
      jq -cn --arg sinal resposta_invalida --arg acao "$acao" --arg natureza "$nat_out" --arg estagio "$estagio_out" --argjson resultado "$out" \
        '{sinal: $sinal, erro: "escalar_tecnico exige natureza=tecnica, estagio=analise_pendente e escalada_codigo", acao: $acao, natureza: $natureza, estagio: $estagio, resultado: $resultado}'
      exit 1
    fi
    episodio_efetivo=1
    ;;
  bloquear_impedimento)
    if [ "$nat_out" != "tecnica" ] || [ "$estagio_out" != "impedido" ] || [ -z "$esc_cod_out" ]; then
      jq -cn --arg sinal resposta_invalida --arg acao "$acao" --arg natureza "$nat_out" --arg estagio "$estagio_out" --argjson resultado "$out" \
        '{sinal: $sinal, erro: "bloquear_impedimento exige natureza=tecnica, estagio=impedido e escalada_codigo", acao: $acao, natureza: $natureza, estagio: $estagio, resultado: $resultado}'
      exit 1
    fi
    episodio_efetivo=1
    ;;
  interromper_e_decidir)
    if [ "$nat_out" != "decisao_humana" ] || [ "$estagio_out" != "aguardando_decisao" ] || [ -z "$esc_cod_out" ]; then
      jq -cn --arg sinal resposta_invalida --arg acao "$acao" --arg natureza "$nat_out" --arg estagio "$estagio_out" --argjson resultado "$out" \
        '{sinal: $sinal, erro: "interromper_e_decidir exige natureza=decisao_humana, estagio=aguardando_decisao e escalada_codigo", acao: $acao, natureza: $natureza, estagio: $estagio, resultado: $resultado}'
      exit 1
    fi
    episodio_efetivo=1
    ;;
  decisao_resolvida)
    if [ -z "$esc_cod_out" ] || { [ -n "$estagio_out" ] && [ "$estagio_out" != "resolvido" ]; }; then
      jq -cn --arg sinal resposta_invalida --arg acao "$acao" --arg estagio "$estagio_out" --argjson resultado "$out" \
        '{sinal: $sinal, erro: "decisao_resolvida exige escalada_codigo e estagio resolvido", acao: $acao, estagio: $estagio, resultado: $resultado}'
      exit 1
    fi
    episodio_efetivo=1
    ;;
esac

# Quando a natureza efetiva difere da solicitada, preserva o episódio efetivo comprovado em ambos os
# sentidos (humano prévio sobre entrada técnica OU técnico prévio sobre entrada humana, inclusive
# corrigir_classe_com_matriz na mesma rodada de redesenho/análise/troca) sem reclassificar.
if [ "$nat_out" != "$NATUREZA" ]; then
  if [ "$episodio_efetivo" -eq 1 ]; then
    episodio_previo=true
    divergencia_natureza=true
  else
    jq -cn --arg sinal resposta_invalida --arg natureza_pedida "$NATUREZA" --arg natureza "$nat_out" --arg acao "$acao" --argjson resultado "$out" \
      '{sinal: $sinal, erro: "natureza retornada diverge da solicitada sem episódio efetivo comprovado", natureza_pedida: $natureza_pedida, natureza: $natureza, acao: $acao, resultado: $resultado}'
    exit 1
  fi
fi

jq -cn \
  --arg sinal "$acao" \
  --arg natureza "$nat_out" \
  --arg estagio "$estagio_out" \
  --argjson episodio_previo_preservado "$episodio_previo" \
  --argjson divergencia_natureza "$divergencia_natureza" \
  --argjson resultado "$out" \
  '{sinal: $sinal, natureza: $natureza, estagio: (if $estagio == "" then null else $estagio end), episodio_previo_preservado: $episodio_previo_preservado, divergencia_natureza: $divergencia_natureza, pendencia_arquivo: null, resultado: $resultado}'
exit 0
