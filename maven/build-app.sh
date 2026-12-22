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

started=$(mktemp)
# MAVEN_GOALS accepts a list of Maven goals and flags.
# shellcheck disable=SC2086
mvn "$@" $goals

# Lists the candidate JARs directly under a target directory. JAR can be a glob.
list_jars() {
  if [ -n "${JAR:-}" ]; then
    # shellcheck disable=SC2086
    ls -1 "$1"/$JAR 2>/dev/null || true
  else
    ls -1 "$1"/*.jar 2>/dev/null | grep -vE -- '-(sources|javadoc|tests|plain)\.jar$' || true
  fi
}

# An executable JAR names its entry point in the manifest; a library does not.
is_executable() {
  manifest=$(mktemp -d)
  jar=$(realpath "$1")
  (cd "$manifest" && jar xf "$jar" META-INF/MANIFEST.MF)
  result=1
  if grep -q '^Main-Class:' "$manifest/META-INF/MANIFEST.MF" 2>/dev/null; then
    result=0
  fi
  rm -rf "$manifest"
  return "$result"
}

searched="$module/target"
jars=$(list_jars "$searched")

# Multi-module project: the root has no JAR of its own, so take the executable one among the modules.
# JARs older than this build are leftovers, such as a removed module's. An explicit JAR needs no manifest.
if [ -z "$jars" ] && [ "$module" = "." ]; then
  searched="the target directory of any module"
  jars=$(find . -name .m2 -prune -o -type d -name target -prune -print | sort | while IFS= read -r dir; do
    list_jars "$dir" | while IFS= read -r candidate; do
      [ -n "$(find "$candidate" -newer "$started")" ] || continue
      if [ -n "${JAR:-}" ] || is_executable "$candidate"; then
        printf '%s\n' "$candidate"
      fi
    done
  done)
fi

count=$(printf '%s\n' "$jars" | grep -c . || true)
if [ "$count" -ne 1 ]; then
  echo "build-app: expected one application JAR in $searched, found $count; use MODULE or JAR to select it" >&2
  [ -z "$jars" ] || printf '%s\n' "$jars" >&2
  exit 1
fi
echo "build-app: $jars -> /app/app.jar"
install -m 0644 "$jars" /app/app.jar
