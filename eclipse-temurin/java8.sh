#!/bin/sh
# Java 8 lacks JDK_JAVA_OPTIONS and @argfiles. Pass each line as a single
# argument without evaluating shell syntax or expanding wildcards.
set -ef
options=$(sed -e 's/#.*//' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' \
    /etc/java/defaults.args /etc/java/service.args)
IFS='
'
exec "${JAVA_HOME}/bin/java.real" ${options} "$@"
