#!/usr/bin/env bash
set -euo pipefail

: "${SITE:?SITE is required}"

installed=$(bench --site "$SITE" list-apps -f json | jq -r --arg s "$SITE" '.[$s][]')

if grep -qx "frappe_compose_crm_note_column" <<< "$installed"; then
  bench --site "$SITE" uninstall-app frappe_compose_crm_note_column --yes
fi
