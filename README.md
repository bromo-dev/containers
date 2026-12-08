# containers

English | [中文](README.zh-CN.md)

Container images for Java and Python services, published to the GitHub Container Registry. Each one is named and
tagged after the official image it is built from, so switching is a change of prefix only:

```dockerfile
FROM eclipse-temurin:21-jre-noble                    # before
FROM ghcr.io/bromo-dev/eclipse-temurin:21-jre-noble  # after: same tag
```

| Image | Built from | Adds |
|---|---|---|
| [`ghcr.io/bromo-dev/eclipse-temurin`](eclipse-temurin) | `eclipse-temurin:<jdk>-jre-noble` | Ubuntu security updates, a non-root user, a JVM baseline, and the OpenTelemetry Java agent with [bromo-otel-java-extension](https://github.com/bromo-dev/bromo-otel-extensions), on for context propagation only |
| [`ghcr.io/bromo-dev/maven`](maven) | `maven:3.9-eclipse-temurin-<jdk>-noble` | Ubuntu security updates, strict checksums |
| [`ghcr.io/bromo-dev/autoinstrumentation-java`](autoinstrumentation-java) | the OpenTelemetry Java agent release (as the [OpenTelemetry Operator's image](https://github.com/open-telemetry/opentelemetry-operator)) | bromo-otel-java-extension, next to the agent in `/otel` |
| [`ghcr.io/bromo-dev/autoinstrumentation-python`](autoinstrumentation-python) | `python:<version>-slim-bookworm` | non-root Python with OpenTelemetry auto-instrumentation |
| [`ghcr.io/bromo-dev/uvicorn-gunicorn-fastapi`](autoinstrumentation-python) | `tiangolo/uvicorn-gunicorn-fastapi:python<version>` | OpenTelemetry auto-instrumentation, with the upstream startup script |

JDK versions: `17`, `21`, `25`. Platforms: `linux/amd64`, `linux/arm64`.

**Not official images.** They are built from, but are not, the official images of Eclipse Temurin,
Apache Maven and OpenTelemetry, and are not endorsed by those projects (see [NOTICE](NOTICE) for the
trademarks).

## Tags

| Tag | Meaning | Use it for |
|---|---|---|
| `21-jre-noble` | floating: upstream's tag, the latest build | Dockerfiles: each rebuild takes the latest patches |
| `21-jre-noble-20261207` | fixed: one build, by date | pinning, or rolling back after a bad patch |

Every image is rebuilt weekly from its upstream, and scanned for vulnerabilities before it is pushed,
so a floating tag does not lag behind upstream patches for long. The exact versions inside are in each
image's `org.opencontainers.image.description` label.

## A Java service

```dockerfile
FROM ghcr.io/bromo-dev/maven:3.9-eclipse-temurin-21-noble AS build
WORKDIR /build
COPY . .
RUN mvn clean package -DskipTests

FROM ghcr.io/bromo-dev/eclipse-temurin:21-jre-noble
COPY --from=build /build/target/app.jar /app/app.jar
ENTRYPOINT ["java", "-jar", "/app/app.jar"]
```

The service propagates `traceparent` and `x-request-id` to the services it calls, with no code change
and nothing exported. Exporting, the JVM baseline and its overrides: [eclipse-temurin](eclipse-temurin).
Use the [Maven ONBUILD variant](maven#onbuild) to package the build context into `/app/app.jar`.
Python images and deployment configuration are in [autoinstrumentation-python](autoinstrumentation-python).

## Verify an image

Each image carries a provenance attestation and an SBOM:

```shell
docker buildx imagetools inspect ghcr.io/bromo-dev/eclipse-temurin:21-jre-noble --format '{{json .Provenance}}'
docker buildx imagetools inspect ghcr.io/bromo-dev/eclipse-temurin:21-jre-noble --format '{{json .SBOM}}'
```

## Build

```shell
docker buildx bake --load              # Java targets, for this machine
docker buildx bake --load python       # Python targets, using the pinned wheel
docker buildx bake --load eclipse-temurin-21
test/smoke.sh 21                       # check what was built
```

The images, versions, checksums and tags are all in [`docker-bake.hcl`](docker-bake.hcl). To upgrade the
OpenTelemetry agent or the extension, change its version and SHA-256 there.
The Java group and each Python variant pass the vulnerability gate independently before publishing.
See [Python builds](autoinstrumentation-python#build) to test a wheel from a local extension checkout.

## License

The files of this repository: [Apache License 2.0](LICENSE). The images contain third-party software
under its own licenses: [NOTICE](NOTICE).
