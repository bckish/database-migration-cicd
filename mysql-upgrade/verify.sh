#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
[[ -z ${DOCKER_HOST:-} || $DOCKER_HOST == unix://* ]]
[[ $(docker context inspect --format '{{.Endpoints.docker.Host}}') == unix://* ]]
project="mysql-upgrade-$(date +%s)-$$"
export LAB_ROOT_PASSWORD=$(openssl rand -hex 24)
export LAB_DB_PASSWORD=$(openssl rand -hex 24)
tmp=$(mktemp -d)
d(){ docker compose -p "$project" -f compose.yaml "$@"; }
trap 'd down -v >/dev/null 2>&1 || true; rm -f "$tmp/synthetic.sql"; rmdir "$tmp"; unset LAB_ROOT_PASSWORD LAB_DB_PASSWORD' EXIT
d up -d --wait
sql(){ local service=$1; shift; d exec -T "$service" sh -c 'MYSQL_PWD="$MYSQL_PASSWORD" mysql -u lab -N -B synthetic "$@"' sh "$@"; }
for service in source target; do
  for _ in $(seq 1 30); do if sql "$service" -e 'SELECT 1' >/dev/null 2>&1; then break; fi; sleep 2; done
  test "$(sql "$service" -e 'SELECT 1')" = 1
done
source_version=$(sql source -e 'SELECT VERSION()')
target_version=$(sql target -e 'SELECT VERSION()')
[[ $source_version == 8.0.* && $target_version == 8.4.13* ]]
sql source < ../mysql-valkey/001-create.sql
sql source < ../mysql-valkey/002-status.sql
sql source -e "INSERT INTO synthetic_orders VALUES ('demo-002',250,'APPROVED');"
fingerprint="SELECT CONCAT(COUNT(*),':',SHA2(GROUP_CONCAT(CONCAT_WS(':',id,amount_cents,status) ORDER BY id SEPARATOR '|'),256)) FROM synthetic_orders;"
expected=$(sql source -e "$fingerprint")
d exec -T source sh -c 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysqldump -u root --single-transaction --no-tablespaces --set-gtid-purged=OFF --routines --triggers synthetic' > "$tmp/synthetic.sql"
test -s "$tmp/synthetic.sql"
hash=$(openssl dgst -sha256 "$tmp/synthetic.sql" | awk '{print $NF}')
d exec -T target sh -c 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql -u root synthetic' < "$tmp/synthetic.sql"
test "$(sql target -e "$fingerprint")" = "$expected"
test "$(sql target -e "SELECT COUNT(*) FROM information_schema.table_constraints WHERE table_schema='synthetic' AND table_name='synthetic_orders' AND constraint_name='valid_status';")" = 1
if sql target -e "INSERT INTO synthetic_orders VALUES ('demo-003',300,'INVALID')" >/dev/null 2>&1; then echo 'Invalid status accepted' >&2; exit 1; fi
if sql target -e "INSERT INTO synthetic_orders VALUES ('demo-001',300,'PENDING')" >/dev/null 2>&1; then echo 'Duplicate primary key accepted' >&2; exit 1; fi
sql target -e "INSERT INTO synthetic_orders VALUES ('demo-003',300,'PENDING')"
test "$(sql target -e 'SELECT COUNT(*) FROM synthetic_orders')" = 3
test "$(sql source -e "$fingerprint")" = "$expected"
echo "PASS: MySQL $source_version to $target_version logical upgrade; two initial rows, checksum, primary key, check constraint and unchanged source verified; archive SHA-256 $hash"
