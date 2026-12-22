# maven

English | [中文](README.zh-CN.md)

`ghcr.io/bromo-dev/maven:3.9-eclipse-temurin-<jdk>-noble`: the official
[`maven:3.9-eclipse-temurin-<jdk>-noble`](https://hub.docker.com/_/maven) image, for the build stage
of a Java service. Not an official Apache Maven image.

| | |
|---|---|
| Base | `maven:3.9-eclipse-temurin-<jdk>-noble` (Ubuntu 24.04), plus Ubuntu's security updates (`apt-get upgrade` at each build) |
| Maven | `MAVEN_ARGS=--batch-mode --no-transfer-progress --strict-checksums`: CI-friendly output; a dependency whose checksum does not match, or that comes without one, fails the build |
| Credentials | none: repository settings are passed at build time, never baked in |

JDK versions: `8`, `17`, `21`, `25`. Runs as root, like upstream: it is a build stage, never deployed.

## Tags

| Tag | Meaning |
|---|---|
| `3.9-eclipse-temurin-21-noble` | floating: the latest build, with the latest Maven 3.9.x, Temurin and Ubuntu patches |
| `3.9-eclipse-temurin-21-noble-20261207` | fixed: one build, to pin or roll back |

## Use it

```dockerfile
FROM ghcr.io/bromo-dev/maven:3.9-eclipse-temurin-21-noble AS build
WORKDIR /build
COPY . .
RUN mvn clean package -DskipTests

FROM ghcr.io/bromo-dev/eclipse-temurin:21-jre-noble
COPY --from=build /build/target/app.jar /app/app.jar
ENTRYPOINT ["java", "-jar", "/app/app.jar"]
```

## Repository settings and the local repository

The build command is only `mvn clean package -DskipTests`. Maven reads two things from the default
location, `~/.m2` (`/root/.m2` here: the image runs as root), with no flag:

| | Default location | Provided by |
|---|---|---|
| Repository settings (private repository, mirror, credentials) | `/root/.m2/settings.xml` | the CI, at build time; never in the image or the repository |
| Local repository (downloaded dependencies) | `/root/.m2/repository` | a cache kept between builds |

Without settings, Maven uses Maven Central. All the CI has to do is put these two in place.

**Recommended**: mount both. The settings stay out of every layer; the cache lives on the builder.

```dockerfile
FROM ghcr.io/bromo-dev/maven:3.9-eclipse-temurin-21-noble AS build
WORKDIR /build
COPY . .
RUN --mount=type=secret,id=maven_settings,target=/root/.m2/settings.xml,required=false \
    --mount=type=cache,target=/root/.m2/repository \
    mvn clean package -DskipTests
```

```shell
docker build --secret id=maven_settings,env=SETTINGS_XML .    # settings.xml content in $SETTINGS_XML
docker build --secret id=maven_settings,src=settings.xml .    # or from a file
```

**When the CI writes `.m2/` into the build context** (`.m2/settings.xml`, and `.m2/repository` restored
from the CI's cache, as on a Docker-in-Docker runner where a BuildKit cache does not survive the job):
copy it to the default location first. The command stays the same, and while `.m2` is unchanged the
layer is reused.

```dockerfile
FROM ghcr.io/bromo-dev/maven:3.9-eclipse-temurin-21-noble AS build
WORKDIR /build
COPY .m2 /root/.m2
COPY . .
RUN mvn clean package -DskipTests
```

Here the settings, password included, are in the build stage's layers: they never reach the runtime
image, which copies only the jar, but do not push the build stage.

`MAVEN_ARGS` already adds `--batch-mode --no-transfer-progress --strict-checksums`; no need to repeat
them. `-DskipTests` and `-DskipTests=true` are the same.

### A settings.xml without anything company-specific

Settings can read environment variables, so one file works for every environment and can be kept in
a shared repository; only the values come from the CI's secrets:

```xml
<settings>
  <mirrors>
    <mirror>
      <id>private</id>
      <mirrorOf>*</mirrorOf>
      <url>${env.MAVEN_MIRROR_URL}</url>
    </mirror>
  </mirrors>
  <servers>
    <server>
      <id>private</id>
      <username>${env.MAVEN_USERNAME}</username>
      <password>${env.MAVEN_PASSWORD}</password>
    </server>
  </servers>
</settings>
```

The variables must be set where Maven runs (for a mounted file, pass them into the `RUN` step, for
example as secrets with `env=`). An unset one is not an error: Maven keeps `${env.MAVEN_MIRROR_URL}` as
the URL and downloads fail, so use this file only where the variables are set.

## ONBUILD

The `-onbuild` tag packages the service build context and places its JAR at `/app/app.jar` (several: see below).

```dockerfile
FROM ghcr.io/bromo-dev/maven:3.9-eclipse-temurin-21-noble-onbuild AS build
FROM ghcr.io/bromo-dev/eclipse-temurin:21-jre-noble
COPY --from=build /app/app.jar /app/app.jar
ENTRYPOINT ["java", "-jar", "/app/app.jar"]
```

A multi-module project needs no extra configuration: when the root has no JAR of its own, the whole
reactor is built and the executable JARs (with a `Main-Class` in their manifest) among the modules are
used, for example `core/target/river.jar`. Library modules and JARs left by an earlier build are ignored.

| JARs found | Result |
|---|---|
| one | `/app/app.jar` |
| several, with a main one | the main one is `/app/app.jar`; the others are in `/app/` under their own names |
| several, with no main one | all in `/app/` under their own names, no `app.jar` |
| none, or two with the same name in `/app/` | the build fails |

The main JAR is the only Spring Boot application (`Start-Class` in its manifest) or, without any, the only
executable JAR. Two Spring Boot applications are never told apart: select one with `MODULE` or `JAR`.

Build arguments `MODULE`, `MAVEN_GOALS`, and `JAR` select the reactor module (built with the modules it
depends on), the Maven command, and the output JAR glob under that module's `target/` (without `MODULE`,
the root's `target/`, then every module's). Pass private settings as the `maven_settings` build secret
and exclude them from the build context.

## Strict checksums

`--strict-checksums` turns Maven's checksum warning into a failure. If a build fails with
`Checksum validation failed`, the artifact in the repository is corrupted or lacks its `.sha1`: fix it
there (in a proxy repository, delete it from the cache so it is fetched again). Only to unblock a build
meanwhile, override `MAVEN_ARGS` without the flag in that build.
