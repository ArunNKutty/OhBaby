#!/bin/sh
# Runs the store tests against a real DuckDB Quack server, as production does.
set -eu
cd "$(dirname "$0")/.."
net=ohbaby-test-$$
token=test-only-token
trap 'docker rm -f "$net-db" >/dev/null 2>&1; docker network rm "$net" >/dev/null 2>&1' EXIT
docker build -q --platform linux/amd64 -f deploy/railway/duckdb.Dockerfile -t ohbaby-test-duckdb . >/dev/null
docker network create "$net" >/dev/null
docker run -d --platform linux/amd64 --name "$net-db" --network "$net" -e DUCKDB_QUACK_TOKEN=$token ohbaby-test-duckdb >/dev/null
# The extensions ship in the repo; extensions.duckdb.org is blocked as in the API image.
docker run --rm --platform linux/amd64 --network "$net" --add-host extensions.duckdb.org:127.0.0.1 \
  -v "$PWD":/src:ro -v ohbaby-go-cache:/go -v ohbaby-go-build:/root/.cache/go-build -w /src/server \
  -e OHBABY_TEST_QUACK=quack:$net-db:9494 -e DUCKDB_QUACK_TOKEN=$token golang:1.27-bookworm sh -c '
    d=/opt/duckdb-extensions/v1.5.6/linux_amd64; mkdir -p $d
    for e in quack httpfs; do gzip -dc /src/deploy/duckdb/$e.duckdb_extension.gz > $d/$e.duckdb_extension; done
    go test -count=1 -run Remote -v ./internal/store/'
