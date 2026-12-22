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

# Succeeds if the manifest of the JAR $1 has the attribute $2. Main-Class: executable. Start-Class: a
# Spring Boot application, repackaged by spring-boot-maven-plugin.
has_attribute() {
  manifest=$(mktemp -d)
  jar=$(realpath "$1")
  (cd "$manifest" && jar xf "$jar" META-INF/MANIFEST.MF)
  result=1
  if grep -q "^$2:" "$manifest/META-INF/MANIFEST.MF" 2>/dev/null; then
    result=0
  fi
  rm -rf "$manifest"
  return "$result"
}

# Prints the JARs of the list on stdin that have the manifest attribute $1.
with_attribute() {
  while IFS= read -r candidate; do
    if has_attribute "$candidate" "$1"; then
      printf '%s\n' "$candidate"
    fi
  done
}

# Succeeds if the list $1 has exactly one line.
is_single() { [ -n "$1" ] && [ "$(printf '%s\n' "$1" | wc -l)" -eq 1 ]; }

searched="$module/target"
jars=$(list_jars "$searched")

# Multi-module project: the root has no JAR of its own, so take the executable ones among the modules.
# JARs older than this build are leftovers, such as a removed module's. An explicit JAR needs no manifest.
if [ -z "$jars" ] && [ "$module" = "." ]; then
  searched="the target directory of any module"
  jars=$(find . -name .m2 -prune -o -type d -name target -prune -print | sort | while IFS= read -r dir; do
    list_jars "$dir" | while IFS= read -r candidate; do
      [ -n "$(find "$candidate" -newer "$started")" ] || continue
      if [ -n "${JAR:-}" ] || has_attribute "$candidate" Main-Class; then
        printf '%s\n' "$candidate"
      fi
    done
  done)
fi

if [ -z "$jars" ]; then
  echo "build-app: no application JAR in $searched; use MODULE or JAR to select it" >&2
  exit 1
fi

# The main JAR becomes app.jar: the only one, else the only Spring Boot application, else the only
# executable one. Two applications are not told apart: a guess could ship the wrong service.
main=$jars
is_single "$main" || main=$(printf '%s\n' "$jars" | with_attribute Start-Class)
[ -n "$main" ] || main=$(printf '%s\n' "$jars" | with_attribute Main-Class)
is_single "$main" || main=

# Every other JAR keeps its name.
target_name() { if [ "$1" = "$main" ]; then echo app.jar; else echo "${1##*/}"; fi; }

duplicates=$(printf '%s\n' "$jars" | while IFS= read -r jar; do target_name "$jar"; done | sort | uniq -d)
if [ -n "$duplicates" ]; then
  echo "build-app: several JARs would have the same name in /app; use MODULE or JAR to select one:" >&2
  printf '%s\n' "$jars" >&2
  exit 1
fi
printf '%s\n' "$jars" | while IFS= read -r jar; do
  name=$(target_name "$jar")
  echo "build-app: $jar -> /app/$name"
  install -m 0644 "$jar" "/app/$name"
done
if [ -z "$main" ]; then
  echo "build-app: several applications, so no app.jar; use MODULE or JAR to select one" >&2
fi
