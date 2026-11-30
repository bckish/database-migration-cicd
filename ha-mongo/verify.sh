#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
[[ -z ${DOCKER_HOST:-} || $DOCKER_HOST == unix://* ]]
[[ $(docker context inspect --format '{{.Endpoints.docker.Host}}') == unix://* ]]
export LAB_PASSWORD=$(openssl rand -hex 24)
export LAB_ADMIN_PASSWORD=$(openssl rand -hex 24)
project="mongo-ha-$(date +%s)-$$"
d(){ docker compose -p "$project" "$@"; }
trap 'd down --volumes --remove-orphans' EXIT
local_js(){ local node=$1; shift; d exec -T "$node" mongosh --quiet 'mongodb://127.0.0.1:27017/?directConnection=true&serverSelectionTimeoutMS=3000' --eval "function check(c){if(!c)throw new Error('verification failed')} $*"; }
cluster_js(){ local node=$1 hosts=$2; shift 2; d exec -T "$node" sh -ec 'exec mongosh --quiet "mongodb://$1/admin?replicaSet=lab&serverSelectionTimeoutMS=5000" --username lab --password "$LAB_PASSWORD" --eval "$2"' sh "$hosts" "function check(c){if(!c)throw new Error('verification failed')} $*"; }
d run --rm init
d up -d mongo1 mongo2 mongo3
for node in mongo1 mongo2 mongo3; do
  for _ in $(seq 1 90); do
    if local_js "$node" 'check(db.adminCommand({ping:1}).ok === 1)' >/dev/null 2>&1; then break; fi; sleep 2
  done
  local_js "$node" 'check(db.adminCommand({ping:1}).ok === 1)'
done
local_js mongo1 'check(rs.initiate({_id:"lab",members:[{_id:0,host:"mongo1:27017",priority:2},{_id:1,host:"mongo2:27017"},{_id:2,host:"mongo3:27017"}]}).ok === 1)'
for _ in $(seq 1 90); do
  if local_js mongo1 'check(db.hello().isWritablePrimary)' >/dev/null 2>&1; then break; fi; sleep 2
done
local_js mongo1 'check(db.hello().isWritablePrimary)'
local_js mongo1 'db.getSiblingDB("admin").createUser({user:"lab-admin",pwd:process.env.LAB_ADMIN_PASSWORD,roles:[{role:"userAdminAnyDatabase",db:"admin"}]},{w:"majority",wtimeout:30000})'
d exec -T mongo1 sh -ec 'exec mongosh --quiet "mongodb://127.0.0.1:27017/admin?directConnection=true" --username lab-admin --password "$LAB_ADMIN_PASSWORD" --eval "$1"' sh 'db.createUser({user:"lab",pwd:process.env.LAB_PASSWORD,roles:[{role:"readWrite",db:"records"}]},{w:"majority",wtimeout:30000})'
hosts=mongo1:27017,mongo2:27017,mongo3:27017
cluster_js mongo1 "$hosts" 'check(db.hello().primary === "mongo1:27017"); check(db.getSiblingDB("records").items.insertMany([{_id:1,value:"first"},{_id:2,value:"second"}],{writeConcern:{w:"majority",wtimeout:30000}}).acknowledged)'
d stop mongo1
test -z "$(d ps --status running -q mongo1)"
hosts=mongo2:27017,mongo3:27017
for _ in $(seq 1 90); do
  if cluster_js mongo2 "$hosts" 'check(db.hello().isWritablePrimary)' >/dev/null 2>&1; then break; fi; sleep 2
done
cluster_js mongo2 "$hosts" 'const h=db.hello(); check(h.isWritablePrimary && h.primary !== "mongo1:27017"); const c=db.getSiblingDB("records").items; check(c.countDocuments()===2); check(c.insertOne({_id:3,value:"after-election"},{writeConcern:{w:"majority",wtimeout:30000}}).acknowledged); check(c.countDocuments()===3); print("PASS: authenticated MongoDB three-member election, majority records retained and majority write accepted by new primary")'
