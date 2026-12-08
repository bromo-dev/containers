# containers

[English](README.md) | 中文

面向 Java 和 Python 服务的容器镜像，发布在 GitHub Container Registry。镜像名字和 tag 沿用上游命名：

```dockerfile
FROM eclipse-temurin:21-jre-noble                    # 之前
FROM ghcr.io/bromo-dev/eclipse-temurin:21-jre-noble  # 之后：tag 不变
```

| 镜像 | 基于 | 增加了 |
|---|---|---|
| [`ghcr.io/bromo-dev/eclipse-temurin`](eclipse-temurin) | `eclipse-temurin:<jdk>-jre-noble` | Ubuntu 安全补丁、非 root 用户、JVM 基线配置，以及 OpenTelemetry Java agent 和 [bromo-otel-java-extension](https://github.com/bromo-dev/bromo-otel-extensions)，默认开启，只做上下文传播 |
| [`ghcr.io/bromo-dev/maven`](maven) | `maven:3.9-eclipse-temurin-<jdk>-noble` | Ubuntu 安全补丁、严格校验依赖的 checksum |
| [`ghcr.io/bromo-dev/autoinstrumentation-java`](autoinstrumentation-java) | OpenTelemetry Java agent 的发布版本（对应 [OpenTelemetry Operator 的镜像](https://github.com/open-telemetry/opentelemetry-operator)） | bromo-otel-java-extension，和 agent 一起放在 `/otel` |
| [`ghcr.io/bromo-dev/autoinstrumentation-python`](autoinstrumentation-python) | `python:<version>-slim-bookworm` | 非 root 用户和 OpenTelemetry 自动插桩 |
| [`ghcr.io/bromo-dev/uvicorn-gunicorn-fastapi`](autoinstrumentation-python) | `tiangolo/uvicorn-gunicorn-fastapi:python<version>` | OpenTelemetry 自动插桩，沿用上游启动脚本 |

JDK 版本：`17`、`21`、`25`。平台：`linux/amd64`、`linux/arm64`。

这些镜像由本仓库基于上游项目维护。商标说明见 [NOTICE](NOTICE)。

## Tag

| Tag | 含义 | 用途 |
|---|---|---|
| `21-jre-noble` | 浮动：就是官方的 tag，指向最新一次构建 | 写在 Dockerfile 里：每次重新构建都能拿到最新补丁 |
| `21-jre-noble-20261207` | 固定：某一次构建，带日期 | 锁定版本，或者在补丁出问题时回滚 |

所有镜像每周基于上游重新构建一次，推送前都会做漏洞扫描，所以浮动 tag 不会长时间落后于上游补丁。镜像里各组件的确切版本写在 label `org.opencontainers.image.description` 里。

## 一个 Java 服务的写法

```dockerfile
FROM ghcr.io/bromo-dev/maven:3.9-eclipse-temurin-21-noble AS build
WORKDIR /build
COPY . .
RUN mvn clean package -DskipTests

FROM ghcr.io/bromo-dev/eclipse-temurin:21-jre-noble
COPY --from=build /build/target/app.jar /app/app.jar
ENTRYPOINT ["java", "-jar", "/app/app.jar"]
```

这个服务会把 `traceparent` 和 `x-request-id` 传给它调用的服务，不用改代码，也不往外发送任何数据。如何导出数据、JVM 基线配置以及怎么覆盖，见 [eclipse-temurin](eclipse-temurin)。
切换到 [Maven ONBUILD 变体](maven#onbuild) 后，镜像会自动构建并产出 `/app/app.jar`。Python 镜像和公共 ConfigMap 的用法见 [autoinstrumentation-python](autoinstrumentation-python)。

## 验证镜像

每个镜像都带有 provenance 证明和 SBOM：

```shell
docker buildx imagetools inspect ghcr.io/bromo-dev/eclipse-temurin:21-jre-noble --format '{{json .Provenance}}'
docker buildx imagetools inspect ghcr.io/bromo-dev/eclipse-temurin:21-jre-noble --format '{{json .SBOM}}'
```

## 构建

```shell
docker buildx bake --load              # 构建 Java 镜像，本机平台
docker buildx bake --load python       # 使用已锁定的 wheel 构建 Python 镜像
docker buildx bake --load eclipse-temurin-21
test/smoke.sh 21                       # 检查构建结果
```

镜像、版本、校验和与 tag 规则都在 [`docker-bake.hcl`](docker-bake.hcl) 里。升级 OpenTelemetry agent 或扩展时，在那里同时改版本号和 SHA-256。
Java 镜像组和每个 Python 变体独立通过漏洞扫描后发布。
用扩展仓库的本地 wheel 验证镜像的方式见 [Python 构建说明](autoinstrumentation-python#build)。

## 许可证

本仓库的文件采用 [Apache License 2.0](LICENSE)。镜像里包含的第三方软件遵循各自的许可证，见 [NOTICE](NOTICE)。
