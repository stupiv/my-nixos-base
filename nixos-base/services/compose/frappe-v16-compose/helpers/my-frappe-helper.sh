#!/usr/bin/env bash
set -euo pipefail

: "${COPY_BENCH:?COPY_BENCH is required}"

case "${1:-}" in
  copy-bench) shift; exec "$COPY_BENCH" "$@" ;;
  *) echo "Usage: my-frappe-helper copy-bench [options]" >&2; exit 2 ;;
esac
