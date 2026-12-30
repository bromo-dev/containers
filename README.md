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
| [`ghcr.io/bromo-dev/autoinstrumentation-python`](autoinstrumentation-python) | `python:3.14-slim-bookworm`, `python:3.15-slim-bookworm` | non-root Python with OpenTelemetry auto-instrumentation |

JDK versions: `8`, `17`, `21`, `25`. Platforms: `linux/amd64`, `linux/arm64`.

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

## OpenTelemetry update checks

[Check OpenTelemetry updates](.github/workflows/check-updates.yml) runs hourly from 10:00 to 12:00
and from 14:00 to 22:00 (UTC+8). Manual dispatch from `main` remains available at any time.
It compares stable GitHub releases for the Java
agent and both Bromo extensions, downloads the exact JAR or wheel, and verifies its published SHA-256.
Each component has a separate review PR. A newer version updates the open PR. Closing a PR declines
that version. Merge manually after the image checks pass. Python SDK pins belong to the extension.

Install a GitHub App on this repository with **Contents: write**, **Pull requests: write** and
**Actions: read**. Set the repository variable `OTEL_APP_CLIENT_ID` (or a secret with the same name) and Actions secret
`OTEL_APP_PRIVATE_KEY` (PEM). Enable signature verification on a Feishu group bot and store its URL
and signing key in the Actions secrets `FEISHU_WEBHOOK_URL` and `FEISHU_WEBHOOK_SECRET`.
Keep credentials out of the repository. Pull requests only run offline tests in this workflow.

Checks and PR updates run every day. All Feishu messages, including alerts, follow mainland China's
work calendar (Asia/Shanghai), including weekend makeup days. The workflow refreshes the annual
[holiday-cn](https://github.com/NateScarlet/holiday-cn) calendar daily. If the download fails, it
uses a valid same-year cache or logs a warning and skips notifications until data is available.

Each workday the bot reminds reviewers once per component and target version. After a holiday it
reports only the latest pending version and any failure still present. A newer target on the same
workday gets its own reminder. Failed image checks are reported on the next workday poll. Successful deliveries are marked in
the PR description. Other errors are deduplicated by component and stage using a daily Actions cache.
Failed delivery is retried up to three times, then on the next check. Cache loss or interruption
between delivery and recording may cause a duplicate.

Run from the repository root with Python 3.9+ (standard library only):

```sh
python3 -B scripts/check_updates.py                  # read-only, no PRs or messages
python3 -B -m unittest discover -s test -p 'test_*.py'
```

## License

The files of this repository: [Apache License 2.0](LICENSE). The images contain third-party software
under its own licenses: [NOTICE](NOTICE).
