# OWASP Dependency-Check no Maven

O plugin cruza a árvore de dependências resolvida com o NVD e gera
`target/dependency-check-report.html` (aceita também `XML`, `JSON`, `SARIF` e `GITLAB`).

## Perfil `security-check`

Declare o plugin no perfil `security-check` (nunca solto no `<build>`): CVE nova surge sem
commit, então o scan roda por agendamento semanal no CI (`basis-ci-gitlab`), não em toda MR.

```xml
<profiles>
    <profile>
        <id>security-check</id>
        <build>
            <plugins>
                <plugin>
                    <groupId>org.owasp</groupId>
                    <artifactId>dependency-check-maven</artifactId>
                    <version>${dependency-check-maven.version}</version>
                    <configuration>
                        <nvdApiKeyEnvironmentVariable>NVD_API_KEY</nvdApiKeyEnvironmentVariable>
                        <!-- Desliga analisador .NET: evita falso ERROR em .dll/.exe dentro de node_modules -->
                        <assemblyAnalyzerEnabled>false</assemblyAnalyzerEnabled>
                    </configuration>
                    <executions>
                        <execution>
                            <goals>
                                <goal>check</goal>
                            </goals>
                        </execution>
                    </executions>
                </plugin>
            </plugins>
        </build>
    </profile>
</profiles>
```

Execução manual: `mvn verify -Psecurity-check`.

## Chave NVD e política de falha

- **Chave obrigatória (13.0.0+):** sem `NVD_API_KEY` o goal aborta com
  `NvdApiException: Invalid API Key, length of 0`. Passe via variável de ambiente (nunca valor
  direto em `<nvdApiKey>` no `pom.xml`, que vaza em debug log). Em local, `<nvdApiKey>` no
  `settings.xml` tem precedência sobre a env var.
- **No CI (Dagger hermético):** requer `NVD_API_KEY` visível ao projeto no GitLab e
  `ci-templates` ≥ `v1.14.0` (orchestrator `3.13.0+`), que repassa a chave por flag `env:NVD_API_KEY`.
- **`failBuildOnCVSS` permanece no default (`11`):** política da Basis é não quebrar build por
  CVE; os resultados vão para o badge do projeto, aba Tests da pipeline e webhook opcional. Build
  vermelha sinaliza falha técnica.
- **Cache da base NVD:** o primeiro download baixa ~250 MB (~23 min) em
  `~/.m2/repository/org/owasp/dependency-check-data`. No CI o cache volume é local a cada runner;
  duração alta na segunda execução costuma indicar outro runner, não cache quebrado.

## Ler o relatório

- **Confirme a faixa de versão no NVD (CPE erra):** falsos positivos reais incluem
  `kotlin-stdlib` (CVE do build cache do compilador Kotlin) e `jbig2-imageio` casando com CPE
  `apache:pdfbox`.
- **Agrupe por alavanca de correção (BOM/parent):** quase tudo é transitivo; um bump de BOM
  limpa dezenas de CVEs de uma vez.
- **Releia o relatório após subir o parent:** bump do parent Spring Boot nem sempre corrige
  todas as transitivas (ex.: Tomcat e Netty já exigiram sobrescrever `<tomcat.version>` ou
  property equivalente). Trate o bump do parent como hipótese a verificar no relatório seguinte.
- **Lacunas de cobertura:** Sonatype OSS Index fica desabilitado sem token (achados vêm de NVD,
  CISA KEV e RetireJS), e `package-lock.json` só é avaliado por completo com `node_modules`
  presente.
