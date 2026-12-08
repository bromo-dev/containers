# syntax=docker/dockerfile:1

# The official maven image, with Ubuntu's latest security updates and strict checksums. Named and tagged
# after it: ghcr.io/bromo-dev/maven:3.9-eclipse-temurin-21-noble is maven:3.9-eclipse-temurin-21-noble
# plus the changes below. One Dockerfile for every JDK version (docker-bake.hcl); rebuilt weekly, so the
# floating tag picks up Maven, Temurin and Ubuntu patches.
#
#   FROM ghcr.io/bromo-dev/maven:3.9-eclipse-temurin-21-noble AS build

ARG MAVEN_VERSION=3.9
ARG JDK_VERSION=21
FROM maven:${MAVEN_VERSION}-eclipse-temurin-${JDK_VERSION}-noble AS patched
ARG MAVEN_VERSION
ARG JDK_VERSION

# Ubuntu's security updates, which the upstream image may not have yet. BUILD_DATE, passed by CI,
# changes every day: it invalidates this layer's cache, so a rebuild runs the upgrade again instead of
# reusing last week's result.
ARG BUILD_DATE
RUN apt-get update \
    && DEBIAN_FRONTEND=noninteractive apt-get upgrade -y --no-install-recommends \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/*

# --strict-checksums: a dependency whose checksum does not match, or that the repository serves without
# one, fails the build instead of a warning, so a tampered or corrupted download never gets in.
ENV MAVEN_ARGS="--batch-mode --no-transfer-progress --strict-checksums"

# JAVA_VERSION comes from the upstream image, e.g. jdk-21.0.9+10.
LABEL org.opencontainers.image.title="maven" \
      org.opencontainers.image.description="Not an official Apache Maven image. maven:${MAVEN_VERSION}-eclipse-temurin-${JDK_VERSION}-noble (Temurin ${JAVA_VERSION}) with Ubuntu security updates and strict checksums"

FROM patched AS onbuild
COPY --chmod=0755 build-app.sh /usr/local/bin/build-app
RUN mkdir -p /workspace /app
WORKDIR /workspace
ONBUILD ARG MODULE=.
ONBUILD ARG MAVEN_GOALS="clean package -DskipTests"
ONBUILD ARG JAR=
ONBUILD COPY . /workspace
ONBUILD RUN --mount=type=secret,id=maven_settings,required=false build-app

FROM patched AS maven
