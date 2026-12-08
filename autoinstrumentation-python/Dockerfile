# syntax=docker/dockerfile:1

ARG BASE_IMAGE=python:3.9-slim-bookworm
ARG PYTHON_EXTENSION_SOURCE=release-wheel

FROM scratch AS release-wheel
ARG PYTHON_EXTENSION_VERSION
ARG PYTHON_EXTENSION_SHA256
ADD --checksum=sha256:${PYTHON_EXTENSION_SHA256} \
    https://github.com/bromo-dev/bromo-otel-extensions/releases/download/python%2Fv${PYTHON_EXTENSION_VERSION}/bromo_otel_python_extension-${PYTHON_EXTENSION_VERSION}-py3-none-any.whl \
    /bromo_otel_python_extension-${PYTHON_EXTENSION_VERSION}-py3-none-any.whl

FROM scratch AS local-wheel
COPY --from=wheel-context / /

FROM ${PYTHON_EXTENSION_SOURCE} AS extension

FROM ${BASE_IMAGE}
ARG BUILD_DATE
RUN apt-get update \
    && DEBIAN_FRONTEND=noninteractive apt-get upgrade -y --no-install-recommends \
    && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends tzdata \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/*

ENV TZ=Asia/Jakarta \
    LANG=C.UTF-8 \
    PYTHONUNBUFFERED=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1 \
    PIP_NO_CACHE_DIR=1

COPY --from=extension / /tmp/bromo-extension/
RUN set -eu; \
    python -m pip install --upgrade pip setuptools wheel; \
    python -m pip install --no-deps /tmp/bromo-extension/*.whl; \
    requirements=$(python -m bromo_otel.autostart requirements); \
    python -m pip install -r "${requirements}"; \
    python -m pip check; \
    python -m bromo_otel.autostart install; \
    rm -r /tmp/bromo-extension

# The FastAPI variant keeps the upstream startup script, port and user.
ARG APP_USER=10001:10001
RUN groupadd --system --gid 10001 app \
    && useradd --system --uid 10001 --gid app --home-dir /app --no-create-home app \
    && mkdir -p -m 0755 /app \
    && mkdir -p -m 0750 /app/logs && chown app:app /app/logs

WORKDIR /app
USER ${APP_USER}
