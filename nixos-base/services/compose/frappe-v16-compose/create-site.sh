#!/usr/bin/env bash
set -euo pipefail

: "${SITE:?SITE is required}"
: "${MARIADB_SOCKET:?MARIADB_SOCKET is required}"
: "${VALKEY_CACHE_SOCKET:?VALKEY_CACHE_SOCKET is required}"
: "${VALKEY_QUEUE_SOCKET:?VALKEY_QUEUE_SOCKET is required}"
: "${READONLY:?READONLY is required}"

diagnose-site-account() {
  if [ -z "${DEBUG_LOG_FILE:-}" ]; then
    return
  fi
  if [ ! -f "sites/$SITE/site_config.json" ]; then
    echo "diagnostic skipped: sites/$SITE/site_config.json not found" >&2
  elif [ -z "${DB_PASSWORD:-}" ]; then
    echo "diagnostic skipped: DB_PASSWORD is not set" >&2
  else
    env/bin/python /opt/diagnose-create-site.py "sites/$SITE/site_config.json" \
      "$MARIADB_SOCKET" "$DB_PASSWORD" 2>&1 | tee -a "$DEBUG_LOG_FILE" || true
  fi
}

export start=$(date +%s)
until [[ -n `grep -hs ^ sites/common_site_config.json | jq -r ".db_socket // empty"` ]] && \
      [[ -n `grep -hs ^ sites/common_site_config.json | jq -r ".redis_cache // empty"` ]] && \
      [[ -n `grep -hs ^ sites/common_site_config.json | jq -r ".redis_queue // empty"` ]]; do
  echo "Waiting for sites/common_site_config.json to be created"
  sleep 5
  if (( $(date +%s) - start > 120 )); then
    echo "could not find sites/common_site_config.json with required keys"
    exit 1
  fi
done
echo "sites/common_site_config.json found"

if [ -f "sites/$SITE/.site-created" ]; then
  echo "Site $SITE already created; nothing to do"
elif [ "$READONLY" = "1" ]; then
  echo "ERROR: readOnlyMode is enabled but site $SITE does not exist yet." >&2
  echo "Refusing to create a new site in read-only mode; disable readOnlyMode first." >&2
  exit 1
elif [ -d "sites/$SITE" ]; then
  echo "ERROR: sites/$SITE exists but has no .site-created marker." >&2
  echo "A previous 'bench new-site' probably failed halfway, or the site" >&2
  echo "predates the marker convention. Refusing to touch it." >&2
  echo "" >&2
  diagnose-site-account
  echo "" >&2
  echo "Fix manually, then restart this service:" >&2
  echo "  - if the site is healthy:  touch sites/$SITE/.site-created" >&2
  echo "  - if it is half-created:   run the DROP statements printed above as MariaDB root," >&2
  echo "    remove sites/$SITE, then restart this service" >&2
  exit 1
else
  : "${INIT_ADMIN_PASSWORD:?INIT_ADMIN_PASSWORD is required for 'bench new-site'}"
  : "${DB_PASSWORD:?DB_PASSWORD is required for 'bench new-site'}"

  start=$SECONDS
  until env/bin/python /opt/check-create-site-dependencies.py \
    "$MARIADB_SOCKET" "$DB_PASSWORD" "$VALKEY_CACHE_SOCKET" "$VALKEY_QUEUE_SOCKET" \
    >/dev/null 2>&1; do
    echo "Waiting for MariaDB and Valkey to become healthy..."
    if (( SECONDS - start >= 600 )); then
      echo "MariaDB or Valkey did not become healthy in time" >&2
      exit 1
    fi
    sleep 5
  done

  if ! bench new-site --db-root-username=root \
    --admin-password="$INIT_ADMIN_PASSWORD" \
    --db-root-password="$DB_PASSWORD" \
    --set-default "$SITE"; then
    diagnose-site-account
    exit 1
  fi
  touch "sites/$SITE/.site-created"
fi
