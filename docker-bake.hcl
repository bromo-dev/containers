# Every image of this repository, its versions and tags: `docker buildx bake` builds them all.
#
#   docker buildx bake --load                      all images, for this machine's platform
#   docker buildx bake --load eclipse-temurin-21   one image (and what it needs)
#   docker buildx bake --print                     what would be built, with tags
#
# Tags follow the upstream image each one is built from: the floating tag is upstream's tag, and CI
# adds a fixed one, the same tag plus the build date (BUILD_DATE=20261207 gives 21-jre-noble-20261207).

variable "REGISTRY" {
  default = "ghcr.io/bromo-dev"
}

# yyyymmdd, set by CI: adds the fixed tags, and makes the daily rebuild run apt-get upgrade again.
variable "BUILD_DATE" {
  default = ""
}

# The JDK versions built, for eclipse-temurin and maven.
variable "JDK_VERSIONS" {
  default = ["17", "21", "25"]
}

variable "MAVEN_VERSION" {
  default = "3.9"
}

# The OpenTelemetry Java agent, from its GitHub release. When upgrading, change both: the checksum is
# the jar's SHA-256, the same as Maven Central's opentelemetry-javaagent-<version>.jar.sha256.
variable "AGENT_VERSION" {
  default = "2.34.0"
}
variable "AGENT_SHA256" {
  default = "da44154cea128257779c8a782b9651fd7c0c6aa177cd3810f9a867ac8509555d"
}

# bromo-otel-java-extension, from its GitHub release java/v<version>: the checksum is in that release's
# SHA256SUMS.
variable "EXTENSION_VERSION" {
  default = "0.1.0"
}
variable "EXTENSION_SHA256" {
  default = "9c2dc7a20da2e9237289754209abfc75af507a61da6e76ae649d9995936b4b86"
}

variable "PYTHON_VERSIONS" {
  default = ["3.8", "3.9"]
}

# Pin the GitHub release wheel once it includes bromo_otel.autostart.
variable "PYTHON_EXTENSION_VERSION" {
  default = ""
}
variable "PYTHON_EXTENSION_SHA256" {
  default = ""
}
variable "PYTHON_EXTENSION_WHEEL_CONTEXT" {
  default = ""
}

function "tags" {
  params = [image, tag]
  result = BUILD_DATE == "" ? ["${REGISTRY}/${image}:${tag}"] : ["${REGISTRY}/${image}:${tag}", "${REGISTRY}/${image}:${tag}-${BUILD_DATE}"]
}

group "default" {
  targets = ["autoinstrumentation-java", "eclipse-temurin", "maven", "maven-onbuild"]
}

group "python" {
  targets = ["python-runtime", "python-fastapi"]
}

target "_common" {
  labels = {
    "org.opencontainers.image.source"   = "https://github.com/bromo-dev/containers"
    "org.opencontainers.image.licenses" = "Apache-2.0"
    "org.opencontainers.image.vendor"   = "bromo-dev"
  }
}

target "autoinstrumentation-java" {
  inherits = ["_common"]
  context  = "autoinstrumentation-java"
  args = {
    AGENT_VERSION     = AGENT_VERSION
    AGENT_SHA256      = AGENT_SHA256
    EXTENSION_VERSION = EXTENSION_VERSION
    EXTENSION_SHA256  = EXTENSION_SHA256
  }
  tags = tags("autoinstrumentation-java", AGENT_VERSION)
}

target "eclipse-temurin" {
  name     = "eclipse-temurin-${jdk}"
  matrix   = { jdk = JDK_VERSIONS }
  inherits = ["_common"]
  context  = "eclipse-temurin"
  # /otel comes from the agent image of this same build, not from the registry.
  contexts = {
    otel = "target:autoinstrumentation-java"
  }
  args = {
    JDK_VERSION   = jdk
    AGENT_VERSION = AGENT_VERSION
    BUILD_DATE    = BUILD_DATE
  }
  tags = tags("eclipse-temurin", "${jdk}-jre-noble")
}

target "maven" {
  name     = "maven-${jdk}"
  matrix   = { jdk = JDK_VERSIONS }
  inherits = ["_common"]
  context  = "maven"
  args = {
    MAVEN_VERSION = MAVEN_VERSION
    JDK_VERSION   = jdk
    BUILD_DATE    = BUILD_DATE
  }
  tags = tags("maven", "${MAVEN_VERSION}-eclipse-temurin-${jdk}-noble")
}

target "maven-onbuild" {
  name     = "maven-onbuild-${jdk}"
  matrix   = { jdk = JDK_VERSIONS }
  inherits = ["_common"]
  context  = "maven"
  target   = "onbuild"
  args = {
    MAVEN_VERSION = MAVEN_VERSION
    JDK_VERSION   = jdk
    BUILD_DATE    = BUILD_DATE
  }
  tags = tags("maven", "${MAVEN_VERSION}-eclipse-temurin-${jdk}-noble-onbuild")
}

target "_python" {
  inherits = ["_common"]
  context  = "python"
  contexts = PYTHON_EXTENSION_WHEEL_CONTEXT == "" ? {} : { "wheel-context" = PYTHON_EXTENSION_WHEEL_CONTEXT }
  args = {
    BUILD_DATE               = BUILD_DATE
    PYTHON_EXTENSION_SOURCE  = PYTHON_EXTENSION_WHEEL_CONTEXT == "" ? "release-wheel" : "local-wheel"
    PYTHON_EXTENSION_VERSION = PYTHON_EXTENSION_VERSION
    PYTHON_EXTENSION_SHA256  = PYTHON_EXTENSION_SHA256
  }
}

target "python-runtime" {
  name     = "python-${replace(version, ".", "-")}"
  matrix   = { version = PYTHON_VERSIONS }
  inherits = ["_python"]
  args = {
    BASE_IMAGE = "python:${version}-slim-bookworm"
  }
  tags = tags("python", "${version}-slim-bookworm")
}

target "python-fastapi" {
  name     = "uvicorn-gunicorn-fastapi-${replace(version, ".", "-")}"
  matrix   = { version = PYTHON_VERSIONS }
  inherits = ["_python"]
  args = {
    BASE_IMAGE = "tiangolo/uvicorn-gunicorn-fastapi:python${version}"
    APP_USER   = "root"
  }
  tags = tags("uvicorn-gunicorn-fastapi", "python${version}")
}
