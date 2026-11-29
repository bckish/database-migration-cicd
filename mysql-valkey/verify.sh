#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
export LAB_ROOT_PASSWORD=$(openssl rand -hex 24)
export LAB_DB_PASSWORD=$(openssl rand -hex 24)
export LAB_CACHE_PASSWORD=$(openssl rand -hex 24)
project="mysql-valkey-$(date +%s)-$$"
d(){ docker compose --project-name "$project" "$@"; }
trap 'd down -v >/dev/null 2>&1 || true' EXIT
d up -d --wait
sql(){ d exec -T -e MYSQL_PWD="$LAB_DB_PASSWORD" mysql mysql -u lab -N -B synthetic "$@"; }
cache(){ d exec -T -e VALKEYCLI_AUTH="$LAB_CACHE_PASSWORD" valkey valkey-cli --raw "$@"; }
for _ in $(seq 1 60); do if sql -e 'SELECT 1' >/dev/null 2>&1 && [[ $(cache PING 2>/dev/null || true) == PONG ]]; then break; fi; sleep 1; done
test "$(sql -e 'SELECT 1')" = 1
test "$(cache PING)" = PONG
test "$(d exec -T valkey valkey-cli --raw PING)" != PONG
sql < 001-create.sql
test "$(sql -e 'SELECT amount_cents FROM synthetic_orders WHERE id="demo-001"')" = 100
sql < 002-status.sql
get_status(){ sql -e 'SELECT status FROM synthetic_orders WHERE id="demo-001"'; }
test "$(get_status)" = PENDING
test "$(cache SET synthetic:demo-001 "$(get_status)" EX 60)" = OK
test "$(cache GET synthetic:demo-001)" = PENDING
sql -e 'UPDATE synthetic_orders SET status="APPROVED" WHERE id="demo-001"'
test "$(cache DEL synthetic:demo-001)" = 1
test -z "$(cache GET synthetic:demo-001)"
test "$(cache SET synthetic:demo-001 "$(get_status)" EX 2)" = OK
test "$(cache GET synthetic:demo-001)" = APPROVED
sleep 3
test -z "$(cache GET synthetic:demo-001)"
test "$(get_status)" = APPROVED
if sql -e 'UPDATE synthetic_orders SET status="INVALID" WHERE id="demo-001"' >/dev/null 2>&1; then echo 'Invalid status accepted' >&2; exit 1; fi
echo 'PASS: MySQL migration preserved row, rejected invalid status; authenticated Valkey cache invalidated and expired correctly; database remained authoritative'
