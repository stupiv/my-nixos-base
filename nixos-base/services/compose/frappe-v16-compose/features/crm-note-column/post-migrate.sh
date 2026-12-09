#!/usr/bin/env bash
set -euo pipefail

: "${SITE:?SITE is required}"
CRM_NOTE_COLUMN_ENABLED="${CRM_NOTE_COLUMN_ENABLED:-0}"

installed=$(bench --site "$SITE" list-apps -f json | jq -r --arg s "$SITE" '.[$s][]')

if [ "$CRM_NOTE_COLUMN_ENABLED" = "1" ]; then
  if ! grep -qx "frappe_compose_crm_note_column" <<< "$installed"; then
    bench --site "$SITE" install-app frappe_compose_crm_note_column
  fi
  bench --site "$SITE" execute frappe_compose_crm_note_column.install.install
elif grep -qx "frappe_compose_crm_note_column" <<< "$installed"; then
  bench --site "$SITE" uninstall-app frappe_compose_crm_note_column --yes
fi
