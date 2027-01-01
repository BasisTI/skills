---
name: bw-agentes
description: Localizar e usar segredos do Vaultwarden nos computadores do operador. Use para injetar credenciais por projeto em comandos locais com bw-agentes run, substituir referências a TXT ou orientar a importação interativa. O cofre pessoal fica fora desse fluxo.
---

# Vaultwarden dos agentes

Consulte `bw-agentes status`. Se estiver fechado, peça ao operador que execute `bw-agentes abrir --minutos 480` em terminal privado. Só encerre uma sessão compartilhada a pedido dele. Nunca solicite valores de credenciais, senha mestra, MFA ou sessão na conversa.

## Localizar e executar

1. No repositório, use `bw-agentes buscar pagamentos` ou `bw-agentes listar --ambiente staging`. Fora de um repositório reconhecido ou em caso de dúvida, use `--projeto app-exemplo` com o destino real. A busca automática usa os aliases do `.ai-memory.toml` e do Git. Confira a coleção e o ambiente. A verificação local com `bw-agentes verificar staging-pagamentos-api-token --projeto app-exemplo` confirma disponibilidade no cofre.
2. Use `run` no ambiente do harness para o comando solicitado, com as variáveis que o cliente lê de fato. O exemplo abaixo pressupõe um script local que lê `API_TOKEN`. Substitua o script pelo consumidor real.

```sh
bw-agentes run --env API_TOKEN=app-exemplo/staging-pagamentos-api-token -- python3 consulta.py

bw-agentes run --projeto app-exemplo \
  --env FILA_USER=staging-mensageria-login.username \
  --env FILA_PASSWORD=staging-mensageria-login.password \
  -- python3 diagnostico.py
```

3. Cada `--env` mapeia uma referência. O campo padrão é `.password`, inclusive para token e Client Secret. Use `.username` para usuário ou Client ID. Sem coleção, a ordem normal é projeto e depois compartilhado. Com `coleção/item`, o destino é exato. Não substitua o ambiente. Mantenha as aprovações do harness e confira o efeito antes de repetir uma operação.

Entregue apenas os campos necessários ao consumidor. Evite comandos que exibam ambiente, parâmetros com segredos, depuração HTTP, arquivos temporários, logs de valores e instalação de dependências com credenciais injetadas. O filtro mascara ocorrências literais em stdout e stderr. Um programa pode transmitir, transformar ou persistir os valores.

### Limites desta versão

- Processos com acesso ao socket podem solicitar campos enquanto a sessão estiver aberta. O reforço da proteção do socket fica para uma versão posterior.
- Esta versão mantém o uso direto do wrapper, sem catálogo de ações parametrizadas.

Use a CLI do wrapper. Não consulte `data.json`, o socket diretamente ou o `bw` bruto. A escrita é interativa e reservada ao operador.

## Importação

Para cadastros e migração consulte o [guia do operador](references/operador.md). Manifestos TOML contêm caminhos e seletores, sem valores. Use `bw-agentes admin importar ARQUIVO --validar-local` para validar uma fonte autorizada. A comparação `--dry-run` e a gravação exigem o terminal privado do operador. Preserve a confirmação individual de cada conflito e confira a recuperação dos dados antes de remover uma origem.

## Scripts

| Script | Modo padrão | O que muta |
|---|---|---|
| `scripts/bw-agentes` | Leitura via socket (`status`, `listar`, `buscar`, `verificar`, `run`) | `configurar`, `abrir` e `bloquear` gerenciam estado local em `~/.local/state/bw-agentes/` e o socket da sessão; `admin cadastrar` e `admin importar` gravam itens no Vaultwarden somente em terminal interativo do operador mediante confirmação explícita. |
| `scripts/bw_import.py` | Módulo auxiliar carregado por `scripts/bw-agentes admin importar` | Somente leitura em `--validar-local` e `--dry-run`; cria ou edita Logins no Vaultwarden apenas após confirmação interativa do operador (`criar` para novos e `atualizar` individual por conflito). |
