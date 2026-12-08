# autoinstrumentation-python

`ghcr.io/bromo-dev/autoinstrumentation-python:3.9-slim-bookworm` runs as UID/GID 10001. For services using
the Tiangolo FastAPI image, `ghcr.io/bromo-dev/uvicorn-gunicorn-fastapi:python3.9` retains
the upstream `/start.sh`, Gunicorn/Uvicorn workers and port configuration.

Both install the checksum-pinned Bromo Python wheel and use its setup command to configure the
interpreter. See the [Bromo Python extension](https://github.com/bromo-dev/bromo-otel-extensions/tree/main/python)
for the ConfigMap, service naming, propagation and logging configuration.
The `python` Bake group builds these variants for Python 3.8 and 3.9. Both runtimes are EOL.
Trivy blocks publishing when there are fixable HIGH or CRITICAL vulnerabilities. In particular,
legacy FastAPI tags may build locally and remain blocked from release.

## Build

For a local build, create the wheel from the sibling extension checkout in an empty directory
and point Bake at that directory:

```shell
wheel_dir=$(mktemp -d)
uv build --wheel --out-dir "$wheel_dir" ../bromo-otel-extensions/python
PYTHON_EXTENSION_WHEEL_CONTEXT="$wheel_dir" docker buildx bake --load autoinstrumentation-python-3-9
test/python-smoke.sh ghcr.io/bromo-dev/autoinstrumentation-python:3.9-slim-bookworm
```

For publication, pin the GitHub release version and the wheel's SHA-256 in
[`docker-bake.hcl`](../docker-bake.hcl). The release wheel must include the `bromo_otel.autostart`
module. CI enables Python release jobs after these pins are populated.
