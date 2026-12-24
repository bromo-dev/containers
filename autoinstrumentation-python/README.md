# autoinstrumentation-python

The `python` Bake group builds `ghcr.io/bromo-dev/autoinstrumentation-python` with tags
`3.14-slim-bookworm` and `3.15-slim-bookworm`.
The image uses a writable workdir `/app`, runs as UID/GID 10001, and sets `TZ=Asia/Jakarta`. It installs the
checksum-pinned Bromo wheel and the runtime profile matching the Python minor version. See the
[Bromo Python extension](https://github.com/bromo-dev/bromo-otel-extensions/tree/main/python)
for the ConfigMap, service naming, propagation and logging configuration.

Services migrating from the FastAPI image install their framework and server dependencies
in the service image and declare their startup command there or in their deployment config.
For example, a service with FastAPI and Uvicorn installed can use
`CMD ["uvicorn", "main:app", "--host", "0.0.0.0", "--port", "8000"]`.
When using the Uvicorn CLI, include `click` in `OTEL_PYTHON_DISABLED_INSTRUMENTATIONS`
so inbound requests can start from their propagated trace context.

## Build

For a local build, build the wheel from the sibling extension's source distribution and point
Bake at a directory containing that wheel:

```shell
artifact_dir=$(mktemp -d)
uv build --python 3.14 --out-dir "$artifact_dir" ../bromo-otel-extensions/python
mkdir "$artifact_dir/wheel"
mv "$artifact_dir"/*.whl "$artifact_dir/wheel/"
PYTHON_EXTENSION_WHEEL_CONTEXT="$artifact_dir/wheel" docker buildx bake --load python
test/python-smoke.sh \
  ghcr.io/bromo-dev/autoinstrumentation-python:3.14-slim-bookworm \
  ghcr.io/bromo-dev/autoinstrumentation-python:3.15-slim-bookworm
```

For publication, pin the GitHub release version and the wheel's SHA-256 in
[`docker-bake.hcl`](../docker-bake.hcl). The release wheel must include the `bromo_otel.autostart`
module and both Python 3.14 and 3.15 runtime profiles. CI enables Python release jobs after both pins are populated.
