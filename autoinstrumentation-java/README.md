# autoinstrumentation-java

`ghcr.io/bromo-dev/autoinstrumentation-java:<agent version>`: the
[OpenTelemetry Java agent](https://github.com/open-telemetry/opentelemetry-java-instrumentation) and
[bromo-otel-java-extension](https://github.com/bromo-dev/bromo-otel-extensions), in `/otel`, nothing
else. Named and tagged after the OpenTelemetry Operator's image of the agent. Not an official
OpenTelemetry image.

| File | From |
|---|---|
| `/otel/opentelemetry-javaagent.jar` | the agent's GitHub release |
| `/otel/bromo-otel-java-extension.jar` | the extension's GitHub release `java/v<version>` |

Both are downloaded at build time and checked against a pinned SHA-256: a different file fails the
build. The versions and checksums are in [`docker-bake.hcl`](../docker-bake.hcl); the extension's
version is also in the image label `dev.bromo.otel.extension.version`.

## Tags

| Tag | Meaning |
|---|---|
| `2.34.0` | the agent version; rebuilt when the extension changes |
| `2.34.0-20261207` | fixed: one build |

## Use it

An image to copy from, never one to run (it has no shell, nothing but the two jars):

```dockerfile
FROM eclipse-temurin:21-jre-noble
COPY --from=ghcr.io/bromo-dev/autoinstrumentation-java:2.34.0 /otel /otel
ENV JAVA_TOOL_OPTIONS="-javaagent:/otel/opentelemetry-javaagent.jar" \
    OTEL_JAVAAGENT_EXTENSIONS=/otel/bromo-otel-java-extension.jar \
    OTEL_PROPAGATORS=tracecontext,xrequestid
```

[`ghcr.io/bromo-dev/eclipse-temurin`](../eclipse-temurin) already does this, with the settings it
needs.
