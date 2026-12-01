#!/usr/bin/env bash
set -euo pipefail

# Values injected as container environment variables (see Nix module):
#   SITE                      (required) the Frappe site name
#   APPS                      (required) space-separated list of enabled apps (install loop)
#   READONLY                  (required) "1" when read-only mode is enabled, else "0"
#   MARIADB_SOCKET            (required for writable migrations)
#   VALKEY_CACHE_SOCKET       (required for writable migrations)
#   VALKEY_QUEUE_SOCKET       (required for writable migrations)
#   LOGIN_WITH_EMAIL_LINK     (required for writable migrations; "1" or "0")
#   DISABLE_USER_PASS_LOGIN   (required for writable migrations; "1" or "0")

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
: "${LOGIN_WITH_EMAIL_LINK:?LOGIN_WITH_EMAIL_LINK is required}"
: "${DISABLE_USER_PASS_LOGIN:?DISABLE_USER_PASS_LOGIN is required}"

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

for app in $APPS; do
  if ! grep -qx "$app" <<< "$installed"; then
    echo "Installing new app: $app"
    bench --site "$SITE" install-app "$app"
  fi
done

echo "Running migrate for site $SITE"
bench --site "$SITE" migrate

bench --site "$SITE" execute "frappe.db.set_single_value('System Settings', 'login_with_email_link', $LOGIN_WITH_EMAIL_LINK)"
bench --site "$SITE" execute "frappe.db.set_single_value('System Settings', 'disable_user_pass_login', $DISABLE_USER_PASS_LOGIN)"
bench --site "$SITE" execute "frappe.get_doc('System Settings').save()"

touch "sites/$SITE/.site-migrated"
