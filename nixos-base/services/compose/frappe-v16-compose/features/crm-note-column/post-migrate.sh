#!/usr/bin/env bash
set -euo pipefail

: "${SITE:?SITE is required}"
CRM_NOTE_COLUMN_ENABLED="${CRM_NOTE_COLUMN_ENABLED:-0}"

if [ "$CRM_NOTE_COLUMN_ENABLED" = "1" ]; then
  bench set-config -g server_script_enabled true
fi

bench --site "$SITE" execute crm_note_column.manage
