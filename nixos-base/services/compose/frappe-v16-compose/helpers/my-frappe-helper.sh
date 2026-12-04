#!/usr/bin/env bash
case "${1:-}" in
  copy-bench) shift; exec my-frappe-helper-copy-bench "$@" ;;
  *) echo "Usage: my-frappe-helper copy-bench [options]" >&2; exit 2 ;;
esac
