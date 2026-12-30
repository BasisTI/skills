# Spotless + palantir-java-format

O formatter padrão da Basis é **palantir-java-format** (120 colunas fixas; `google-java-format`
trava em 100 colunas e não atende o padrão). Além de 120 colunas, o Palantir quebra cadeias de
método quando o último `.` passa da coluna 80 (comportamento fixo, intencional para revisão).

## Configuração no `pom.xml`

```xml
<properties>
  <spotless.version>3.10.1</spotless.version>
  <palantir.version>2.97.0</palantir.version>
</properties>

<plugin>
  <groupId>com.diffplug.spotless</groupId>
  <artifactId>spotless-maven-plugin</artifactId>
  <version>${spotless.version}</version>
  <configuration>
    <formats>
      <!-- Só arquivos fora do bloco <java> -->
      <format>
        <includes>
          <include>src/main/resources/templates/**/*.html</include>
          <include>*.md</include>
        </includes>
        <trimTrailingWhitespace/>
        <endWithNewline/>
      </format>
    </formats>

    <java>
      <!-- Default já cobre src/main/java/**/*.java e src/test/java/**/*.java -->
      <importOrder/>
      <removeUnusedImports/>
      <expandWildcardImports/>
      <!-- Trocar para <forbidWildcardImports/> quando a base estiver estável -->
      <shortenFullyQualifiedTypes/>

      <palantirJavaFormat>
        <version>${palantir.version}</version>
        <style>PALANTIR</style>
      </palantirJavaFormat>

      <!-- Sempre DEPOIS do formatter -->
      <formatAnnotations/>
    </java>
  </configuration>

  <executions>
    <execution>
      <goals><goal>check</goal></goals>
      <phase>verify</phase>
    </execution>
  </executions>
</plugin>
```

Armadilhas comuns:
- Omitir `<includes>` dentro de `<java>` (o default já cobre `main` e `test`; `<include>.java</include>` casa um arquivo literalmente chamado `.java`).
- Manter `.java` fora do bloco `<format>` genérico para evitar conflito com `<java>`.
- Colocar `<formatAnnotations/>` **após** `<palantirJavaFormat>`.

## Implantação em projeto existente

`palantir-java-format` reformata o arquivo inteiro. Ordem recomendada para implantação global:

1. Mergear ou fechar MRs abertas antes.
2. Rodar `mvn spotless:apply` e commitar **apenas formatação**, sem lógica junto.
3. Registrar o SHA em `.git-blame-ignore-revs` na raiz e orientar o time a configurar
   `git config blame.ignoreRevsFile .git-blame-ignore-revs`.
4. **Redefinir a baseline de new code no SonarQube** logo após o merge: o commit de
   reformatação move o `git blame` e faz toda a base legada cair no período de *new code*.

Alternativa incremental (sem commit global): `<ratchetFrom>origin/develop</ratchetFrom>` cobra
apenas arquivos tocados desde a `develop`.
