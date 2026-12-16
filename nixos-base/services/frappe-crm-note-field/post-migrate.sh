#!/usr/bin/env bash
set -euo pipefail

: "${SITE:?SITE is required}"
: "${BENCH_HASH_FILE:?BENCH_HASH_FILE is required}"
: "${CRM_NOTE_FIELD_HASH:?CRM_NOTE_FIELD_HASH is required}"

bench_hash=$(cat "$BENCH_HASH_FILE")
if [ -z "$bench_hash" ]; then
  echo "Bench hash file is empty: $BENCH_HASH_FILE" >&2
  exit 1
fi

managed_hash=$(printf '%s\n%s' "$bench_hash" "$CRM_NOTE_FIELD_HASH")
marker="sites/$SITE/.crm-note-field-hash"

if [ -f "$marker" ] && [ "$(cat "$marker")" = "$managed_hash" ]; then
  echo "CRM note field configuration is unchanged; skipping reconciliation."
  exit 0
fi

bench set-config -g server_script_enabled true
env/bin/python /opt/crm_note_field.py "$SITE"

tmp=$(mktemp "${marker}.XXXXXX")
trap 'rm -f -- "$tmp"' EXIT
printf '%s\n' "$managed_hash" > "$tmp"
mv -f -- "$tmp" "$marker"
trap - EXIT
