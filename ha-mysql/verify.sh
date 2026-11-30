#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
[[ -z ${DOCKER_HOST:-} || $DOCKER_HOST == unix://* ]]
[[ $(docker context inspect --format '{{.Endpoints.docker.Host}}') == unix://* ]]
export LAB_ROOT_PASSWORD=$(openssl rand -hex 24)
repl_password=$(openssl rand -hex 16)
project="mysql-ha-$(date +%s)-$$"
d(){ docker compose -p "$project" "$@"; }
trap 'd down --volumes --remove-orphans' EXIT
sql(){ local node=$1; shift; d exec -T "$node" sh -ec 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" exec mysql -h127.0.0.1 -uroot -N -B -e "$1"' sh "$*"; }
d up -d
for node in primary replica; do
  for _ in $(seq 1 90); do
    if sql "$node" 'SELECT 1' >/dev/null 2>&1; then break; fi; sleep 2
  done
  test "$(sql "$node" 'SELECT 1')" = 1
done
sql primary "SET SESSION sql_log_bin=0; CREATE USER 'replication'@'%' IDENTIFIED BY '$repl_password'; GRANT REPLICATION SLAVE ON *.* TO 'replication'@'%';"
sql replica "SET GLOBAL super_read_only=ON; CHANGE REPLICATION SOURCE TO SOURCE_HOST='primary', SOURCE_USER='replication', SOURCE_PASSWORD='$repl_password', SOURCE_AUTO_POSITION=1, GET_SOURCE_PUBLIC_KEY=1; START REPLICA;"
sql primary 'CREATE DATABASE lab; CREATE TABLE lab.records (id INT PRIMARY KEY, value VARCHAR(32)); INSERT INTO lab.records VALUES (1,"first"),(2,"second");'
gtid=$(sql primary 'SELECT @@GLOBAL.gtid_executed')
test "$(sql replica "SELECT WAIT_FOR_EXECUTED_GTID_SET('$gtid',60)")" = 0
test "$(sql replica 'SELECT COUNT(*) FROM lab.records')" = 2
test "$(sql replica 'SELECT @@GLOBAL.super_read_only')" = 1
if sql replica 'INSERT INTO lab.records VALUES (99,"blocked")' >/dev/null 2>&1; then echo 'Replica unexpectedly writable' >&2; exit 1; fi
d stop primary
test -z "$(d ps --status running -q primary)"
sql replica 'STOP REPLICA; SET GLOBAL super_read_only=OFF; SET GLOBAL read_only=OFF; INSERT INTO lab.records VALUES (3,"promoted");'
test "$(sql replica 'SELECT GROUP_CONCAT(value ORDER BY id) FROM lab.records')" = first,second,promoted
echo 'PASS: MySQL GTID replication, read-only enforcement, stopped source and manual replica promotion preserved all records'
