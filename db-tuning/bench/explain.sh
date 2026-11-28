#!/usr/bin/env bash
# Usage: bench/explain.sh v0   (run on a fresh bench/build.sh) -> explain/v0.txt
set -euo pipefail
cd "$(dirname "$0")/.."
VER=${1:?version, e.g. v0}
mkdir -p explain
podman exec -i sis3-postgres psql -U ns_user -d notifications -q < "sql/$VER/explain.sql" > "explain/$VER.txt"
