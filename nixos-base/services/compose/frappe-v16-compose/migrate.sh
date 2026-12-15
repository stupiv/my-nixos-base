#!/usr/bin/env bash
set -euo pipefail

run_migrate_hooks() {
  local phase="$1" hook
  for hook in "/opt/${phase}-migrate-"*.sh; do
    [ -e "$hook" ] || continue
    bash "$hook"
  done
}

: "${SITE:?SITE is required}"
: "${APPS:?APPS is required}"
: "${READONLY:?READONLY is required}"

if [ "$READONLY" = "1" ]; then
  echo "readOnlyMode is enabled; skipping app sync and migrate."
  exit 0
fi

: "${MARIADB_SOCKET:?MARIADB_SOCKET is required}"
: "${VALKEY_CACHE_SOCKET:?VALKEY_CACHE_SOCKET is required}"
: "${VALKEY_QUEUE_SOCKET:?VALKEY_QUEUE_SOCKET is required}"
: "${BENCH_HASH_FILE:?BENCH_HASH_FILE is required}"

rm -f "sites/$SITE/.site-migrated"

start=$SECONDS
until [ -f "sites/$SITE/.site-created" ]; do
  echo "Waiting for site $SITE to be created..."
  if (( SECONDS - start >= 600 )); then
    echo "site $SITE was not created in time" >&2
    exit 1
  fi
  sleep 5
done

bench_hash=$(cat "$BENCH_HASH_FILE")
if [ -z "$bench_hash" ]; then
  echo "Bench hash file is empty: $BENCH_HASH_FILE" >&2
  exit 1
fi

start=$SECONDS
until env/bin/python /opt/check-migrate-dependencies.py \
  "$SITE" "$VALKEY_CACHE_SOCKET" "$VALKEY_QUEUE_SOCKET" \
  >/dev/null 2>&1; do
  echo "Waiting for MariaDB and Valkey to become healthy..."
  if (( SECONDS - start >= 600 )); then
    echo "MariaDB or Valkey did not become healthy in time" >&2
    exit 1
  fi
  sleep 5
done

last_migrated_bench_hash="sites/$SITE/.last-migrated-bench-hash"
if [ -f "$last_migrated_bench_hash" ] && [ "$(cat "$last_migrated_bench_hash")" = "$bench_hash" ]; then
  echo "Bench hash $bench_hash is already migrated; skipping app sync and migrate."
  touch "sites/$SITE/.site-migrated"
  exit 0
fi

installed=$(bench --site "$SITE" list-apps -f json | jq -r --arg s "$SITE" '.[$s][]')

for app in $APPS; do
  if ! grep -qx "$app" <<< "$installed"; then
    echo "Installing new app: $app"
    bench --site "$SITE" install-app "$app"
  fi
done

run_migrate_hooks pre

echo "Running migrate for site $SITE"
bench --site "$SITE" migrate
run_migrate_hooks post

tmp=$(mktemp "${last_migrated_bench_hash}.XXXXXX")
trap 'rm -f -- "$tmp"' EXIT
printf '%s\n' "$bench_hash" > "$tmp"
mv -f -- "$tmp" "$last_migrated_bench_hash"
trap - EXIT

touch "sites/$SITE/.site-migrated"
