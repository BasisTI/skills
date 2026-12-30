---
name: basis-java-code-standards
description: >-
  Padrões de código Java da Basis (formatação Spotless/Palantir, JSpecify, exceções,
  data/hora e dinheiro, logging, concorrência, segurança, OWASP Dependency-Check e testes
  JUnit 5/AssertJ/Mockito). Use ao escrever, revisar ou refatorar arquivos `.java`, ao
  configurar Spotless/Sonar ou ao investigar CVE em dependência Java.
---

# Padrões de Código Java

Padrões de codificação para qualquer projeto Java da Basis (pareada com `basis-spring-app` para
stack, configuração e arquitetura).

## 1. Ferramentas e enforcement

- **SonarQube** é o único lint (roda no `check-quality` da MR e nas análises de branch `develop`
  e `main`). Não adicione Checkstyle, SpotBugs ou PMD.
- **Spotless + `palantir-java-format`** é o formatter (120 colunas). Configuração e implantação
  em [`references/spotless.md`](references/spotless.md).
- **Achados do Sonar só após a pipeline da MR:** `sonar analyze` local não executa regras no
  nosso SonarQube Server (Community 25.8). Consulte pela CLI `sonar` (`basis-ci-gitlab`):
  ```bash
  sonar qg status -p <chave> --pull-request <iid>
  sonar list issues -p <chave> --pull-request <iid> [--file <caminho>]
  sonar api get "/api/measures/component_tree?component=<chave>&pullRequest=<iid>&qualifiers=FIL&metricKeys=new_uncovered_lines,new_uncovered_conditions"
  ```
- **`-Xlint:all`** no `maven-compiler-plugin`, sem warnings novos.
- **Todos os módulos do reactor** entram na análise do Sonar (inclusive `-domain`/`-commons`).
- **OWASP Dependency-Check** vive no perfil `security-check` (scan agendado, não bloqueia build).
  Configuração, chave `NVD_API_KEY` e leitura de relatório em
  [`references/owasp-dependency-check.md`](references/owasp-dependency-check.md).

## 2. Formatação e nomes

- Chaves obrigatórias em todo `if`, `else`, `for`, `while`, `switch` e `try` (One True Brace);
  limite de 120 colunas; sem wildcard imports (`import *`).
- Nomes expressam intenção do domínio (`usuariosAtivos`, `PagamentoService`); sem prefixo `I`
  em interfaces e sem sufixo `Impl` quando existe uma única implementação (crie interface apenas
  quando houver mais de uma implementação ou fronteira de teste).
- Booleans leem como afirmação (`ativo`, `temSaldo`, `podeAprovar`); `@Override` sempre que
  sobrescreve.

## 3. Java moderno (LTS vigente)

- Use `record` para DTOs e value objects; `sealed interface` + `switch` expression com pattern
  matching para hierarquias fechadas; text blocks (`"""`) para SQL/JSON/mensagens multi-linha;
  `instanceof` com pattern; `Stream.toList()`, `List.of()`, `Map.of()`.
- Use `var` somente quando o tipo for explícito no lado direito.

## 4. Exceções

- Trate cada exceção **uma única vez**: logar **ou** relançar (nunca ambos). Caso raro de
  exceção ignorada exige comentário justificando.
- Exceções de negócio usam hierarquia do projeto (`<Application>Exception`, nomes específicos
  como `SaldoInsuficienteException`) e sempre aninham a causa original (`throw new PedidoException("...", e)`).
- Capture exceções específicas; `catch (Exception)` só em fronteiras documentadas
  (`@ControllerAdvice`, loop de consumer).
- Em `InterruptedException`, restaure o flag (`Thread.currentThread().interrupt()`) ou propague.
- Inclua contexto útil na mensagem sem dado sensível; não use exceção para fluxo de controle
  esperado (busca opcional).

## 5. Nulidade e imutabilidade (JSpecify)

Spring Boot 4 / Spring Framework 7 usam **JSpecify** (`org.jspecify.annotations.*`).

- Coloque `@NullMarked` no `package-info.java` de cada pacote (inclusive módulos sem Spring como
  `-domain`); anote apenas o que admite nulo com `@Nullable` **no tipo**
  (`@Nullable String buscar()`, `List<@Nullable String>`).
- Declare `org.jspecify:jspecify` explicitamente no `pom.xml` de cada módulo que importa as
  anotações (versão gerenciada pelo BOM do Spring Boot).
- Retorne coleção vazia em vez de `null`; use `Optional` apenas como retorno de método (nunca em
  campo, parâmetro ou coleção) e evite `Optional.get()`.
- Reserve `Objects.requireNonNull` para fronteiras não verificadas pelo compilador (JSON,
  mensagens, banco, API chamada por código sem `@NullMarked`).
- Prefira campos `final`, coleções imutáveis/cópias defensivas (`List.copyOf`) e sobrescreva
  `equals`/`hashCode` sempre juntos.

## 6. Coleções, data/hora e valores monetários

- Sem efeitos colaterais dentro de lambdas (`forEach` mutando estado externo, `peek` para log);
  use `removeIf` ou `Iterator.remove` para remover durante iteração; evite `parallelStream` sem
  medição.
- Use `java.time` (`Instant` em UTC para eventos/auditoria, `LocalDate` para datas de negócio,
  `ZonedDateTime` com `ZoneId` explícito — nunca dependa de `ZoneId.systemDefault()`).
- Dinheiro e valores fiscais em `BigDecimal` criado de `String` (`new BigDecimal("0.1")`), com
  escala e `RoundingMode` explícitos; compare com `compareTo`.

## 7. Logging, concorrência, recursos e segurança

- **Logging:** SLF4J `private static final` por classe, placeholders `{}`, exceção como último
  argumento, MDC para correlação, zero dado sensível/PII.
- **Concorrência:** prefira imutabilidade e `java.util.concurrent` / virtual threads; gerencie
  `ExecutorService` com try-with-resources ou `shutdown()`; trate `Future`; limpe `ThreadLocal`
  em `finally`; documente thread-safety.
- **Recursos/IO:** try-with-resources em todo `AutoCloseable`, `java.nio.file.Path`/`Files`,
  charset explícito (`StandardCharsets.UTF_8`), streaming para arquivos grandes.
- **Segurança:** queries parametrizadas, Bean Validation nas fronteiras, zero segredos no código,
  `SecureRandom` para valores de segurança, hash lento e salgado para senhas (bcrypt/argon2/scrypt),
  parsers XML sem XXE, validação contra path traversal.

## 8. Design e API

- Menor visibilidade possível (`private` → package-private → `public`); injeção de dependência
  exclusivamente por construtor com campos `final`; composição sobre herança; evite parâmetros
  booleanos em APIs públicas (prefira dois métodos nomeados).
- Javadoc em APIs públicas explicando contrato, premissas e exceções (sem repetir assinatura);
  comentários explicam o *porquê*, sem código comentado no repo.

## 9. Testes (JUnit 5 + AssertJ + Mockito)

- Nomeie pelo comportamento (`deveLancarExcecaoQuandoXNulo`), estruture em arrange/act/assert,
  mantenha testes determinísticos (injete `Clock`, sem `Thread.sleep` nem rede externa) e use
  Testcontainers para banco/broker real.
- Em testes de exceção, valide tipo e causa/mensagem (`assertThatThrownBy(...).isInstanceOf(...).hasCauseInstanceOf(...)`).

### Encadear asserções do mesmo `actual` (`java:S5853`)

Dois `assertThat` consecutivos sobre o mesmo valor reprovam o quality gate (`java:S5853`).
Encadeie numa única asserção, usando `.as(...)` quando precisar nomear uma verificação:

```java
assertThat(pagina)
        .contains("Versão " + versao)
        .as("versão fora do link de retomada")
        .doesNotContain("href=\"/retomar\"");
```

Ao editar um arquivo de teste antigo, encadeie as ocorrências dele na mesma passada para não
reprovar na análise da MR. (Hoje o Sonar analisa MRs e também as branches `develop` e `main`;
para consultar ocorrências numa MR:
`sonar api get "/api/issues/search?componentKeys=<chave>&rules=java:S5853&pullRequest=<iid>"`.)

## References

- [`references/spotless.md`](references/spotless.md) — configuração completa do Spotless +
  `palantir-java-format` e roteiro de implantação em projetos existentes.
- [`references/owasp-dependency-check.md`](references/owasp-dependency-check.md) — perfil
  `security-check`, chave `NVD_API_KEY`, política `failBuildOnCVSS` e leitura de relatório.
