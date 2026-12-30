---
name: basis-multi-tenant
description: >-
  Isolamento multi-tenant em tabela única (`tenant_id`) com PostgreSQL Row Level Security (RLS)
  e chave primária composta `(tenant_id, id)`. Use ao criar tabelas com `tenant_id`, revisar
  endpoints que recebem `tenantId`, investigar `SELECT` vazio ou vazamento cross-tenant.
  Prefira à `basis-spring-app` quando o problema envolver isolamento entre clientes.
---

# Multi-tenant single-table com RLS

Modelo padrão da Basis: **tabela única** com coluna `tenant_id` e isolamento garantido no
PostgreSQL via **Row Level Security (RLS)**. Filtro por tenant na aplicação é verificação
secundária; RLS é o isolamento real — e falha em silêncio quando mal configurada.

## 1. Duas roles separadas (a role da app não pode ser dona)

O PostgreSQL **não aplica RLS ao dono da tabela nem a superuser** — sem erro, devolvendo todos
os tenants. Use duas roles com os sufixos padrão do Zalando Postgres:

| Role | Uso | Dona? | Superuser? |
|---|---|---|---|
| `<app>_owner` | Flyway, migrations, manutenção | Sim | Irrelevante |
| `<app>_writer` | Aplicação em runtime | **Não** | **Não** (`rolsuper = f`) |

Em dev local, para replicar prod/staging e testar RLS, crie as mesmas duas roles em
`docker/postgres/init.sql`. Conceda `GRANT` + `ALTER DEFAULT PRIVILEGES` na migration de
baseline. `FORCE ROW LEVEL SECURITY` é defesa em profundidade, nunca substituto da role não-dona.

## 2. Policies com `missing_ok` e cuidado com pré-autenticação

```sql
CREATE POLICY tenant_isolation_<tabela> ON <tabela>
    USING (tenant_id = NULLIF(current_setting('app.current_tenant', true), '')::bigint);
```

- **`missing_ok = true` + `NULLIF(..., '')` são obrigatórios:** sem eles, `current_setting`
  lança erro de SQL quando a variável está indefinida (ex.: fluxo de login). Com eles, retorna
  zero linhas sem exceção.
- **Inspecione o predicado, não a contagem de policies:** `USING (true)` conta como policy e
  não isola. Tabelas de ligação precisam carregar `tenant_id` na FK composta para ter predicado.
- **Policy pré-autenticação (`IS NULL`):** policies permissivas somam por **OR**, então um
  método sem contexto passa a enxergar tudo em silêncio. Restrinja a `FOR SELECT` apenas nas
  tabelas de login, considere `AS RESTRICTIVE` para o predicado de tenant e documente no `AGENTS.md`.

Detalhes da mecânica Postgres (`USING` vs `WITH CHECK`, `ALTER DEFAULT PRIVILEGES`) em
[`references/rls-postgres.md`](references/rls-postgres.md).

## 3. Contexto transaction-local (`@Transactional` obrigatório)

```java
jdbcTemplate.queryForObject("SELECT set_config('app.current_tenant', ?, true)", String.class, tenantId);
```

`is_local = true` vincula o valor à transação atual. Sem transação aberta, o `set_config`
evapora no próprio statement e o `SELECT` seguinte volta vazio (ou vaza tudo em tabela com
policy pré-autenticação). Use `@Transactional(readOnly = true)` na classe de serviço e
`@Transactional` explícito nas escritas (`basis-spring-app` §4).

## 4. Migrations, `FORCE` e tabelas de infraestrutura

- **Nomeie a migration-modelo no `AGENTS.md`** (nunca copie "a mais recente" sem conferir RLS)
  e mantenha um teste de integração que varre `pg_class`/`pg_policies` garantindo `relrowsecurity`
  e `relforcerowsecurity` verdadeiros para **toda** tabela com coluna `tenant_id`.
- **Tabelas de infraestrutura com `tenant_id`** (ex.: `event_publication` do Modulith): a
  decisão de excluir da RLS deve ser justificada pelo **conteúdo** (ex.: payload contém apenas
  IDs, sem PII/dados sensíveis), nunca apenas pelo rótulo "é infraestrutura".
- **Ordem do `FORCE` em baseline com seed:**
  1. `V<ts>0__baseline_schema.sql` (DDL, `GRANT`, `ENABLE RLS` + policies)
  2. `V<ts>1__seed_dados_iniciais.sql` (DML antes do `FORCE`)
  3. `V<ts>2__force_row_level_security.sql` (`FORCE ROW LEVEL SECURITY`)
- Toda migration futura com DML em tabela com `FORCE` precisa chamar
  `SELECT set_config('app.current_tenant', '<id>', false);` antes do `INSERT`/`UPDATE`.

## 5. Chave primária composta `(tenant_id, id)`

`PRIMARY KEY (tenant_id, id)` com `@Id @Embedded.Nullable` em `record TenantAwareId(Long tenantId, Long id)`
no Spring Data JDBC 4 elimina a classe de bug "esqueci de filtrar por tenant" na assinatura do
repositório (`WHERE tenant_id = ? AND id = ?`), dispensando índice extra em `(id)`.

- Para minimizar impacto em migração existente, delegue `getTenantId()`/`setId()`/`setTenantId()`
  na superclasse e renomeie apenas o getter do id cru (`getIdValue()`).
- **Pré-requisito antes de migrar:** testes de integração com Testcontainers (suíte unitária com
  repositório mockado não exercita ORM nem RLS).
- Roteiro completo, `Persistable`, `BeforeConvertCallback`, MapStruct e armadilhas em
  [`references/chave-composta.md`](references/chave-composta.md).

## 6. Tenant sempre do token

Trate qualquer `tenantId` vindo do cliente (path, query, DTO) como entrada hostil: o tenant
vem exclusivamente do token autenticado. Endpoint que receber `tenantId` indevido deve responder
`403` (não `[]`). Não duplique `current_setting(...)` em `@Query` de repositório.

## 7. Provar o isolamento

```bash
scripts/verificar-isolamento.sh <container> <db> <role-owner> <role-writer>
```

Confirma numa passada: role da app não é dona nem superuser, e toda tabela com `tenant_id` tem
RLS habilitada, forçada e com policy. Em seguida, valide manualmente em duas sessões `psql`:
1. Sem `app.current_tenant` → 0 linhas, sem erro.
2. `SET app.current_tenant='1'` → apenas tenant 1; pedido ao tenant 2 → 0 linhas.
3. `INSERT` com `tenant_id` alheio → `new row violates row-level security policy`.

Para confirmar se o predicado de tenant entrou na query (e não só na policy), inspecione o SQL
gerado (`WHERE id = $1 AND tenant_id = $2`). Em dev local, não use `spring-boot-docker-compose`
no classpath (ele sobrescreve `spring.datasource.*` e impede conectar com `<app>_writer`).

## Assinatura — sintoma e causa

| Sintoma | Causa |
|---|---|
| Policies existem no `\d`, mas vazam todos os tenants | App conecta como dona (`_owner`) ou superuser |
| `SELECT` volta vazio com dado existente e tenant certo | Método sem `@Transactional` (`set_config` evaporou) |
| Erro 400 de SQL no login / pré-autenticação | `current_setting` sem `missing_ok = true` |
| `INSERT` do Flyway rejeitado por policy | DML após `FORCE` sem `set_config(..., false)` |
| Tabela com policy continua vazando | Policy `USING (true)` ou policy pré-auth permissiva somando por OR |

## Scripts e References

- [`scripts/verificar-isolamento.sh`](scripts/verificar-isolamento.sh) — somente leitura; reconcilia role, ownership, superuser, RLS e policies.
- [`references/rls-postgres.md`](references/rls-postgres.md) — mecânica de RLS no Postgres (`USING` vs `WITH CHECK`, `GRANT`, limites).
- [`references/chave-composta.md`](references/chave-composta.md) — id composto no Spring Data JDBC, `Persistable`, mappers e armadilhas.
