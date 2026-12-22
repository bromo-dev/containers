#!/bin/sh
# Checks the images built by `docker buildx bake --load`, as a user of them would see them. Exits 1 on
# the first difference.
#
#   test/smoke.sh [jdk ...]     default: 8 17 21 25
set -eu
registry="${REGISTRY:-ghcr.io/bromo-dev}"
maven_version="${MAVEN_VERSION:-3.9}"
test_dir=$(cd "$(dirname "$0")" && pwd)
[ "$#" -gt 0 ] || set -- 8 17 21 25

fail() { echo "smoke: FAILED: $*" >&2; exit 1; }

for jdk in "$@"; do
  version="${jdk}"
  if [ "${jdk}" = 8 ]; then
    version=1.8
  fi
  image="${registry}/eclipse-temurin:${jdk}-jre-noble"
  echo "smoke: ${image}"

  [ "$(docker run --rm --entrypoint id "${image}" -u)" = "10001" ] || fail "${image}: not user 10001"
  [ "$(docker run --rm --entrypoint sh "${image}" -c 'pwd; ls -ld /app/logs | cut -c1-10')" = "$(printf '/app\ndrwxr-x---')" ] \
    || fail "${image}: /app or /app/logs"
  docker run --rm --entrypoint sh "${image}" -c 'test ! -e "${JAVA_HOME}/bin/jwebserver"' || fail "${image}: jwebserver present"

  # The agent and the extension load: with a host list set, the extension logs its policy at startup.
  out=$(docker run --rm -e BROMO_OTEL_PROPAGATION_EXCLUDED_HOSTS=partner.example --entrypoint java "${image}" -version 2>&1)
  echo "${out}" | grep -q "opentelemetry-javaagent - version: " || fail "${image}: the agent did not start: ${out}"
  echo "${out}" | grep -q "bromo-otel-java-extension: HTTP trace headers go to all hosts except \[partner.example\]" \
    || fail "${image}: the extension did not load: ${out}"
  echo "${out}" | grep -Fq "openjdk version \"${version}." || fail "${image}: not JDK ${jdk}: ${out}"

  # The baseline is in force and a deployment's JAVA_TOOL_OPTIONS cannot change it.
  heap=$(docker run --rm -e OTEL_JAVAAGENT_ENABLED=false -e JAVA_TOOL_OPTIONS=-XX:MaxRAMPercentage=50.0 \
    --entrypoint java "${image}" -XX:+PrintFlagsFinal -version 2>/dev/null | awk '$2 == "MaxRAMPercentage" {print $4}')
  [ "${heap}" = "60.000000" ] || fail "${image}: MaxRAMPercentage is ${heap}, not 60"
  flags=$(docker run --rm -e OTEL_JAVAAGENT_ENABLED=false \
    -e JAVA_TOOL_OPTIONS="-XX:-ExitOnOutOfMemoryError -XX:-ErrorFileToStderr" \
    --entrypoint java "${image}" -XX:+PrintFlagsFinal -version 2>/dev/null)
  for flag in ExitOnOutOfMemoryError ErrorFileToStderr; do
    value=$(echo "${flags}" | awk -v flag="${flag}" '$2 == flag {print $4}')
    [ "${value}" = "true" ] || fail "${image}: ${flag} is ${value}, not true"
  done

  # The agent can be switched off. It still logs its version, then installs nothing: no extension.
  out=$(docker run --rm -e OTEL_JAVAAGENT_ENABLED=false -e BROMO_OTEL_PROPAGATION_EXCLUDED_HOSTS=partner.example \
    --entrypoint java "${image}" -version 2>&1)
  echo "${out}" | grep -q "bromo-otel-java-extension:" && fail "${image}: the agent runs when disabled: ${out}"

  image="${registry}/maven:${maven_version}-eclipse-temurin-${jdk}-noble"
  echo "smoke: ${image}"
  out=$(docker run --rm "${image}" mvn -v 2>&1)
  echo "${out}" | grep -q "Apache Maven ${maven_version}" || fail "${image}: ${out}"
  echo "${out}" | grep -Fq "Java version: ${version}." || fail "${image}: not JDK ${jdk}: ${out}"
  [ "$(docker run --rm "${image}" sh -c 'echo "${MAVEN_ARGS}"')" = "--batch-mode --no-transfer-progress --strict-checksums" ] \
    || fail "${image}: MAVEN_ARGS"

  image="${image}-onbuild"
  [ "$(docker image inspect --format '{{len .Config.OnBuild}}' "${image}")" = "5" ] \
    || fail "${image}: expected Maven ONBUILD instructions"
  docker run --rm "${image}" sh -c 'test -x /usr/local/bin/build-app && test -d /app' \
    || fail "${image}: build-app or /app is missing"
  docker run --rm -v "${test_dir}:/test:ro" "${image}" sh /test/maven-build-app.sh || fail "${image}: build-app"
done
echo "smoke: passed"
