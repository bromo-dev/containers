#!/bin/sh
# Checks build-app with real Maven builds. Runs inside the maven -onbuild image, with this directory
# mounted at /test (see smoke.sh). Exits 1 on the first difference.
set -eu

fail() { echo "build-app test: FAILED: $*" >&2; cat /tmp/out >&2; exit 1; }
run() { rm -f /app/*; env "$@" build-app >/tmp/out 2>&1; }
built() { cmp -s "$1" /app/app.jar || fail "$2: /app/app.jar is not $1"; }

cp -R /test/maven-multi-module/. /workspace
cd /workspace

run A=1 || fail "multi-module"
built core/target/service.jar "multi-module"

run MODULE=core || fail "MODULE"
built core/target/service.jar "MODULE"

run JAR='client-*.jar' || fail "JAR"
built client/target/client-1.0.jar "JAR"

# Two executable modules: both land in /app under their own names.
cp -R core worker
sed -i 's#<artifactId>core<#<artifactId>worker<#; s#>service<#>worker<#' worker/pom.xml
sed -i 's#<module>core</module>#&<module>worker</module>#' pom.xml
run A=1 || fail "two executable JARs"
[ "$(ls /app | tr '\n' ' ')" = "service.jar worker.jar " ] || fail "two executable JARs: /app has $(ls /app)"
cmp -s core/target/service.jar /app/service.jar && cmp -s worker/target/worker.jar /app/worker.jar \
  || fail "two executable JARs: wrong content"
run MODULE=worker || fail "MODULE with two executable JARs"
built worker/target/worker.jar "MODULE with two executable JARs"

# One of them is a Spring Boot application: it is the main JAR.
boot='s#</manifest>#&<manifestEntries><Start-Class>dev.bromo.smoke.Main</Start-Class></manifestEntries>#'
sed -i "$boot" core/pom.xml
run A=1 || fail "one Spring Boot application"
built core/target/service.jar "one Spring Boot application"
[ "$(ls /app | tr '\n' ' ')" = "app.jar worker.jar " ] || fail "one Spring Boot application: /app has $(ls /app)"

# Both are: neither is the main one.
sed -i "$boot" worker/pom.xml
run A=1 || fail "two Spring Boot applications"
[ "$(ls /app | tr '\n' ' ')" = "service.jar worker.jar " ] || fail "two Spring Boot applications: /app has $(ls /app)"
grep -q 'no app.jar' /tmp/out || fail "two Spring Boot applications: no hint"

# The same name twice: one would overwrite the other.
sed -i 's#>worker</finalName>#>service</finalName>#' worker/pom.xml
if run A=1; then fail "two JARs with the same name were accepted"; fi
grep -q 'same name' /tmp/out && [ -z "$(ls /app)" ] || fail "two JARs with the same name"

# Only libraries: nothing to run. The JARs left by the removed modules do not count.
sed -i '/<module>core/d' pom.xml
if run A=1; then fail "a library was accepted"; fi
grep -q 'no application JAR' /tmp/out || fail "libraries only"

# Single module: the root's JAR is used, executable or not.
rm -rf /workspace/* && cp /test/maven-multi-module/core/pom.xml .
sed -i '/<parent>/,/<\/parent>/d; /<dependencies>/,/<\/dependencies>/d; s#<artifactId>core<#<groupId>dev.bromo.smoke</groupId><version>1.0</version>&#' pom.xml
run A=1 || fail "single module"
built target/service.jar "single module"
