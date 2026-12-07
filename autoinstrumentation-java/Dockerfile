# syntax=docker/dockerfile:1

# The OpenTelemetry Java agent and bromo-otel-java-extension under /otel, nothing else: an image to copy
# from, never one to run. Named and tagged after the OpenTelemetry Operator's image of the agent
# (ghcr.io/open-telemetry/opentelemetry-operator/autoinstrumentation-java), its tag the agent version.
#
#   COPY --from=ghcr.io/bromo-dev/autoinstrumentation-java:2.34.0 /otel /otel
#
# Both jars come straight from their GitHub releases, each checked against a pinned SHA-256: a different
# file fails the build. The versions and checksums are in docker-bake.hcl.

FROM scratch

ARG AGENT_VERSION
ARG AGENT_SHA256
ARG EXTENSION_VERSION
ARG EXTENSION_SHA256

# Readable by any user: services running as non-root load them.
ADD --chmod=0644 --checksum=sha256:${AGENT_SHA256} \
    https://github.com/open-telemetry/opentelemetry-java-instrumentation/releases/download/v${AGENT_VERSION}/opentelemetry-javaagent.jar \
    /otel/opentelemetry-javaagent.jar
ADD --chmod=0644 --checksum=sha256:${EXTENSION_SHA256} \
    https://github.com/bromo-dev/bromo-otel-extensions/releases/download/java%2Fv${EXTENSION_VERSION}/bromo-otel-java-extension-${EXTENSION_VERSION}.jar \
    /otel/bromo-otel-java-extension.jar

LABEL org.opencontainers.image.title="autoinstrumentation-java" \
      org.opencontainers.image.version="${AGENT_VERSION}" \
      org.opencontainers.image.description="Not an official OpenTelemetry image. The OpenTelemetry Java agent ${AGENT_VERSION} and bromo-otel-java-extension ${EXTENSION_VERSION} in /otel, to copy from" \
      dev.bromo.otel.agent.version="${AGENT_VERSION}" \
      dev.bromo.otel.extension.version="${EXTENSION_VERSION}"
