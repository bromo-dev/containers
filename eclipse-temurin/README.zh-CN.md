# eclipse-temurin

[English](README.md) | 中文

`ghcr.io/bromo-dev/eclipse-temurin:<jdk>-jre-noble`：基于官方 [`eclipse-temurin:<jdk>-jre-noble`](https://hub.docker.com/_/eclipse-temurin) 镜像，做好了运行 Java 服务的准备。不是 Eclipse Temurin 官方镜像。

| | |
|---|---|
| 基础镜像 | `eclipse-temurin:<jdk>-jre-noble`（Ubuntu 24.04），每次构建时打上 Ubuntu 安全补丁（`apt-get upgrade`） |
| 用户 | `app`，uid 和 gid 都是 `10001`。工作目录 `/app` 和服务的 jar 归 root 所有：进程能读自己的代码，但不能替换。只能写 `/app/logs`（相对路径 `logs/`）和 `/tmp` |
| JVM 基线 | [`jvm/defaults.args`](jvm/defaults.args) 和 [`jvm/security.properties`](jvm/security.properties)，见下文。目前：堆内存为容器内存的 60%，发生 Java `OutOfMemoryError` 时退出进程，JVM 崩溃报告（`hs_err`）输出到 stderr |
| 已删除 | `jwebserver`、`jrunscript`、`rmiregistry`（JRE 本来就没有 `jshell` 和 `javac`） |
| Agent | `/otel/opentelemetry-javaagent.jar` 和 `/otel/bromo-otel-java-extension.jar`，来自 [`autoinstrumentation-java`](../autoinstrumentation-java)；默认开启，只做上下文传播 |
| 时区 | UTC，和上游一致；需要其他时区时，在部署里设置 `TZ` |

JDK 版本：`8`、`17`、`21`、`25`。和上游不同，镜像没有默认启动命令：由服务自己设置 `ENTRYPOINT`。

## Tag

| Tag | 含义 |
|---|---|
| `21-jre-noble` | 浮动：最新一次构建，带最新的 Temurin 和 Ubuntu 补丁 |
| `21-jre-noble-20261207` | 固定：某一次构建，用于锁定版本或回滚 |

## 用法

```dockerfile
FROM ghcr.io/bromo-dev/eclipse-temurin:21-jre-noble
COPY target/app.jar /app/app.jar
ENTRYPOINT ["java", "-jar", "/app/app.jar"]
```

- 镜像以 `app` 用户运行，它不能写 `/app`。服务需要可写目录时，在自己的 Dockerfile 里创建，见[用户和文件权限](#用户和文件权限)。
- `JDK_JAVA_OPTIONS` 由镜像管理（见下文）：部署时不要设置它，否则会把基线配置和服务自己的配置文件一起丢掉。

## 用户和文件权限

镜像最后一行是 `USER 10001:10001`：用户 `app`（uid 和 gid 都是 `10001`），写成数字，是为了让 Kubernetes 的 `runAsNonRoot: true` 能确认它不是 root。如果写成 `USER app`，Kubernetes 无法确认，Pod 起不来（`image has non-numeric user (app), cannot verify user is non-root`）。其他地方用名字没有问题：`chown app:app` 可以用名字，`ls` 和 `ps` 里显示的也是 `app`。

| 路径 | 所有者、权限 | `app` 能做什么 |
|---|---|---|
| `/app`（工作目录，也是 `HOME`） | root，`0755` | 读取和列目录，不能写 |
| `/app/app.jar`，由服务复制进来 | root，`0644` | 读取，不能替换 |
| `/app/logs`（相对路径 `logs/`） | `app`，`0750` | 写 |
| `/tmp` | root，`1777` | 写 |
| `/otel`、`/etc/java` | root，可读 | 读取 |

这样设计是有意的：进程即使被攻破，也改不了服务的代码，也不能在旁边放新文件；可写的路径是确定的几个，所以 Kubernetes 还能更进一步，开启 `readOnlyRootFilesystem: true`，再给 `/app/logs` 和 `/tmp` 挂 `emptyDir`。

**服务需要其他目录时，在自己的 Dockerfile 里配置**：先切到 root 创建目录，再用数字切回来。只把这个目录交给 `app`，不要把整个 `/app` 交出去：

```dockerfile
FROM ghcr.io/bromo-dev/eclipse-temurin:21-jre-noble
USER root
RUN mkdir -p /app/data && chown app:app /app/data && chmod 0750 /app/data
USER 10001:10001
COPY target/app.jar /app/app.jar
ENTRYPOINT ["java", "-jar", "/app/app.jar"]
```

- 安装软件包也一样：`USER root`，执行 `RUN`，再 `USER 10001:10001`。
- 复制 jar 时不要加 `--chown`：让它保持归 root 所有，对 `app` 只读。
- 开了 `readOnlyRootFilesystem: true` 时，这个目录也要挂 `emptyDir`（或者持久卷）。
- `HOME`（`/app`）不可写。会往 `~` 下写东西的库，比如 Java Preferences（`~/.java`）或者 `~/.cache`，会打警告或者写入失败。处理办法：把它指向一个可写目录（Preferences 可以在 `/etc/java/service.args` 里加 `-Djava.util.prefs.userRoot=/tmp/.java`），或者照上面的方法为 `app` 创建这个目录。

## OpenTelemetry

Agent 默认开启，但不导出任何数据：它把 `traceparent` 和 `x-request-id`（[`xrequestid`](https://github.com/bromo-dev/bromo-otel-extensions) 传播器）传给本服务调用的服务，日志的 MDC 里会有 `trace_id`、`span_id` 和 `baggage.request_id`。它的配置都是镜像里的环境变量，部署里设置同名变量就能逐个替换：

| 变量 | 镜像里的值 | 如何修改 |
|---|---|---|
| `OTEL_PROPAGATORS` | `tracecontext,xrequestid` | |
| `OTEL_TRACES_EXPORTER`、`OTEL_METRICS_EXPORTER`、`OTEL_LOGS_EXPORTER` | `none` | 设为 `otlp` 开始导出，同时设置 `OTEL_EXPORTER_OTLP_ENDPOINT` 和 `OTEL_SERVICE_NAME` |
| `BROMO_OTEL_PROPAGATION_EXCLUDED_HOSTS` | 未设置 | 不应收到 trace 头的主机，比如合作方的 API |
| `OTEL_JAVAAGENT_ENABLED` | `true` | 设为 `false` 关闭 agent |

部署可以通过共享的 ConfigMap 提供 `OTEL_SERVICE_NAME_PREFIX`。这需要 Bromo Java 扩展的某个版本包含服务名资源定制器；在 Bake 里锁定这样的版本后，扩展会给自动识别的服务名（比如 `spring.application.name`）加上前缀。显式设置的服务名优先。

不要在 `JAVA_TOOL_OPTIONS` 里用 `-javaagent` 再挂一次 agent。agent 的版本就是 [`docker-bake.hcl`](../docker-bake.hcl) 里 `autoinstrumentation-java` 的 tag，镜像 label `org.opencontainers.image.description` 里也写了。

## JVM 配置

JVM 参数和安全属性各有一个文件，分两级：

| | JVM 参数和系统属性 | 安全属性（`jdk.serialFilter`、`jdk.tls.disabledAlgorithms`、`networkaddress.cache.ttl` …） |
|---|---|---|
| **基线**，所有服务 | [`jvm/defaults.args`](jvm/defaults.args) | [`jvm/security.properties`](jvm/security.properties)，追加到 JDK 的 `java.security` |
| **服务自己**，唯一的定制入口 | `/etc/java/service.args`，在基线之后读取：可以覆盖基线 | `/etc/java/service.security`，在上面逐个 key 加载：可以覆盖基线 |

镜像里自带空的服务配置文件（[`jvm/service.args`](jvm/service.args)、[`jvm/service.security`](jvm/service.security)）。用 ConfigMap 把服务的覆盖配置挂到相同路径。在运行中的容器里执行 `java -version` 可以确认挂载的参数是否生效。

实现方式：

| 机制 | 承载内容 | 优先级 |
|---|---|---|
| Java 8 的 [启动脚本](java8.sh) | 依次读取 defaults.args 和 service.args，每行一个参数，无需加引号 | 高于 `JAVA_TOOL_OPTIONS`，低于命令行参数。Java 8 忽略 `JDK_JAVA_OPTIONS` |
| Java 17+ `JDK_JAVA_OPTIONS="@/etc/java/defaults.args @/etc/java/service.args"`，由镜像设置 | 先基线参数，再服务的参数 | 高于 `JAVA_TOOL_OPTIONS`：部署里的 `JAVA_TOOL_OPTIONS` 改不了这两者 |
| `-Djava.security.properties=/etc/java/service.security`，`defaults.args` 里的一行 | 服务的安全属性 | 逐个 key 高于 JDK 和基线的值。没有环境变量能改安全属性 |
| `_JAVA_OPTIONS`，[`Dockerfile`](Dockerfile) 里一行注释掉的 `ENV` | 紧急情况下必须在所有地方生效的参数 | 高于一切，包括服务自己的文件。没有文件形式 |

`security.properties` 里的一行会替换 JDK 中这个属性的值。像 `jdk.tls.disabledAlgorithms` 这样的列表，要先复制 JDK 当前的列表再往里加，否则本想加强的配置反而被削弱了（文件里写了如何查看当前值）。

镜像构建时会在基线配置生效的情况下，分别以 root 和 `app` 执行 `java -version`：参数写错、或者服务用户读不了某个文件，都会让镜像构建失败，而不是等到每个服务启动时才失败。

## 紧急情况：在所有服务强制设置 JVM 参数

遇到需要立刻在所有服务加上某个 JVM 参数、并且任何服务都不能关掉的漏洞时，用 `_JAVA_OPTIONS`：JVM 在读完其他所有配置（基线、`service.args`、命令行）之后才读它，所以它的值最终生效。

1. 先在一个服务的镜像上测试：`docker run --rm -e _JAVA_OPTIONS="<参数>" <镜像>` 必须能正常启动并提供服务。
2. 不重新构建镜像，直接在部署里设置这个变量，比如通过一个所有服务都用 `envFrom` 读取的共享 ConfigMap，然后重启服务。先只对一个服务生效：没有任何东西会检查这个值，一个拼写错误就会让所有读到它的 JVM 起不来。
3. 每个 JVM 启动时会在 stderr 打印 `Picked up _JAVA_OPTIONS: <参数>`。
4. 在本镜像的 fork 里，把 [`Dockerfile`](Dockerfile) 中的 `ENV _JAVA_OPTIONS="…"` 取消注释，填上同样的参数，镜像构建会检查它们。服务重新构建后，去掉部署里的变量：部署里的 `_JAVA_OPTIONS` 会整体替换镜像里的值。

`_JAVA_OPTIONS` 是 HotSpot 的行为，不是 Java 标准：Temurin 支持它。
