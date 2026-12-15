#!/usr/bin/env bash
set -euo pipefail

: "${SITE:?SITE is required}"
: "${VALKEY_CACHE_SOCKET:?VALKEY_CACHE_SOCKET is required}"
: "${VALKEY_QUEUE_SOCKET:?VALKEY_QUEUE_SOCKET is required}"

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

installed=$(bench --site "$SITE" list-apps -f json | jq -r --arg s "$SITE" '.[$s][]')

if grep -qx "frappe_compose_crm_note_column" <<< "$installed"; then
  bench --site "$SITE" uninstall-app frappe_compose_crm_note_column --yes
fi
