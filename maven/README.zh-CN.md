# maven

[English](README.md) | 中文

`ghcr.io/bromo-dev/maven:3.9-eclipse-temurin-<jdk>-noble`：基于官方 [`maven:3.9-eclipse-temurin-<jdk>-noble`](https://hub.docker.com/_/maven) 镜像，用作 Java 服务的构建阶段。不是 Apache Maven 官方镜像。

| | |
|---|---|
| 基础镜像 | `maven:3.9-eclipse-temurin-<jdk>-noble`（Ubuntu 24.04），每次构建时打上 Ubuntu 安全补丁（`apt-get upgrade`） |
| Maven | `MAVEN_ARGS=--batch-mode --no-transfer-progress --strict-checksums`：输出适合 CI；依赖的 checksum 对不上或缺失时，构建直接失败 |
| 凭证 | 镜像里没有：仓库配置在构建时传入，不打进镜像 |

JDK 版本：`8`、`17`、`21`、`25`。和上游一样以 root 运行：它只用于构建阶段，不会被部署。

## Tag

| Tag | 含义 |
|---|---|
| `3.9-eclipse-temurin-21-noble` | 浮动：最新一次构建，带最新的 Maven 3.9.x、Temurin 和 Ubuntu 补丁 |
| `3.9-eclipse-temurin-21-noble-20261207` | 固定：某一次构建，用于锁定版本或回滚 |

## 用法

```dockerfile
FROM ghcr.io/bromo-dev/maven:3.9-eclipse-temurin-21-noble AS build
WORKDIR /build
COPY . .
RUN mvn clean package -DskipTests

FROM ghcr.io/bromo-dev/eclipse-temurin:21-jre-noble
COPY --from=build /build/target/app.jar /app/app.jar
ENTRYPOINT ["java", "-jar", "/app/app.jar"]
```

## 仓库配置和本地仓库

构建命令只需要 `mvn clean package -DskipTests`。Maven 会到默认位置 `~/.m2` 读取下面两样东西，不用加任何参数。这个镜像以 root 运行，所以 `~/.m2` 就是 `/root/.m2`。

| | 默认位置 | 由谁提供 |
|---|---|---|
| 仓库配置（私服、镜像源、账号密码） | `/root/.m2/settings.xml` | CI 在构建时提供；不放进镜像，也不放进代码仓库 |
| 本地仓库（下载好的依赖） | `/root/.m2/repository` | 在多次构建之间保留的缓存 |

没有仓库配置时，Maven 直接用 Maven Central。CI 只需要把这两样放到位。

**推荐写法**：两样都挂载进去。仓库配置不会进入任何镜像层，缓存保存在构建机上。

```dockerfile
FROM ghcr.io/bromo-dev/maven:3.9-eclipse-temurin-21-noble AS build
WORKDIR /build
COPY . .
RUN --mount=type=secret,id=maven_settings,target=/root/.m2/settings.xml,required=false \
    --mount=type=cache,target=/root/.m2/repository \
    mvn clean package -DskipTests
```

```shell
docker build --secret id=maven_settings,env=SETTINGS_XML .    # settings.xml 的内容在 $SETTINGS_XML 里
docker build --secret id=maven_settings,src=settings.xml .    # 或者来自一个文件
```

**CI 把 `.m2/` 写进构建上下文的情况**：比如 CI 写了 `.m2/settings.xml`，又从 CI 缓存恢复了 `.m2/repository`。Docker-in-Docker 的 runner 就是这样，因为 BuildKit 缓存在任务结束后不会保留。这时先把 `.m2` 复制到默认位置，构建命令不变；`.m2` 没变化时，这一层还能复用缓存。

```dockerfile
FROM ghcr.io/bromo-dev/maven:3.9-eclipse-temurin-21-noble AS build
WORKDIR /build
COPY .m2 /root/.m2
COPY . .
RUN mvn clean package -DskipTests
```

这种写法下，仓库配置（包括密码）会留在构建阶段的镜像层里。最终的运行镜像只复制 jar，所以不受影响，但不要推送构建阶段的镜像。

`MAVEN_ARGS` 已经带了 `--batch-mode --no-transfer-progress --strict-checksums`，不用在命令里重复写。`-DskipTests` 和 `-DskipTests=true` 效果相同。

### 不含公司专有信息的 settings.xml

settings.xml 可以读取环境变量。这样同一份文件适用于所有环境，可以放在公共仓库里，只有具体的值来自 CI 的 secret：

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

这些变量必须在 Maven 运行的地方设置好。如果 settings.xml 是挂载进去的，要把变量传给那条 `RUN`，比如用带 `env=` 的 secret。变量没设置时 Maven 不会报错，而是把 `${env.MAVEN_MIRROR_URL}` 原样当作 URL，结果是下载失败。所以只在设置了这些变量的环境里用这份文件。

## ONBUILD

`-onbuild` 结尾的 tag 会打包服务的构建上下文，把 JAR 放到 `/app/app.jar`（有多个时见下文）。

```dockerfile
FROM ghcr.io/bromo-dev/maven:3.9-eclipse-temurin-21-noble-onbuild AS build
FROM ghcr.io/bromo-dev/eclipse-temurin:21-jre-noble
COPY --from=build /app/app.jar /app/app.jar
ENTRYPOINT ["java", "-jar", "/app/app.jar"]
```

多模块项目不需要额外配置：根目录没有产出 JAR 时，会构建整个 reactor，并选用各子模块中的可执行 JAR（manifest 里有 `Main-Class`），例如 `core/target/river.jar`；库模块和之前构建残留的 JAR 会被忽略。

| 找到的 JAR | 结果 |
|---|---|
| 一个 | `/app/app.jar` |
| 多个，能确定主文件 | 主文件是 `/app/app.jar`，其他的按原文件名放到 `/app/` |
| 多个，不能确定主文件 | 全部按原文件名放到 `/app/`，没有 `app.jar` |
| 没有，或在 `/app/` 下重名 | 构建失败 |

主文件是唯一的 Spring Boot 应用（manifest 里有 `Start-Class`）；没有 Spring Boot 应用时，是唯一的可执行 JAR。有两个 Spring Boot 应用时不会猜测，用 `MODULE` 或 `JAR` 指定。

指定 `MODULE=core` 时，只构建该模块及其依赖的模块。

构建参数 `MODULE`、`MAVEN_GOALS` 和 `JAR` 分别指定 reactor 模块、Maven 命令，以及该模块 `target/` 下产出 JAR 的通配符（不指定 `MODULE` 时，先找根目录的 `target/`，再找各子模块的）。私服配置通过名为 `maven_settings` 的构建 secret 传入，并把它从构建上下文中排除。

## 严格校验 checksum

`--strict-checksums` 会把 Maven 的 checksum 警告变成构建失败。如果构建报 `Checksum validation failed`，说明仓库里这个构件损坏了，或者缺少 `.sha1` 文件，要在仓库那边修复（如果是代理仓库，从缓存里删掉它，让它重新拉取）。如果只是想先让构建通过，可以在那次构建里覆盖 `MAVEN_ARGS`，去掉这个参数。
