#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
[[ -z ${DOCKER_HOST:-} || $DOCKER_HOST == unix://* ]]
[[ $(docker context inspect --format '{{.Endpoints.docker.Host}}') == unix://* ]]
project="pg-upgrade-$(date +%s)-$$"
export LAB_DB_PASSWORD=$(openssl rand -hex 24)
tmp=$(mktemp -d)
d(){ docker compose -p "$project" -f compose.yaml "$@"; }
trap 'd down -v >/dev/null 2>&1 || true; rm -f "$tmp/app.dump"; rmdir "$tmp"; unset LAB_DB_PASSWORD' EXIT
d up -d --wait source target
query(){ d exec -T "$1" psql -U app -d app -v ON_ERROR_STOP=1 -Atc "$2"; }
flyway(){ d run --rm -T --no-deps flyway "-url=jdbc:postgresql://$1:5432/app" "$2"; }
test "$(query source 'show server_version_num;')" = 160016
test "$(query target 'show server_version_num;')" = 180007
flyway source migrate
query source "insert into customers(email,status) values ('synthetic-upgrade@example.invalid','disabled');"
fingerprint="select count(*) || ':' || md5(string_agg(id || ':' || email || ':' || status, ',' order by id)) from customers;"
expected=$(query source "$fingerprint")
history=$(query source "select string_agg(version || ':' || checksum, ',' order by installed_rank) from flyway_schema_history where success and version is not null;")
# Use the newer pg_dump client over the isolated project network; restore into a fresh major version.
d exec -T target sh -c 'PGPASSWORD="$POSTGRES_PASSWORD" pg_dump -h source -U app -d app --format=custom' > "$tmp/app.dump"
test -s "$tmp/app.dump"
archive_sha=$(openssl dgst -sha256 "$tmp/app.dump" | awk '{print $NF}')
d exec -T target pg_restore -U app -d app --exit-on-error --single-transaction < "$tmp/app.dump"
test "$(query target "$fingerprint")" = "$expected"
test "$(query target "select string_agg(version || ':' || checksum, ',' order by installed_rank) from flyway_schema_history where success and version is not null;")" = "$history"
flyway target validate
flyway target migrate
test "$(query target 'select count(*) from flyway_schema_history where success and version is not null;')" = 3
test "$(query target "select count(*) from pg_indexes where indexname='customers_status_idx';")" = 1
if query target "insert into customers(email,status) values ('invalid@example.invalid','invalid');"; then echo 'Constraint did not survive upgrade' >&2; exit 1; fi
new_id=$(query target "insert into customers(email,status) values ('after-cutover@example.invalid','active') returning id;" | head -1)
test "$new_id" -gt 2
test "$(query target 'select count(*) from customers;')" = 3
test "$(query source "$fingerprint")" = "$expected"
echo "PASS: PostgreSQL 16.16 to 18.7 logical upgrade; data, Flyway history, index, constraint, sequence and unchanged source verified; archive SHA-256 $archive_sha"
