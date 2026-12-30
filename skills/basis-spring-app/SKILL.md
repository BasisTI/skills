---
name: basis-spring-app
description: >-
  Padrões da Basis para aplicações Spring: Java LTS, Maven, Spring Boot, Spring Modulith,
  configuração `application.*`, PostgreSQL + Flyway, RabbitMQ (Spring Cloud Stream), Keycloak
  OIDC, Actuator, logging/banner, Docker Compose local e testes Modulith/Testcontainers. Use
  ao criar, estender ou refatorar apps Spring. Pareada com `basis-java-code-standards`,
  `basis-web-frontend`, `basis-multi-tenant`, `basis-sgo-jira` e `basis-k8s-deploy`.
---

# Basis Spring Application

Padrões de desenvolvimento de apps Spring na Basis. Assuntos especializados moram nas skills
pareadas: código Java (`basis-java-code-standards`), UI Thymeleaf/HTMX/Tailwind (`basis-web-frontend`),
multi-tenant/RLS (`basis-multi-tenant`), SGO/Jira (`basis-sgo-jira`) e K8s/ArgoCD (`basis-k8s-deploy`).

## 1. Stack padrão

- **Java:** LTS mais recente; **Build:** Maven (nunca Gradle).
- **Spring Boot & Modulith:** versões estáveis mais recentes (referência atual mantida em
  [`references/pom-skeleton.md`](references/pom-skeleton.md)).
- **Banco e migrações:** PostgreSQL 17 + Flyway obrigatório; **Spring Data JDBC** preferido sobre JPA.
- **Mensageria:** RabbitMQ via Spring Cloud Stream (bindings funcionais).
- **Web (quando aplicável):** Thymeleaf + HTMX + Tailwind v4 + DaisyUI 5 (ou Angular quando SPA).
- **Auth:** Keycloak (realm `basis`, OIDC, registration `keycloak`, client roles).
- **Observabilidade:** Spring Boot Actuator obrigatório (probes K8s).
- **Dev local:** `compose.yaml` com Postgres + RabbitMQ + Keycloak no mesmo Postgres, profile `dev`
  pronto para rodar sem editar config.

## 2. Esqueleto Maven

Multi-módulo (`<app>-domain`, `<app>-core`) quando aplicável, com parent pom, Modulith BOM,
`spring-boot-maven-plugin`, `jib-maven-plugin` (CalVer via CI) e `frontend-maven-plugin`
(quando houver UI). Não fixe versões que o parent Spring Boot já gerencia (`failsafe`,
`testcontainers-bom`, etc.). Esqueleto completo em [`references/pom-skeleton.md`](references/pom-skeleton.md).

## 3. Configuração (`application.*`)

- **Apenas dois profiles de ambiente: `dev` e `prod`.** Staging e produção rodam o mesmo profile
  `prod`; diferenças de ambiente entram via overlay Kustomize (env vars/secrets). Profiles extras
  são apenas de recurso (`test`, `tls`, `sgo`, `spike`).
- **Prefixo único `application.*` ← `APPLICATION_*`** via Spring relaxed binding (`record`
  imutável com `@ConfigurationProperties` + Bean Validation).
- Omita `${ENV_VAR}` redundante no YAML, defaults do Spring e blocos de tecnologia não usada.
  Confirme config nova pelo efeito (`/actuator/env`, log do Flyway, banner), nunca só pela linha
  no YAML (chave indentada sob o pai errado é ignorada sem erro).
- Detalhes em [`references/configuration-properties.md`](references/configuration-properties.md).

## 4. Banco, Flyway e transações

- **Flyway é a única fonte de verdade do schema:** `db/migration`, naming
  `V<timestamp>_<ref>__<descricao_snake>.sql` (mesmo comprimento de timestamp do histórico do
  projeto; detalhe em [`references/flyway-modulith-notes.md`](references/flyway-modulith-notes.md)).
- **Desligue o DDL automático do Modulith desde o 1º commit:**
  `spring.modulith.events.jdbc.schema-initialization.enabled: false` (crie `event_publication` via Flyway).
- **Migrações por módulo (Modulith 2.0+):** adote em projetos novos; projetos existentes mantêm
  o layout atual. Nomeie a migration-modelo no `AGENTS.md`.
- **Usuários Postgres:** em prod/staging usamos os sufixos padrão do Zalando Postgres: `_owner`
  (Flyway) e `_writer` (aplicação). Em app multi-tenant, veja `basis-multi-tenant`.
- **Transações:** anote a classe de serviço com `@Transactional(readOnly = true)` e coloque
  `@Transactional` explícito apenas nos métodos de escrita (guarda-corpo contra escrita acidental
  e pré-requisito para routing primário/réplica).

## 5. Mensageria (Spring Cloud Stream + RabbitMQ)

- Bindings funcionais (`<name>-in-0` / `<name>-out-0`) e `group` obrigatório.
- **Um único dono da topologia:**
  - **Staging/prod (K8s dono):** CRDs RabbitMQ com Queue limpa + **Policy** para DLX/routing-key/TTL
    (`basis-k8s-deploy/references/rabbitmq-topology-pattern.md`); no Spring,
    `spring.cloud.stream.rabbit.default.consumer.bind-queue: false` e `auto-bind-dlq: false`.
  - **Dev local (SCS dono):** `bind-queue: true` e `auto-bind-dlq: true` em `application-dev.yml`.
- Detalhes e retry/DLQ em [`references/scs-rabbitmq.md`](references/scs-rabbitmq.md).

## 6. Web, autenticação, Actuator e logging

- **Web:** siga `basis-web-frontend` (`layout.html`, `templates/error.html` obrigatório com
  whitelabel desligado, temas `basis-interno`/`basis-publico`). Em apps que servem HTML/HTMX,
  use `@ControllerAdvice` de view (nunca `@RestControllerAdvice` global, que injeta JSON no DOM);
  em apps mistas, restrinja `@RestControllerAdvice` por `basePackages`. Prefira exceção própria
  mapeada no handler global a anotações de opt-out espalhadas.
- **Keycloak OIDC:** registration `keycloak`, issuer `https://sso.apps.basis.com.br/realms/basis`,
  autorização por client roles (`<APP>_USER`, `<APP>_ADMIN`) mapeadas de
  `resource_access.<clientId>.roles`, `/actuator/health/**` e estáticos (`/fonts/**`, `/css/**`,
  `/js/**`, `/images/**`) em `permitAll()`. Ver [`references/keycloak-oidc.md`](references/keycloak-oidc.md).
- **Actuator:** obrigatório para probes K8s (`/actuator/health/liveness` vs `/readiness`); ver
  [`references/actuator.md`](references/actuator.md).
- **Logging e banner:** banner de startup obrigatório (lendo `local.server.port` e profiles do
  `Environment`); `DEBUG` obrigatório nos pontos de entrada (controller, consumer, `@Scheduled`,
  listener, webhook) e início/fim de processamentos complexos. Ver [`references/logging-e-banner.md`](references/logging-e-banner.md).

## 7. Ambiente local e testes

- **Dev local:** `docker compose up -d` → `./mvnw spring-boot:run -Dspring-boot.run.profiles=dev`
  sem editar config. Keycloak roda no mesmo Postgres da app (`docker/postgres/init.sql`), realm
  importado de `./docker/keycloak` (partindo de [`references/basis-realm-dev.json`](references/basis-realm-dev.json);
  nunca commitar export cru). Não adicione `spring-boot-docker-compose` ao classpath (sobrescreve
  `spring.datasource.*`). Ao recriar migrations em dev, rode `./mvnw clean` junto com
  `docker compose down -v`. Ver [`references/local-dev-compose.md`](references/local-dev-compose.md).
- **Testes:** Mockito para unitários; Testcontainers (`*IT.java` fora de pacotes de produção para
  não disparar Docker em testes ArchUnit) para persistência/broker real; `ApplicationModules.of(...).verify()`
  e `Documenter` obrigatórios quando usar Modulith. Ver [`references/modulith-tests.md`](references/modulith-tests.md).

## References

- [`references/pom-skeleton.md`](references/pom-skeleton.md) — parent pom, versões atuais (Spring Boot / Modulith), Jib e `frontend-maven-plugin`.
- [`references/configuration-properties.md`](references/configuration-properties.md) — `application.*`, relaxed binding, profiles e anti-padrões.
- [`references/flyway-modulith-notes.md`](references/flyway-modulith-notes.md) — naming de migrations, `event_publication` e migrações por módulo.
- [`references/scs-rabbitmq.md`](references/scs-rabbitmq.md) — bindings funcionais, K8s vs SCS, retry e DLQ.
- [`references/keycloak-oidc.md`](references/keycloak-oidc.md) — SecurityConfig, client roles e `OidcUserService`.
- [`references/actuator.md`](references/actuator.md) — liveness/readiness e Prometheus.
- [`references/logging-e-banner.md`](references/logging-e-banner.md) — banner de startup e `DEBUG` em entry points.
- [`references/local-dev-compose.md`](references/local-dev-compose.md) — `compose.yaml`, `init.sql`, `application-dev.yml` e Keycloak local.
- [`references/basis-realm-dev.json`](references/basis-realm-dev.json) — template mínimo de realm `basis` para dev.
- [`references/modulith-tests.md`](references/modulith-tests.md) — `ApplicationModules.verify()`, `Documenter` e `@ApplicationModuleTest`.
