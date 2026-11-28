#!/usr/bin/env bash
# Usage: infra/create_replica.sh   (once, primary running)
# Creates the async replica from a reflink copy of the primary's data dir: no ~30 GB pg_basebackup write.
set -euo pipefail
cd "$(dirname "$0")/.."
V=/var/home/core/.local/share/containers/storage/volumes
D=$V/sis3_pg-replica/_data/18/docker

podman exec sis3-postgres sh -c 'echo "host replication all all scram-sha-256" >> "$PGDATA/pg_hba.conf"'
podman exec sis3-postgres psql -U ns_user -d postgres -c "SELECT pg_reload_conf()" -c "SELECT pg_create_physical_replication_slot('replica1')"
podman stop sis3-postgres
podman volume create sis3_pg-replica
podman machine ssh "podman unshare sh -c 'cp -a --reflink=always $V/sis3_pg-data/_data/. $V/sis3_pg-replica/_data/ && touch $D/standby.signal && rm -f $D/postmaster.pid'"
podman start sis3-postgres
podman-compose up -d replica
