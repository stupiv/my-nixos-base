#!/usr/bin/env bash
set -euo pipefail

: "${GCROOT:?GCROOT is required}"
: "${HASH_FILE:?HASH_FILE is required}"
: "${APPS_JSON:?APPS_JSON is required}"

die() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}

report_directory_chain() {
  local directory=$1 current=/ component mode owner
  local -a components=()
  directory=$(realpath -m -- "$directory" 2>/dev/null) || {
    report_directory_chain "$directory"
    die "cannot resolve directory: $directory"
  }
  IFS=/ read -r -a components <<< "${directory#/}"
  printf 'REPORT directory-chain path=%s\n' "$directory" >&2
  for component in "${components[@]}"; do
    [[ -n "$component" ]] || continue
    current="${current%/}/$component"
    if [[ -d "$current" ]]; then
      if ! read -r mode owner < <(stat -Lc '%a %U:%G' -- "$current" 2>/dev/null); then
        printf 'REPORT directory path=%s status=stat-failed\n' "$current" >&2
        continue
      fi
      printf 'REPORT directory path=%s owner=%s mode=%s\n' "$current" "$owner" "$mode" >&2
    else
      printf 'REPORT directory path=%s status=missing-or-inaccessible\n' "$current" >&2
    fi
  done
}

ensure_directory_tree() {
  local directory=$1 require_world_search=$2
  local current=/ component old_mode new_mode owner owner_uid mode_bits
  local -a components=()
  directory=$(realpath -m -- "$directory")
  IFS=/ read -r -a components <<< "${directory#/}"
  printf 'REPORT ensure-directory path=%s world-search=%s\n' "$directory" "$require_world_search" >&2

  for component in "${components[@]}"; do
    [[ -n "$component" ]] || continue
    current="${current%/}/$component"

    if [[ ! -d "$current" ]]; then
      printf 'REPORT action=create-directory path=%s mode=0755\n' "$current" >&2
      mkdir -- "$current" || {
        report_directory_chain "$(dirname -- "$current")"
        die "cannot create directory: $current"
      }
      chmod 0755 -- "$current" || die "cannot set new directory mode to 0755: $current"
    fi

    read -r old_mode owner_uid owner < <(stat -Lc '%a %u %U:%G' -- "$current" 2>/dev/null) \
      || {
        report_directory_chain "$(dirname -- "$current")"
        die "cannot inspect directory: $current"
      }
    mode_bits=$((8#$old_mode))
    printf 'REPORT directory-security path=%s owner-uid=%s owner=%s mode=%s group-or-other-write=%s\n' \
      "$current" "$owner_uid" "$owner" "$old_mode" "$(( (mode_bits & 18) != 0 ))" >&2
    [[ "$owner_uid" == 0 ]] || die "directory must be root-owned: $current (owner uid $owner_uid)"
    (( (mode_bits & 18) == 0 )) || die "directory must not be group- or other-writable: $current (mode $old_mode)"

    if [[ "$require_world_search" == 1 ]]; then
      mode_bits=$((8#$old_mode))
      if (( (mode_bits & 1) == 0 )); then
        printf 'REPORT action=add-other-execute path=%s owner=%s old-mode=%s\n' "$current" "$owner" "$old_mode" >&2
        chmod o+x -- "$current" || die "cannot add world-search permission to $current (check the report above)" || die "cannot add world-search permission to $current (check the report above)"
        new_mode=$(stat -Lc '%a' -- "$current")
        printf 'REPORT result=permissions-updated path=%s old-mode=%s new-mode=%s\n' "$current" "$old_mode" "$new_mode" >&2
      else
        printf 'REPORT result=already-world-searchable path=%s owner=%s mode=%s\n' "$current" "$owner" "$old_mode" >&2
      fi
    else
      printf 'REPORT result=directory-ready path=%s owner=%s mode=%s\n' "$current" "$owner" "$old_mode" >&2
    fi
  done

  printf '%s\n' "$directory"
}


: "${FRAPPE_BRANCH:?FRAPPE_BRANCH is required}"
: "${BUILD_IMAGE_TAG:?BUILD_IMAGE_TAG is required}"
: "${BENCH_INIT_SCRIPT:?BENCH_INIT_SCRIPT is required}"
FORCE="${FORCE:-0}"

GCROOT_PARENT=$(realpath -m -- "$(dirname "$GCROOT")" 2>/dev/null) || {
  report_directory_chain "$(dirname "$GCROOT")"
  die "cannot resolve GCROOT parent: $(dirname "$GCROOT")"
}
HASH_PARENT=$(realpath -m -- "$(dirname "$HASH_FILE")" 2>/dev/null) || {
  report_directory_chain "$(dirname "$HASH_FILE")"
  die "cannot resolve HASH_FILE parent: $(dirname "$HASH_FILE")"
}
case "$GCROOT_PARENT/" in
  /var/lib/*/) ;;
  *) die "GCROOT must resolve below /var/lib: $GCROOT_PARENT" ;;
esac
case "$HASH_PARENT/" in
  /var/lib/*/) ;;
  *) die "HASH_FILE must resolve below /var/lib: $HASH_PARENT" ;;
esac
GCROOT_DIR=$(ensure_directory_tree "$GCROOT_PARENT" 0)
HASH_DIR=$(ensure_directory_tree "$HASH_PARENT" 1)
GCROOT="$GCROOT_DIR/$(basename "$GCROOT")"
HASH_FILE="$HASH_DIR/$(basename "$HASH_FILE")"

printf 'REPORT hash-file-before-check\n' >&2
if [[ -e "$HASH_FILE" || -L "$HASH_FILE" ]]; then
  stat -c 'REPORT hash-file path=%n owner=%U:%G mode=%a type=%F' -- "$HASH_FILE" >&2 || true
fi
if [[ -L "$HASH_FILE" ]]; then
  die "HASH_FILE must not be a symlink: $HASH_FILE"
elif [[ -f "$HASH_FILE" ]]; then
  old_mode=$(stat -c '%a' -- "$HASH_FILE")
  [[ "$(stat -c '%h' -- "$HASH_FILE")" == 1 ]] || die "HASH_FILE must not have multiple hard links: $HASH_FILE"
  old_owner=$(stat -c '%u' -- "$HASH_FILE")
  if [[ "$old_owner" != 0 || "$old_mode" != 644 ]]; then
    printf 'REPORT action=secure-hash-file path=%s owner-uid=%s old-mode=%s target-owner=root target-mode=0644\n' "$HASH_FILE" "$old_owner" "$old_mode" >&2
    chown root:root -- "$HASH_FILE" || die "cannot make hash file root-owned: $HASH_FILE"
    chmod 0644 -- "$HASH_FILE" || die "cannot set hash file to mode 0644: $HASH_FILE"
  fi
  new_mode=$(stat -c '%a' -- "$HASH_FILE")
  printf 'REPORT hash-file path=%s owner=%s:%s old-mode=%s new-mode=%s\n' \
    "$HASH_FILE" "$(stat -c '%U' -- "$HASH_FILE")" "$(stat -c '%G' -- "$HASH_FILE")" "$old_mode" "$new_mode" >&2
elif [[ -e "$HASH_FILE" ]]; then
  die "HASH_FILE must be a regular file when it already exists: $HASH_FILE"
else
  printf 'REPORT hash-file path=%s action=create mode=0644\n' "$HASH_FILE" >&2
fi

IMAGE="docker.io/frappe/build:${BUILD_IMAGE_TAG}"

SPEC_HASH=$(cat "$APPS_JSON" <(echo "$FRAPPE_BRANCH") <(echo "$BUILD_IMAGE_TAG") | sha256sum | cut -c1-12)

if [[ $FORCE -eq 0 && -e "$HASH_FILE" && -e "$GCROOT" ]] \
   && [[ "$(cat "$HASH_FILE")" == "$SPEC_HASH" ]]; then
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
printf 'REPORT hash-file-created path=%s owner=%s:%s mode=%s\n' \
  "$HASH_FILE" "$(stat -c '%U' -- "$HASH_FILE")" "$(stat -c '%G' -- "$HASH_FILE")" "$(stat -c '%a' -- "$HASH_FILE")" >&2

echo "==> Store path: ${storePath}" >&2
echo "==> GC root:    ${GCROOT} -> $(readlink "$GCROOT")" >&2
echo "==> Hash file:  ${HASH_FILE}" >&2
