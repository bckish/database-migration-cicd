#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
export LAB_MONGO_ADMIN=$(openssl rand -hex 24)
app_password=$(openssl rand -hex 24)
project="mongo-lab-$(date +%s)-$$"
d(){ docker compose --project-name "$project" "$@"; }
trap 'd down -v >/dev/null 2>&1 || true; unset LAB_MONGO_ADMIN' EXIT
d up -d
admin(){ d exec -T mongo mongosh --quiet --username lab-admin --password "$LAB_MONGO_ADMIN" --authenticationDatabase admin "$@"; }
wait_ready(){ for _ in $(seq 1 90); do if admin --eval 'if (db.adminCommand({ping:1}).ok !== 1) quit(1)' >/dev/null 2>&1; then return; fi; sleep 1; done; echo 'MongoDB not ready' >&2; return 1; }
wait_ready
d exec -T -e LAB_MONGO_APP="$app_password" mongo mongosh --quiet --username lab-admin --password "$LAB_MONGO_ADMIN" --authenticationDatabase admin --file /lab/bootstrap.js >/dev/null
if d exec -T mongo mongosh --quiet --eval 'db.getSiblingDB("checkout").orders.findOne({})' >/dev/null 2>&1; then echo 'Unexpected unauthenticated query' >&2; exit 1; fi
app(){ d exec -T -e VERIFY_MODE="$1" mongo mongosh --quiet --username checkout-app --password "$app_password" --authenticationDatabase checkout --file /lab/verify.js; }
app write
d restart mongo
wait_ready
app read
echo 'PASS: MongoDB authentication, document validation, uniqueness, update and restart persistence verified'
