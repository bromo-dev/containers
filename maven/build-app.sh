#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
set -eu

module="${MODULE:-.}"
goals="${MAVEN_GOALS:-clean package -DskipTests}"
set -- -Dmaven.repo.local=.m2/repository
if [ -f /run/secrets/maven_settings ]; then
  set -- "$@" -s /run/secrets/maven_settings
elif [ -f .m2/settings.xml ]; then
  echo "build-app: pass private Maven settings as a build secret and exclude them from the build context" >&2
  set -- "$@" -s .m2/settings.xml
fi
if [ "$module" != "." ]; then
  set -- "$@" -pl "$module" -am
fi

# MAVEN_GOALS accepts a list of Maven goals and flags.
# shellcheck disable=SC2086
mvn "$@" $goals

target="$module/target"
if [ -n "${JAR:-}" ]; then
  # JAR can be a glob under the chosen module's target directory.
  # shellcheck disable=SC2086
  jars=$(ls -1 "$target"/$JAR 2>/dev/null || true)
else
  jars=$(ls -1 "$target"/*.jar 2>/dev/null +    | grep -vE -- '-(sources|javadoc|tests|plain)\.jar$' || true)
fi
if [ "$(printf '%s\n' "$jars" | grep -c . || true)" -ne 1 ]; then
  echo "build-app: expected one JAR in $target; use JAR to select it" >&2
  exit 1
fi
install -m 0644 "$jars" /app/app.jar
