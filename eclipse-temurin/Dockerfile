# syntax=docker/dockerfile:1

# The official eclipse-temurin JRE image, made ready to run a Java service: Ubuntu's latest security
# updates, a non-root user, a JVM baseline, and the OpenTelemetry Java agent with bromo-otel-java-extension
# in /otel. Named and tagged after it: ghcr.io/bromo-dev/eclipse-temurin:21-jre-noble is
# eclipse-temurin:21-jre-noble plus the changes below. One Dockerfile for every JDK version
# (docker-bake.hcl); rebuilt weekly, so the floating tag picks up Temurin and Ubuntu patches.
#
#   FROM ghcr.io/bromo-dev/eclipse-temurin:21-jre-noble
#
# /otel comes from the build context `otel`: docker-bake.hcl points it at the autoinstrumentation-java
# image of the same build. Built alone:
#   docker build --build-context otel=docker-image://ghcr.io/bromo-dev/autoinstrumentation-java:2.34.0 .

ARG JDK_VERSION=21
FROM eclipse-temurin:${JDK_VERSION}-jre-noble
ARG JDK_VERSION
ARG AGENT_VERSION

# Ubuntu's security updates, which the upstream image may not have yet. BUILD_DATE, passed by CI,
# changes every day: it invalidates this layer's cache, so a rebuild runs the upgrade again instead of
# reusing last week's result.
ARG BUILD_DATE
RUN apt-get update \
    && DEBIAN_FRONTEND=noninteractive apt-get upgrade -y --no-install-recommends \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/*

# A fixed numeric id, so Kubernetes' runAsNonRoot can verify it. /app and the jar a service copies into
# it belong to root: the process can read its code but not replace it. It writes only to /app/logs
# (relative logs/ from the working directory) and /tmp.
RUN groupadd --system --gid 10001 app \
    && useradd --system --uid 10001 --gid app --home-dir /app --no-create-home app \
    && mkdir -m 0755 /app \
    && mkdir -m 0750 /app/logs && chown app:app /app/logs

# The JVM configuration (jvm/, see README.md):
#   the baseline, for every service
#     jvm/defaults.args        JVM options, through JDK_JAVA_OPTIONS or java8.sh: a deployment's JAVA_TOOL_OPTIONS
#                              cannot change them
#     jvm/security.properties  security properties, appended to the JDK's java.security: no environment
#                              variable changes them
#   the service's one way to customize: empty here, replaced by the service (COPY or a mount)
#     /etc/java/service.args       JVM options, read after defaults.args: may override the baseline
#     /etc/java/service.security   security properties, loaded on top, key by key
#   emergency only: _JAVA_OPTIONS, above everything including the service's files and command line.
#     No file form, so it is written here (uncomment and fill; see README.md, "Emergency"):
# ENV _JAVA_OPTIONS="-Dsome.property=value"
# The directory first: COPY --chmod would give a directory it creates the files' mode, 0644, which the
# service's user could not enter.
RUN mkdir -m 0755 /etc/java
# Owned by root, readable by everyone: the service loads the jars but cannot change them.
COPY --from=otel /otel /otel
COPY --chmod=0644 jvm/defaults.args jvm/security.properties jvm/service.args jvm/service.security /etc/java/
# Also removes tools no service needs at runtime: a file server, a script runner, an RMI registry.
RUN --mount=type=bind,source=java8.sh,target=/tmp/java8.sh \
    set -eu; \
    security_dir="${JAVA_HOME}/conf/security"; \
    if [ "${JDK_VERSION}" = 8 ]; then \
        security_dir="${JAVA_HOME}/lib/security"; \
        mv "${JAVA_HOME}/bin/java" "${JAVA_HOME}/bin/java.real"; \
        install -m 0755 /tmp/java8.sh "${JAVA_HOME}/bin/java"; \
    fi; \
    test -f "${security_dir}/java.security" \
    && cat /etc/java/security.properties >> "${security_dir}/java.security" \
    && rm -f "${JAVA_HOME}/bin/jwebserver" "${JAVA_HOME}/bin/jrunscript" "${JAVA_HOME}/bin/rmiregistry"
ENV JDK_JAVA_OPTIONS="@/etc/java/defaults.args @/etc/java/service.args"
# The OpenTelemetry agent is on (-javaagent in jvm/defaults.args): it propagates traceparent and
# x-request-id, and exports nothing until told to. Environment variables, not -D options, so a
# deployment's variable of the same name replaces each one (to export: OTEL_TRACES_EXPORTER=otlp and
# OTEL_EXPORTER_OTLP_ENDPOINT). Off: OTEL_JAVAAGENT_ENABLED=false.
ENV OTEL_JAVAAGENT_EXTENSIONS=/otel/bromo-otel-java-extension.jar \
    OTEL_PROPAGATORS=tracecontext,xrequestid \
    OTEL_INSTRUMENTATION_LOGBACK_MDC_ADD_BAGGAGE=true \
    OTEL_TRACES_EXPORTER=none \
    OTEL_METRICS_EXPORTER=none \
    OTEL_LOGS_EXPORTER=none
# A mistyped option, or a file the service's user cannot read, fails here, in the image build, instead
# of in every service at startup. A service checks its own files the same way.
RUN java -version && setpriv --reuid=10001 --regid=10001 --clear-groups java -version

WORKDIR /app
USER 10001:10001

# JAVA_VERSION comes from the upstream image, e.g. jdk-21.0.9+10.
LABEL org.opencontainers.image.title="eclipse-temurin" \
      org.opencontainers.image.description="Not an official Eclipse Temurin image. eclipse-temurin JRE ${JAVA_VERSION} (Ubuntu 24.04) with security updates, non-root user app (10001), a JVM baseline and the OpenTelemetry Java agent ${AGENT_VERSION} with bromo-otel-java-extension in /otel"
