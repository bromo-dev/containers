# maven

`ghcr.io/bromo-dev/maven:3.9-eclipse-temurin-<jdk>-noble`: the official
[`maven:3.9-eclipse-temurin-<jdk>-noble`](https://hub.docker.com/_/maven) image, for the build stage
of a Java service. Not an official Apache Maven image.

| | |
|---|---|
| Base | `maven:3.9-eclipse-temurin-<jdk>-noble` (Ubuntu 24.04), plus Ubuntu's security updates (`apt-get upgrade` at each build) |
| Maven | `MAVEN_ARGS=--batch-mode --no-transfer-progress --strict-checksums`: CI-friendly output; a dependency whose checksum does not match, or that comes without one, fails the build |
| Credentials | none: repository settings are passed at build time, never baked in |

JDK versions: `17`, `21`, `25`. Runs as root, like upstream: it is a build stage, never deployed.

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

With a private repository, pass its settings as a build secret: the password stays out of every
layer, and the local repository is cached between builds:

```dockerfile
RUN --mount=type=secret,id=maven_settings,target=/root/.m2/settings.xml \
    --mount=type=cache,target=/root/.m2/repository \
    mvn clean package -DskipTests
```

with `docker build --secret id=maven_settings,src=settings.xml …`.

## ONBUILD

The `-onbuild` tag packages the service build context and places its JAR at `/app/app.jar`.

```dockerfile
FROM ghcr.io/bromo-dev/maven:3.9-eclipse-temurin-21-noble-onbuild AS build
FROM ghcr.io/bromo-dev/eclipse-temurin:21-jre-noble
COPY --from=build /app/app.jar /app/app.jar
ENTRYPOINT ["java", "-jar", "/app/app.jar"]
```

Build arguments `MODULE`, `MAVEN_GOALS`, and `JAR` select the reactor module, Maven command, and the
output JAR glob under that module's `target/`. Pass private settings as the `maven_settings` build
secret and exclude them from the build context.

## Strict checksums

`--strict-checksums` turns Maven's checksum warning into a failure. If a build fails with
`Checksum validation failed`, the artifact in the repository is corrupted or lacks its `.sha1`: fix it
there (in a proxy repository, delete it from the cache so it is fetched again). Only to unblock a build
meanwhile, override `MAVEN_ARGS` without the flag in that build.
