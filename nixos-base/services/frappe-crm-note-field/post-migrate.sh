#!/usr/bin/env bash
set -euo pipefail

: "${SITE:?SITE is required}"
: "${BENCH_HASH_FILE:?BENCH_HASH_FILE is required}"
: "${CRM_NOTE_COLUMN_HASH:?CRM_NOTE_COLUMN_HASH is required}"

bench_hash=$(cat "$BENCH_HASH_FILE")
if [ -z "$bench_hash" ]; then
  echo "Bench hash file is empty: $BENCH_HASH_FILE" >&2
  exit 1
fi

managed_hash=$(printf '%s\n%s' "$bench_hash" "$CRM_NOTE_COLUMN_HASH")
marker="sites/$SITE/.crm-note-column-hash"

if [ -f "$marker" ] && [ "$(cat "$marker")" = "$managed_hash" ]; then
  echo "CRM note field configuration is unchanged; skipping reconciliation."
  exit 0
fi

bench set-config -g server_script_enabled true
bench --site "$SITE" execute crm_note_column.manage

tmp=$(mktemp "${marker}.XXXXXX")
trap 'rm -f -- "$tmp"' EXIT
printf '%s\n' "$managed_hash" > "$tmp"
mv -f -- "$tmp" "$marker"
trap - EXIT
