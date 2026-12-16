#!/usr/bin/env bash
set -euo pipefail

: "${GCROOT:?GCROOT is required}"
: "${HASH_FILE:?HASH_FILE is required}"
: "${APPS_JSON:?APPS_JSON is required}"
: "${FRAPPE_BRANCH:?FRAPPE_BRANCH is required}"
: "${BUILD_IMAGE_TAG:?BUILD_IMAGE_TAG is required}"
: "${BENCH_INIT_SCRIPT:?BENCH_INIT_SCRIPT is required}"
FORCE="${FORCE:-0}"

mkdir -p "$(dirname "$GCROOT")" "$(dirname "$HASH_FILE")"

IMAGE="docker.io/frappe/build:${BUILD_IMAGE_TAG}"

SPEC_HASH=$(cat "$APPS_JSON" <(echo "$FRAPPE_BRANCH") <(echo "$BUILD_IMAGE_TAG") | sha256sum | cut -c1-12)

if [[ $FORCE -eq 0 && -e "$HASH_FILE" && -e "$GCROOT" ]] \
   && [[ "$(cat "$HASH_FILE")" == "$SPEC_HASH" ]]; then
  if [[ -f "$HASH_FILE" && ! -L "$HASH_FILE" && "$(stat -c '%a' -- "$HASH_FILE")" != "644" ]]; then
    chmod 0644 -- "$HASH_FILE"
  fi
  echo "==> spec ${SPEC_HASH} unchanged, skipping (use FORCE=1 to rebuild)" >&2
  exit 0
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

USERNS_ARGS=()
if [[ $EUID -eq 0 ]]; then
  chmod 0777 "$work"
else
  USERNS_ARGS=("--userns=keep-id")
fi

podman run --rm \
  --name "frappe-bench-store-${SPEC_HASH}" \
  --security-opt=no-new-privileges \
  --pids-limit=2048 \
  -v "$work":/home/frappe/frappe-bench \
  -v "$(realpath "$APPS_JSON")":/opt/frappe/apps.json:ro \
  -v "$(realpath "$BENCH_INIT_SCRIPT")":/opt/bench-init.sh:ro \
  -e "FRAPPE_BRANCH=${FRAPPE_BRANCH}" \
  "${USERNS_ARGS[@]}" \
  "$IMAGE" \
  bash /opt/bench-init.sh || {
  build_status=$?
  if [[ -n "${DEBUG_LOG_FILE:-}" && -n "${BENCH_NETWORK_DIAGNOSTIC:-}" ]]; then
    {
      echo "==> Bench build failed (exit $build_status); $(date -u +%FT%TZ)"
      for network in default host; do
        echo "==> HTTPS connectivity using $network container networking"
        network_args=()
        if [[ $network == host ]]; then
          network_args=(--network=host)
        fi
        timeout 45 podman run --rm --pull=never \
          --security-opt=no-new-privileges --pids-limit=128 \
          "${network_args[@]}" \
          -v "$(realpath "$BENCH_NETWORK_DIAGNOSTIC")":/opt/diagnose-bench-network.py:ro \
          --entrypoint python3 "$IMAGE" /opt/diagnose-bench-network.py \
          || echo "Diagnostic container failed or timed out ($?)"
      done
    } 2>&1 | tee "$DEBUG_LOG_FILE" || true
  fi
  exit "$build_status"
}

if [[ ! -d "$work/apps/frappe" ]]; then
  echo "ERROR: bench init did not produce apps/frappe — aborting" >&2
  exit 1
fi

storePath=$(nix store add-path --name "frappe-bench-${FRAPPE_BRANCH}-${SPEC_HASH}" "$work")
nix-store --add-root "$GCROOT" --realise "$storePath" >/dev/null

tmp="$(mktemp "${HASH_FILE}.XXXXXX")"
printf '%s\n' "$SPEC_HASH" > "$tmp"
chmod 0644 -- "$tmp"
mv -f "$tmp" "$HASH_FILE"

echo "==> Store path: ${storePath}" >&2
echo "==> GC root:    ${GCROOT} -> $(readlink "$GCROOT")" >&2
echo "==> Hash file:  ${HASH_FILE}" >&2
