#!/usr/bin/env bash
set -euo pipefail

: "${CONTAINER:?CONTAINER is required}"

usage() {
  echo "usage: ${0##*/} run -- <command> [args...]" >&2
  echo "       ${0##*/} run -- <host script> [args...]" >&2
  exit 64
}

[ "${1:-}" = "run" ] && [ "${2:-}" = "--" ] || usage
shift 2
[ "$#" -gt 0 ] || usage

if [ "$(podman inspect --format '{{.State.Running}}' "$CONTAINER" 2>/dev/null)" != "true" ]; then
  echo "container $CONTAINER is not running" >&2
  exit 1
fi

if [ -f "$1" ]; then
  host_script=$1
  shift
  work=$(mktemp -d)
  container_dir=$(podman exec "$CONTAINER" mktemp -d)
  trap 'rm -rf -- "$work"; podman exec "$CONTAINER" rm -rf -- "$container_dir"' EXIT
  cp -- "$host_script" "$work/script"
  chmod 0755 "$work/script"
  podman cp -- "$work/script" "$CONTAINER:$container_dir/script"
  podman exec "$CONTAINER" bash -c 'exec "$@"' _ "$container_dir/script" "$@"
else
  podman exec "$CONTAINER" "$@"
fi
