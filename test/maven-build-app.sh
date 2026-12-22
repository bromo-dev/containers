#!/bin/sh
# Checks build-app with real Maven builds. Runs inside the maven -onbuild image, with this directory
# mounted at /test (see smoke.sh). Exits 1 on the first difference.
set -eu

fail() { echo "build-app test: FAILED: $*" >&2; cat /tmp/out >&2; exit 1; }
run() { rm -f /app/app.jar; env "$@" build-app >/tmp/out 2>&1; }
built() { cmp -s "$1" /app/app.jar || fail "$2: /app/app.jar is not $1"; }

cp -R /test/maven-multi-module/. /workspace
cd /workspace

run A=1 || fail "multi-module"
built core/target/service.jar "multi-module"

run MODULE=core || fail "MODULE"
built core/target/service.jar "MODULE"

run JAR='client-*.jar' || fail "JAR"
built client/target/client-1.0.jar "JAR"

# Two executable modules: ambiguous, so the build stops and lists both.
cp -R core worker
sed -i 's#<artifactId>core<#<artifactId>worker<#; s#>service<#>worker<#' worker/pom.xml
sed -i 's#<module>core</module>#&<module>worker</module>#' pom.xml
if run A=1; then fail "two executable JARs were accepted"; fi
grep -q 'core/target/service.jar' /tmp/out && grep -q 'worker/target/worker.jar' /tmp/out || fail "candidates not listed"
run MODULE=worker || fail "MODULE with two executable JARs"
built worker/target/worker.jar "MODULE with two executable JARs"

# Only libraries: nothing to run. The JARs left by the removed modules do not count.
sed -i '/<module>core/d' pom.xml
if run A=1; then fail "a library was accepted"; fi
grep -q 'found 0' /tmp/out || fail "libraries only"

# Single module: the root's JAR is used, executable or not.
rm -rf /workspace/* && cp /test/maven-multi-module/core/pom.xml .
sed -i '/<parent>/,/<\/parent>/d; /<dependencies>/,/<\/dependencies>/d; s#<artifactId>core<#<groupId>dev.bromo.smoke</groupId><version>1.0</version>&#' pom.xml
run A=1 || fail "single module"
built target/service.jar "single module"
