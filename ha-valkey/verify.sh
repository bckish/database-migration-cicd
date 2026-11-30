#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
[[ -z ${DOCKER_HOST:-} || $DOCKER_HOST == unix://* ]]
[[ $(docker context inspect --format '{{.Endpoints.docker.Host}}') == unix://* ]]
export LAB_CACHE_PASSWORD=$(openssl rand -hex 24)
project="valkey-ha-$(date +%s)-$$"
d(){ docker compose -p "$project" "$@"; }
trap 'd down --volumes --remove-orphans' EXIT
v(){ local node=$1; shift; d exec -T "$node" sh -ec 'VALKEYCLI_AUTH="$LAB_CACHE_PASSWORD" exec valkey-cli --raw "$@"' sh "$@"; }
d up -d
for _ in $(seq 1 90); do
  if v replica info replication 2>/dev/null | tr -d '\r' | grep -q '^master_link_status:up$'; then break; fi; sleep 2
done
v replica info replication | tr -d '\r' | grep -q '^master_link_status:up$'
test "$(printf 'SET checkout:1 synthetic\nWAIT 1 10000\n' | v primary)" = "$(printf 'OK\n1')"
test "$(v replica get checkout:1)" = synthetic
v replica set checkout:2 blocked | grep -q READONLY
d stop primary
test -z "$(d ps --status running -q primary)"
test "$(v replica replicaof no one)" = OK
test "$(v replica set checkout:2 promoted)" = OK
test "$(v replica mget checkout:1 checkout:2 | tr '\n' ' ')" = 'synthetic promoted '
echo 'PASS: Valkey authenticated replication, replica write denied, stopped primary and manual promotion preserve cached values'
