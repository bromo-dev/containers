#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
set -eu

[ "$#" -gt 0 ]
for image in "$@"; do
  docker run --rm --entrypoint sh "$image" -ec '
    test "$(id -u)" = 10001
    test "$PWD" = /app
    mkdir /app/logs
    touch /app/logs/.write-test
  '
  docker run --rm --entrypoint python -e OTEL_SERVICE_NAME=orders "$image" -m bromo_otel.smoke orders
  docker run --rm --entrypoint python -e OTEL_SERVICE_NAME=orders -e SERVICE_NAME=ignored \
    -e OTEL_SERVICE_NAME_PREFIX=example "$image" -m bromo_otel.smoke example-orders
  docker run --rm --entrypoint python -e SERVICE_NAME=orders -e OTEL_SERVICE_NAME_PREFIX=example \
    "$image" -m bromo_otel.smoke example-orders
  docker run --rm --entrypoint python -e OTEL_RESOURCE_ATTRIBUTES=service.name=orders \
    -e OTEL_SERVICE_NAME_PREFIX=example "$image" -m bromo_otel.smoke example-orders
  docker run --rm --entrypoint python -e OTEL_SERVICE_NAME=example-orders -e OTEL_SERVICE_NAME_PREFIX=example \
    "$image" -m bromo_otel.smoke example-orders
done
