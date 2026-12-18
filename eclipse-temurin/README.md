# eclipse-temurin

English | [中文](README.zh-CN.md)

`ghcr.io/bromo-dev/eclipse-temurin:<jdk>-jre-noble`: the official
[`eclipse-temurin:<jdk>-jre-noble`](https://hub.docker.com/_/eclipse-temurin) image, made ready to run
a Java service. Not an official Eclipse Temurin image.

| | |
|---|---|
| Base | `eclipse-temurin:<jdk>-jre-noble` (Ubuntu 24.04), plus Ubuntu's security updates (`apt-get upgrade` at each build) |
| User | `app`, uid and gid `10001`. Workdir `/app` and the service's jar belong to root: the process reads its code but cannot replace it. It writes only to `/app/logs` (a relative `logs/`) and `/tmp` |
| JVM baseline | [`jvm/defaults.args`](jvm/defaults.args) and [`jvm/security.properties`](jvm/security.properties), see below. Today: heap at 60% of the container's memory, exit on a Java `OutOfMemoryError`, JVM crash reports (`hs_err`) on stderr |
| Removed | `jwebserver`, `jrunscript`, `rmiregistry` (the JRE has no `jshell` or `javac` to begin with) |
| Agent | `/otel/opentelemetry-javaagent.jar` and `/otel/bromo-otel-java-extension.jar`, from [`autoinstrumentation-java`](../autoinstrumentation-java); on, for context propagation only |
| Time zone | UTC, as upstream: set `TZ` in the deployment for another |

JDK versions: `8`, `17`, `21`, `25`. Unlike upstream, there is no default command: a service sets its
`ENTRYPOINT`.

## Tags

| Tag | Meaning |
|---|---|
| `21-jre-noble` | floating: the latest build, with the latest Temurin and Ubuntu patches |
| `21-jre-noble-20261207` | fixed: one build, to pin or roll back |

## Use it

```dockerfile
FROM ghcr.io/bromo-dev/eclipse-temurin:21-jre-noble
COPY target/app.jar /app/app.jar
ENTRYPOINT ["java", "-jar", "/app/app.jar"]
```

- It runs as `app`, which cannot write to `/app`: a service that needs a writable directory
  creates it in its Dockerfile, see [User and file permissions](#user-and-file-permissions).
- `JDK_JAVA_OPTIONS` belongs to the image (see below): deployments do not set it, or they drop the
  baseline and the service's own files.

## User and file permissions

The image ends with `USER 10001:10001`: the user `app` (uid and gid `10001`), by number, so that
Kubernetes' `runAsNonRoot: true` can verify it is not root. With `USER app` it cannot, and the pod
does not start (`image has non-numeric user (app), cannot verify user is non-root`). Names are fine
everywhere else: `chown app:app`, and `ls` and `ps` show `app`.

| Path | Owner, mode | `app` can |
|---|---|---|
| `/app` (workdir, and `HOME`) | root, `0755` | read and list, not write |
| `/app/app.jar`, copied by the service | root, `0644` | read, not replace |
| `/app/logs` (a relative `logs/`) | `app`, `0750` | write |
| `/tmp` | root, `1777` | write |
| `/otel`, `/etc/java` | root, readable | read |

This is deliberate: a compromised process cannot change the service's code or add files next to it,
and the only writable paths are known, so Kubernetes can go further with
`readOnlyRootFilesystem: true` and an `emptyDir` on `/app/logs` and `/tmp`.

**A service that needs another directory sets it up in its own Dockerfile**, as root, then switches
back by number. Give `app` that directory only, never all of `/app`:

```dockerfile
FROM ghcr.io/bromo-dev/eclipse-temurin:21-jre-noble
USER root
RUN mkdir -p /app/data && chown app:app /app/data && chmod 0750 /app/data
USER 10001:10001
COPY target/app.jar /app/app.jar
ENTRYPOINT ["java", "-jar", "/app/app.jar"]
```

- The same for installing packages: `USER root`, the `RUN`, then `USER 10001:10001`.
- Copy the jar without `--chown`: it stays root's, read-only for `app`.
- With `readOnlyRootFilesystem: true`, mount an `emptyDir` (or a volume) on that directory too.
- `HOME` (`/app`) is not writable. A library that writes under `~`, such as Java preferences
  (`~/.java`) or a `~/.cache`, logs a warning or fails: point it at a writable directory (for
  preferences, `-Djava.util.prefs.userRoot=/tmp/.java` in `/etc/java/service.args`), or create that
  directory for `app` as above.

## OpenTelemetry

The agent is on and exports nothing: it propagates `traceparent` and `x-request-id` (the
[`xrequestid`](https://github.com/bromo-dev/bromo-otel-extensions) propagator) to the services this one
calls, and the logging MDC gets `trace_id`, `span_id` and `baggage.request_id`. Its settings are
environment variables of the image, so a deployment's variable of the same name replaces each one:

| Variable | In the image | To change |
|---|---|---|
| `OTEL_PROPAGATORS` | `tracecontext,xrequestid` | |
| `OTEL_TRACES_EXPORTER`, `OTEL_METRICS_EXPORTER`, `OTEL_LOGS_EXPORTER` | `none` | `otlp` to export, with `OTEL_EXPORTER_OTLP_ENDPOINT` and `OTEL_SERVICE_NAME` |
| `BROMO_OTEL_PROPAGATION_EXCLUDED_HOSTS` | unset | hosts that must get no trace headers, such as partners' APIs |
| `OTEL_JAVAAGENT_ENABLED` | `true` | `false` turns the agent off |

The deployment can supply `OTEL_SERVICE_NAME_PREFIX` from its shared ConfigMap. This requires a
Bromo Java extension release containing the service-name resource customizer. After pinning such
a release in Bake, the extension prefixes detected names such as `spring.application.name`.
Explicit service-name overrides take precedence.

Do not attach the agent again with `-javaagent` in `JAVA_TOOL_OPTIONS`. Its version is the
`autoinstrumentation-java` tag in [`docker-bake.hcl`](../docker-bake.hcl); the image label
`org.opencontainers.image.description` names it.

## JVM configuration

One file each for JVM options and for security properties, at two levels:

| | JVM options and system properties | Security properties (`jdk.serialFilter`, `jdk.tls.disabledAlgorithms`, `networkaddress.cache.ttl` …) |
|---|---|---|
| **Baseline**, every service | [`jvm/defaults.args`](jvm/defaults.args) | [`jvm/security.properties`](jvm/security.properties), appended to the JDK's `java.security` |
| **The service**, its one way to customize | `/etc/java/service.args`, read after the baseline: may override it | `/etc/java/service.security`, loaded on top, key by key: may override it |

The image supplies empty service files ([`jvm/service.args`](jvm/service.args),
[`jvm/service.security`](jvm/service.security)). Use a ConfigMap to mount service overrides at the same
paths. Verify the mounted options with `java -version` in the running container.

How it is wired:

| Mechanism | Carries | Precedence |
|---|---|---|
| [Java 8 launcher](java8.sh) | Reads defaults.args then service.args, one literal argument per line without surrounding quotes | Above `JAVA_TOOL_OPTIONS`, below command-line options. Java 8 ignores `JDK_JAVA_OPTIONS` |
| Java 17+ `JDK_JAVA_OPTIONS="@/etc/java/defaults.args @/etc/java/service.args"`, set by the image | baseline options, then the service's | above `JAVA_TOOL_OPTIONS`: a deployment's `JAVA_TOOL_OPTIONS` cannot change either |
| `-Djava.security.properties=/etc/java/service.security`, a line of `defaults.args` | the service's security properties | above the JDK's and the baseline's, per key. No environment variable changes security properties |
| `_JAVA_OPTIONS`, `ENV` in the [`Dockerfile`](Dockerfile), commented out | an option that must hold everywhere, in an emergency | above everything, the service's files included. No file form |

A line in `security.properties` replaces the JDK's value of that property: for a list such as
`jdk.tls.disabledAlgorithms`, copy the JDK's current list and add to it, or the change weakens what
it meant to strengthen (the file says how to read the current value).

The image build runs `java -version` as root and as `app` with the baseline in place: a mistyped
option, or a file the service's user cannot read, fails the build instead of every service's startup.

## Emergency: enforcing a JVM option everywhere

For a vulnerability that needs a JVM option in every service now, which no service may switch off,
use `_JAVA_OPTIONS`: the JVM reads it after everything else (baseline, `service.args`, the command
line), so its value wins.

1. Test the options on one service's image: `docker run --rm -e _JAVA_OPTIONS="<options>" <image>`
   must start and serve.
2. Without a rebuild, set the variable in the deployments, for example through one shared ConfigMap
   that every service reads with `envFrom`, then restart them. Roll it out to one service first:
   nothing checks the value, and a typo stops every JVM it reaches.
3. Each JVM logs `Picked up _JAVA_OPTIONS: <options>` on stderr at startup.
4. In a fork of this image, uncomment `ENV _JAVA_OPTIONS="…"` in the [`Dockerfile`](Dockerfile) with
   the same options: the image build checks them. Once services are rebuilt, remove the deployment
   variable: a deployment's `_JAVA_OPTIONS` replaces the image's whole value.

`_JAVA_OPTIONS` is HotSpot behaviour, not a Java standard: Temurin has it.
