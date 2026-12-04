#!/usr/bin/env bash
set -euo pipefail
SUDO_USER=${SUDO_USER-}

usage() {
  cat <<'USAGE'
Usage:
  my-frappe-helper copy-bench \
    --target-host HOST \
    --host-bench-dir PATH \
    --host-bench-hash-path PATH \
    --target-bench-dir PATH \
    --target-bench-hash-path PATH

Internal target operation:
  my-frappe-helper receive-bench \
    --target-bench-dir PATH \
    --target-bench-hash-path PATH \
    --store-path PATH \
    --spec-hash HASH
USAGE
}

die() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}

validate_absolute_path() {
  local option_name=$1
  local path=$2
  [[ "$path" == /* && "$path" != / && "$path" != */ && "$path" != *
  case "/$path/" in
    *"/../"*|*"/./"*) die "$option_name must not contain . or .. path components" ;;
  esac
}

validate_frappe_host_path() {
  local option_name=$1
  local path=$2
  local resolved_parent
  validate_absolute_path "$option_name" "$path"
  resolved_parent=$(realpath -m -- "$(dirname -- "$path")" 2>/dev/null) || {
    report_directory_chain "$(dirname -- "$path")"
    die "cannot resolve $option_name parent; inspect the path report above"
  }
  case "$resolved_parent/" in
    /var/lib/*/) ;;
    *) die "$option_name parent must resolve below /var/lib (resolved parent: $resolved_parent)" ;;
  esac
}

validate_var_lib_path_syntax() {
  local option_name=$1
  local path=$2
  validate_absolute_path "$option_name" "$path"
  case "$path/" in
    /var/lib/*/) ;;
    *) die "$option_name must be below /var/lib" ;;
  esac
}

report_directory_chain() {
  local directory=$1 current=/ component mode owner
  local -a components=()
  directory=$(realpath -m -- "$directory" 2>/dev/null || printf '%s' "$directory")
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
      if [[ ! "$mode" =~ ^[0-7]+$ ]]; then
        printf 'REPORT directory path=%s owner=%s mode=unknown\n' "$current" "$owner" >&2
        continue
      fi
      printf 'REPORT directory path=%s owner=%s mode=%s other-search=%s\n' \
        "$current" "$owner" "$mode" "$(( (8#$mode & 1) != 0 ))" >&2
    else
      printf 'REPORT directory path=%s status=missing-or-inaccessible\n' "$current" >&2
    fi
  done
}

ensure_directory_tree() {
  local directory=$1 require_world_search=$2
  local current=/ component old_mode new_mode owner owner_uid mode_bits
  local -a components=()
  directory=$(realpath -m -- "$directory" 2>/dev/null) || {
    report_directory_chain "$directory"
    die "cannot resolve directory: $directory"
  }
  IFS=/ read -r -a components <<< "${directory#/}"
  printf 'REPORT ensure-directory path=%s world-search=%s\n' "$directory" "$require_world_search" >&2
  for component in "${components[@]}"; do
    [[ -n "$component" ]] || continue
    current="${current%/}/$component"
    if [[ ! -d "$current" ]]; then
      printf 'REPORT action=create-directory path=%s mode=0755\n' "$current" >&2
      mkdir -- "$current" || {
        report_directory_chain "$(dirname -- "$current")"
        die "cannot create directory: $current (try running copy-bench with sudo)"
      }
      chmod 0755 -- "$current" || die "cannot set new directory mode to 0755: $current"
    fi
    read -r old_mode owner_uid owner < <(stat -Lc '%a %u %U:%G' -- "$current" 2>/dev/null) || {
      report_directory_chain "$(dirname -- "$current")"
      die "cannot inspect directory: $current"
    }
    mode_bits=$((8#$old_mode))
    printf 'REPORT directory-security path=%s owner-uid=%s owner=%s mode=%s group-or-other-write=%s\n' \
      "$current" "$owner_uid" "$owner" "$old_mode" "$(( (mode_bits & 18) != 0 ))" >&2
    [[ "$owner_uid" == 0 ]] || die "directory must be root-owned before privileged transfer: $current (owner uid $owner_uid)"
    (( (mode_bits & 18) == 0 )) || die "directory must not be group- or other-writable before privileged transfer: $current (mode $old_mode)"
    if [[ "$require_world_search" == 1 ]]; then
      mode_bits=$((8#$old_mode))
      if (( (mode_bits & 1) == 0 )); then
        printf 'REPORT action=add-other-execute path=%s owner=%s old-mode=%s\n' "$current" "$owner" "$old_mode" >&2
        chmod o+x -- "$current" || die "cannot add world-search permission to $current (try running copy-bench with sudo)"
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

report_file() {
  local path=$1
  if [[ -e "$path" || -L "$path" ]]; then
    stat -c 'REPORT file path=%n owner=%U:%G mode=%a type=%F' -- "$path" >&2 || true
  else
    printf 'REPORT file path=%s status=missing\n' "$path" >&2
  fi
}

verify_configured_instance_paths() {
  local bench_dir=$1
  local hash_path=$2
  local config_file=/etc/my-frappe-helper/bench-targets.json

  [[ -r "$config_file" ]] || die "Frappe helper target allowlist is missing or unreadable: $config_file"
  jq -e --arg benchDir "$bench_dir" --arg hashPath "$hash_path" \
    'any(.[]; .benchDir == $benchDir and .benchHashPath == $hashPath)' \
    "$config_file" >/dev/null \
    || die "bench and hash paths are not an enabled Frappe instance on this host"
}

parse_options() {
  while (($#)); do
    case "$1" in
      --target-host)
        (($# >= 2)) || die "--target-host requires a value"
        target_host=$2
        shift 2 ;;
      --host-bench-dir)
        (($# >= 2)) || die "--host-bench-dir requires a value"
        host_bench_dir=$2
        shift 2 ;;
      --host-bench-hash-path)
        (($# >= 2)) || die "--host-bench-hash-path requires a value"
        host_bench_hash_path=$2
        shift 2 ;;
      --target-bench-dir)
        (($# >= 2)) || die "--target-bench-dir requires a value"
        target_bench_dir=$2
        shift 2 ;;
      --target-bench-hash-path)
        (($# >= 2)) || die "--target-bench-hash-path requires a value"
        target_bench_hash_path=$2
        shift 2 ;;
      --store-path)
        (($# >= 2)) || die "--store-path requires a value"
        store_path=$2
        shift 2 ;;
      --spec-hash)
        (($# >= 2)) || die "--spec-hash requires a value"
        spec_hash=$2
        shift 2 ;;
      --help|-h)
        usage
        exit 0 ;;
      *)
        die "unexpected argument: $1" ;;
    esac
  done
}

ssh_as_invoker() {
  if [[ "$EUID" -eq 0 && -n "$SUDO_USER" && "$SUDO_USER" != root ]]; then
    sudo -u "$SUDO_USER" -H -- ssh "$@"
  else
    ssh "$@"
  fi
}

copy_bench() {
  target_host= host_bench_dir= host_bench_hash_path=
  target_bench_dir= target_bench_hash_path=
  parse_options "$@"
  [[ -n "$target_host" ]] || die "--target-host is required"
  [[ -n "$host_bench_dir" ]] || die "--host-bench-dir is required"
  [[ -n "$host_bench_hash_path" ]] || die "--host-bench-hash-path is required"
  [[ -n "$target_bench_dir" ]] || die "--target-bench-dir is required"
  [[ -n "$target_bench_hash_path" ]] || die "--target-bench-hash-path is required"
  [[ "$target_host" != -* && "$target_host" != *[[:space:]]* && "$target_host" != *://* ]] \
    || die "--target-host must be an SSH destination such as user@host or an SSH config alias"
  validate_frappe_host_path "--host-bench-dir" "$host_bench_dir"
  validate_frappe_host_path "--host-bench-hash-path" "$host_bench_hash_path"
  verify_configured_instance_paths "$host_bench_dir" "$host_bench_hash_path"
  validate_var_lib_path_syntax "--target-bench-dir" "$target_bench_dir"
  validate_var_lib_path_syntax "--target-bench-hash-path" "$target_bench_hash_path"
  source_bench_resolved=$(realpath -m -- "$host_bench_dir")
  source_hash_resolved=$(realpath -m -- "$host_bench_hash_path")
  [[ "$source_bench_resolved" != "$source_hash_resolved" ]] || die "source bench and hash paths must be different"
  case "$source_hash_resolved/" in
    "$source_bench_resolved/"*) die "source hash file must not be inside the read-only bench store path" ;;
  esac

  printf 'REPORT source-bench-path\n' >&2
  report_directory_chain "$(dirname -- "$host_bench_dir")"
  report_file "$host_bench_dir"
  [[ -L "$host_bench_dir" ]] || die "--host-bench-dir must be an existing Nix GC-root symlink"
  store_path=$(realpath -e -- "$host_bench_dir") || die "cannot resolve source bench GC root"
  [[ "$store_path" == /nix/store/* ]] || die "source bench GC root does not point into /nix/store"
  [[ -d "$store_path/apps/frappe" ]] || die "source store path does not contain apps/frappe: $store_path"

  printf 'REPORT source-hash-path\n' >&2
  hash_parent=$(ensure_directory_tree "$(dirname -- "$host_bench_hash_path")" 1)
  host_bench_hash_path="$hash_parent/$(basename -- "$host_bench_hash_path")"
  report_file "$host_bench_hash_path"
  [[ ! -L "$host_bench_hash_path" ]] || die "source hash path must not be a symlink"
  [[ -f "$host_bench_hash_path" && -r "$host_bench_hash_path" ]] \
    || die "source hash file is missing or unreadable; inspect the permission report above"
  hash_mode=$(stat -c '%a' -- "$host_bench_hash_path")
  hash_links=$(stat -c '%h' -- "$host_bench_hash_path")
  hash_owner=$(stat -c '%u' -- "$host_bench_hash_path")
  hash_mode_bits=$((8#$hash_mode))
  [[ "$hash_links" == 1 ]] || die "source hash file has multiple hard links; refusing to change or transfer it"
  if [[ "$hash_owner" != 0 ]] || (( (hash_mode_bits & 4) == 0 || (hash_mode_bits & 18) != 0 )); then
    printf 'REPORT action=secure-hash-file path=%s owner-uid=%s old-mode=%s target-owner=root target-mode=0644\n' \
      "$host_bench_hash_path" "$hash_owner" "$hash_mode" >&2
    [[ "$EUID" -eq 0 ]] || die "source hash file needs root ownership, world-read, and no group/other write; rerun copy-bench with sudo"
    chown root:root -- "$host_bench_hash_path" || die "cannot make source hash root-owned: $host_bench_hash_path"
    chmod 0644 -- "$host_bench_hash_path" || die "cannot set source hash mode to 0644: $host_bench_hash_path"
  fi
  printf 'REPORT source-hash-ready path=%s owner=%s:%s mode=%s\n' \
    "$host_bench_hash_path" "$(stat -c '%U' -- "$host_bench_hash_path")" "$(stat -c '%G' -- "$host_bench_hash_path")" "$(stat -c '%a' -- "$host_bench_hash_path")" >&2
  spec_hash=$(<"$host_bench_hash_path")
  [[ "$spec_hash" =~ ^[a-f0-9]{12}$ ]] || die "source hash file must contain exactly 12 lowercase hexadecimal characters"
  [[ "${store_path##*-}" == "$spec_hash" ]] || die "source hash file does not match the bench store path"

  closure_text=$(nix-store --query --requisites "$store_path") || die "could not query the source Nix store closure"
  mapfile -t closure_paths <<< "$closure_text"
  [[ -n "$closure_text" ]] || die "source Nix store closure is empty"

  local -a remote_args=(
    sudo -n -- /run/current-system/sw/bin/my-frappe-helper receive-bench
    --target-bench-dir "$target_bench_dir"
    --target-bench-hash-path "$target_bench_hash_path"
    --store-path "$store_path"
    --spec-hash "$spec_hash"
  )
  local remote_command
  printf -v remote_command '%q ' "${remote_args[@]}"
  printf 'REPORT transfer target=%s store-path=%s closure-items=%s\n' \
    "$target_host" "$store_path" "$(printf '%s\n' "${#closure_paths[@]}")" >&2
  nix-store --export "${closure_paths[@]}" | ssh_as_invoker "$target_host" "$remote_command"
  printf '==> Bench copy completed successfully.\n' >&2
}

receive_bench() {
  [[ "$EUID" -eq 0 ]] || die "receive-bench must be invoked through the target's narrow sudo rule"
  target_bench_dir= target_bench_hash_path= store_path= spec_hash=
  parse_options "$@"
  [[ -n "$target_bench_dir" ]] || die "--target-bench-dir is required"
  [[ -n "$target_bench_hash_path" ]] || die "--target-bench-hash-path is required"
  [[ -n "$store_path" ]] || die "--store-path is required"
  [[ "$spec_hash" =~ ^[a-f0-9]{12}$ ]] || die "--spec-hash must contain 12 lowercase hexadecimal characters"
  validate_frappe_host_path "--target-bench-dir" "$target_bench_dir"
  validate_frappe_host_path "--target-bench-hash-path" "$target_bench_hash_path"
  verify_configured_instance_paths "$target_bench_dir" "$target_bench_hash_path"
  target_bench_resolved=$(realpath -m -- "$target_bench_dir")
  target_hash_resolved=$(realpath -m -- "$target_bench_hash_path")
  [[ "$target_bench_resolved" != "$target_hash_resolved" ]] || die "target bench and hash paths must be different"
  case "$target_hash_resolved/" in
    "$target_bench_resolved/"*) die "target hash file must not be inside the read-only bench store path" ;;
  esac
  store_path=$(realpath -m -- "$store_path")
  [[ "$store_path" == /nix/store/* ]] || die "--store-path must resolve inside /nix/store"
  [[ "${store_path##*-}" == "$spec_hash" ]] || die "--spec-hash does not match the store path"

  printf 'REPORT target-bench-parent before\n' >&2
  report_directory_chain "$(dirname -- "$target_bench_dir")"
  target_parent=$(ensure_directory_tree "$(dirname -- "$target_bench_dir")" 0)
  target_bench_dir="$target_parent/$(basename -- "$target_bench_dir")"

  printf 'REPORT target-hash-parent before-and-after\n' >&2
  hash_parent=$(ensure_directory_tree "$(dirname -- "$target_bench_hash_path")" 1)
  target_bench_hash_path="$hash_parent/$(basename -- "$target_bench_hash_path")"

  report_file "$target_bench_dir"
  if [[ -e "$target_bench_dir" || -L "$target_bench_dir" ]]; then
    [[ -L "$target_bench_dir" ]] || die "target bench path exists and is not a symlink: $target_bench_dir"
    existing_store_path=$(realpath -e -- "$target_bench_dir") || die "target bench path is a broken symlink: $target_bench_dir"
    [[ "$existing_store_path" == /nix/store/* ]] || die "target bench symlink does not point into /nix/store"
  fi
  report_file "$target_bench_hash_path"
  [[ ! -L "$target_bench_hash_path" ]] || die "target hash path must not be a symlink"
  [[ ! -d "$target_bench_hash_path" ]] || die "target hash path must not be a directory"
  if [[ -e "$target_bench_hash_path" ]]; then
    [[ -f "$target_bench_hash_path" ]] || die "target hash path must be a regular file"
    [[ "$(stat -c '%h' -- "$target_bench_hash_path")" == 1 ]] || die "target hash file has multiple hard links"
  fi
  report_file "$target_bench_hash_path"

  printf 'REPORT import store-closure begin store-path=%s\n' "$store_path" >&2
  nix-store --import >/dev/null || die "Nix store import failed; the target bench root and hash file have not been updated"
  [[ -d "$store_path/apps/frappe" ]] || die "imported store path does not contain apps/frappe: $store_path"
  printf 'REPORT import store-closure complete\n' >&2

  nix-store --add-root "$target_bench_dir" --realise "$store_path" >/dev/null \
    || die "could not create or update the target GC root: $target_bench_dir"
  actual_store_path=$(readlink -e -- "$target_bench_dir")
  [[ "$actual_store_path" == "$store_path" ]] || die "target GC root points to $actual_store_path, expected $store_path"

  [[ ! -e "$target_bench_hash_path" || -f "$target_bench_hash_path" ]] \
    || die "target hash path exists but is not a regular file"
  if [[ -f "$target_bench_hash_path" ]]; then
    [[ "$(stat -c '%h' -- "$target_bench_hash_path")" == 1 ]] \
      || die "target hash file has multiple hard links; refusing to replace it"
  fi
  hash_tmp=$(mktemp "${target_bench_hash_path}.XXXXXX")
  trap 'rm -f -- "$hash_tmp"' EXIT
  printf '%s\n' "$spec_hash" > "$hash_tmp"
  chmod 0644 -- "$hash_tmp"
  mv -f -- "$hash_tmp" "$target_bench_hash_path" || die "cannot publish target hash file: $target_bench_hash_path"
  trap - EXIT

  printf 'REPORT target-result\n' >&2
  report_file "$target_bench_dir"
  report_file "$target_bench_hash_path"
  printf '==> Target GC root: %s -> %s\n' "$target_bench_dir" "$actual_store_path" >&2
  printf '==> Target hash:    %s\n' "$target_bench_hash_path" >&2
}

case "${1:-}" in
  copy-bench)
    shift
    copy_bench "$@"
    ;;
  receive-bench)
    shift
    receive_bench "$@"
    ;;
  -h|--help)
    usage
    ;;
  *)
    usage >&2
    exit 2
    ;;
esac
\n'* ]] \
    || die "$option_name must be an absolute non-root path without a trailing slash"
  case "/$path/" in
    *"/../"*|*"/./"*) die "$option_name must not contain . or .. path components" ;;
  esac
}

validate_frappe_host_path() {
  local option_name=$1
  local path=$2
  local resolved_parent
  validate_absolute_path "$option_name" "$path"
  resolved_parent=$(realpath -m -- "$(dirname -- "$path")" 2>/dev/null) || {
    report_directory_chain "$(dirname -- "$path")"
    die "cannot resolve $option_name parent; inspect the path report above"
  }
  case "$resolved_parent/" in
    /var/lib/*/) ;;
    *) die "$option_name parent must resolve below /var/lib (resolved parent: $resolved_parent)" ;;
  esac
}

report_directory_chain() {
  local directory=$1 current=/ component mode owner
  local -a components=()
  directory=$(realpath -m -- "$directory" 2>/dev/null || printf '%s' "$directory")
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
      if [[ ! "$mode" =~ ^[0-7]+$ ]]; then
        printf 'REPORT directory path=%s owner=%s mode=unknown\n' "$current" "$owner" >&2
        continue
      fi
      printf 'REPORT directory path=%s owner=%s mode=%s other-search=%s\n' \
        "$current" "$owner" "$mode" "$(( (8#$mode & 1) != 0 ))" >&2
    else
      printf 'REPORT directory path=%s status=missing-or-inaccessible\n' "$current" >&2
    fi
  done
}

ensure_directory_tree() {
  local directory=$1 require_world_search=$2
  local current=/ component old_mode new_mode owner owner_uid mode_bits
  local -a components=()
  directory=$(realpath -m -- "$directory" 2>/dev/null) || {
    report_directory_chain "$directory"
    die "cannot resolve directory: $directory"
  }
  IFS=/ read -r -a components <<< "${directory#/}"
  printf 'REPORT ensure-directory path=%s world-search=%s\n' "$directory" "$require_world_search" >&2
  for component in "${components[@]}"; do
    [[ -n "$component" ]] || continue
    current="${current%/}/$component"
    if [[ ! -d "$current" ]]; then
      printf 'REPORT action=create-directory path=%s mode=0755\n' "$current" >&2
      mkdir -- "$current" || {
        report_directory_chain "$(dirname -- "$current")"
        die "cannot create directory: $current (try running copy-bench with sudo)"
      }
      chmod 0755 -- "$current" || die "cannot set new directory mode to 0755: $current"
    fi
    read -r old_mode owner_uid owner < <(stat -Lc '%a %u %U:%G' -- "$current" 2>/dev/null) || {
      report_directory_chain "$(dirname -- "$current")"
      die "cannot inspect directory: $current"
    }
    mode_bits=$((8#$old_mode))
    printf 'REPORT directory-security path=%s owner-uid=%s owner=%s mode=%s group-or-other-write=%s\n' \
      "$current" "$owner_uid" "$owner" "$old_mode" "$(( (mode_bits & 18) != 0 ))" >&2
    [[ "$owner_uid" == 0 ]] || die "directory must be root-owned before privileged transfer: $current (owner uid $owner_uid)"
    (( (mode_bits & 18) == 0 )) || die "directory must not be group- or other-writable before privileged transfer: $current (mode $old_mode)"
    if [[ "$require_world_search" == 1 ]]; then
      mode_bits=$((8#$old_mode))
      if (( (mode_bits & 1) == 0 )); then
        printf 'REPORT action=add-other-execute path=%s owner=%s old-mode=%s\n' "$current" "$owner" "$old_mode" >&2
        chmod o+x -- "$current" || die "cannot add world-search permission to $current (try running copy-bench with sudo)"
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

report_file() {
  local path=$1
  if [[ -e "$path" || -L "$path" ]]; then
    stat -c 'REPORT file path=%n owner=%U:%G mode=%a type=%F' -- "$path" >&2 || true
  else
    printf 'REPORT file path=%s status=missing\n' "$path" >&2
  fi
}

verify_configured_instance_paths() {
  local bench_dir=$1
  local hash_path=$2
  local config_file=/etc/my-frappe-helper/bench-targets.json

  [[ -r "$config_file" ]] || die "Frappe helper target allowlist is missing or unreadable: $config_file"
  jq -e --arg benchDir "$bench_dir" --arg hashPath "$hash_path" \
    'any(.[]; .benchDir == $benchDir and .benchHashPath == $hashPath)' \
    "$config_file" >/dev/null \
    || die "bench and hash paths are not an enabled Frappe instance on this host"
}

parse_options() {
  while (($#)); do
    case "$1" in
      --target-host)
        (($# >= 2)) || die "--target-host requires a value"
        target_host=$2
        shift 2 ;;
      --host-bench-dir)
        (($# >= 2)) || die "--host-bench-dir requires a value"
        host_bench_dir=$2
        shift 2 ;;
      --host-bench-hash-path)
        (($# >= 2)) || die "--host-bench-hash-path requires a value"
        host_bench_hash_path=$2
        shift 2 ;;
      --target-bench-dir)
        (($# >= 2)) || die "--target-bench-dir requires a value"
        target_bench_dir=$2
        shift 2 ;;
      --target-bench-hash-path)
        (($# >= 2)) || die "--target-bench-hash-path requires a value"
        target_bench_hash_path=$2
        shift 2 ;;
      --store-path)
        (($# >= 2)) || die "--store-path requires a value"
        store_path=$2
        shift 2 ;;
      --spec-hash)
        (($# >= 2)) || die "--spec-hash requires a value"
        spec_hash=$2
        shift 2 ;;
      --help|-h)
        usage
        exit 0 ;;
      *)
        die "unexpected argument: $1" ;;
    esac
  done
}

ssh_as_invoker() {
  if [[ "$EUID" -eq 0 && -n "$SUDO_USER" && "$SUDO_USER" != root ]]; then
    sudo -u "$SUDO_USER" -H -- ssh "$@"
  else
    ssh "$@"
  fi
}

copy_bench() {
  target_host= host_bench_dir= host_bench_hash_path=
  target_bench_dir= target_bench_hash_path=
  parse_options "$@"
  [[ -n "$target_host" ]] || die "--target-host is required"
  [[ -n "$host_bench_dir" ]] || die "--host-bench-dir is required"
  [[ -n "$host_bench_hash_path" ]] || die "--host-bench-hash-path is required"
  [[ -n "$target_bench_dir" ]] || die "--target-bench-dir is required"
  [[ -n "$target_bench_hash_path" ]] || die "--target-bench-hash-path is required"
  [[ "$target_host" != -* && "$target_host" != *[[:space:]]* && "$target_host" != *://* ]] \
    || die "--target-host must be an SSH destination such as user@host or an SSH config alias"
  validate_frappe_host_path "--host-bench-dir" "$host_bench_dir"
  validate_frappe_host_path "--host-bench-hash-path" "$host_bench_hash_path"
  verify_configured_instance_paths "$host_bench_dir" "$host_bench_hash_path"
  validate_frappe_host_path "--target-bench-dir" "$target_bench_dir"
  validate_frappe_host_path "--target-bench-hash-path" "$target_bench_hash_path"
  source_bench_resolved=$(realpath -m -- "$host_bench_dir")
  source_hash_resolved=$(realpath -m -- "$host_bench_hash_path")
  [[ "$source_bench_resolved" != "$source_hash_resolved" ]] || die "source bench and hash paths must be different"
  case "$source_hash_resolved/" in
    "$source_bench_resolved/"*) die "source hash file must not be inside the read-only bench store path" ;;
  esac

  printf 'REPORT source-bench-path\n' >&2
  report_directory_chain "$(dirname -- "$host_bench_dir")"
  report_file "$host_bench_dir"
  [[ -L "$host_bench_dir" ]] || die "--host-bench-dir must be an existing Nix GC-root symlink"
  store_path=$(realpath -e -- "$host_bench_dir") || die "cannot resolve source bench GC root"
  [[ "$store_path" == /nix/store/* ]] || die "source bench GC root does not point into /nix/store"
  [[ -d "$store_path/apps/frappe" ]] || die "source store path does not contain apps/frappe: $store_path"

  printf 'REPORT source-hash-path\n' >&2
  hash_parent=$(ensure_directory_tree "$(dirname -- "$host_bench_hash_path")" 1)
  host_bench_hash_path="$hash_parent/$(basename -- "$host_bench_hash_path")"
  report_file "$host_bench_hash_path"
  [[ ! -L "$host_bench_hash_path" ]] || die "source hash path must not be a symlink"
  [[ -f "$host_bench_hash_path" && -r "$host_bench_hash_path" ]] \
    || die "source hash file is missing or unreadable; inspect the permission report above"
  hash_mode=$(stat -c '%a' -- "$host_bench_hash_path")
  hash_links=$(stat -c '%h' -- "$host_bench_hash_path")
  hash_owner=$(stat -c '%u' -- "$host_bench_hash_path")
  hash_mode_bits=$((8#$hash_mode))
  [[ "$hash_links" == 1 ]] || die "source hash file has multiple hard links; refusing to change or transfer it"
  if [[ "$hash_owner" != 0 ]] || (( (hash_mode_bits & 4) == 0 || (hash_mode_bits & 18) != 0 )); then
    printf 'REPORT action=secure-hash-file path=%s owner-uid=%s old-mode=%s target-owner=root target-mode=0644\n' \
      "$host_bench_hash_path" "$hash_owner" "$hash_mode" >&2
    [[ "$EUID" -eq 0 ]] || die "source hash file needs root ownership, world-read, and no group/other write; rerun copy-bench with sudo"
    chown root:root -- "$host_bench_hash_path" || die "cannot make source hash root-owned: $host_bench_hash_path"
    chmod 0644 -- "$host_bench_hash_path" || die "cannot set source hash mode to 0644: $host_bench_hash_path"
  fi
  printf 'REPORT source-hash-ready path=%s owner=%s:%s mode=%s\n' \
    "$host_bench_hash_path" "$(stat -c '%U' -- "$host_bench_hash_path")" "$(stat -c '%G' -- "$host_bench_hash_path")" "$(stat -c '%a' -- "$host_bench_hash_path")" >&2
  spec_hash=$(<"$host_bench_hash_path")
  [[ "$spec_hash" =~ ^[a-f0-9]{12}$ ]] || die "source hash file must contain exactly 12 lowercase hexadecimal characters"
  [[ "${store_path##*-}" == "$spec_hash" ]] || die "source hash file does not match the bench store path"

  closure_text=$(nix-store --query --requisites "$store_path") || die "could not query the source Nix store closure"
  mapfile -t closure_paths <<< "$closure_text"
  [[ -n "$closure_text" ]] || die "source Nix store closure is empty"

  local -a remote_args=(
    sudo -n -- /run/current-system/sw/bin/my-frappe-helper receive-bench
    --target-bench-dir "$target_bench_dir"
    --target-bench-hash-path "$target_bench_hash_path"
    --store-path "$store_path"
    --spec-hash "$spec_hash"
  )
  local remote_command
  printf -v remote_command '%q ' "${remote_args[@]}"
  printf 'REPORT transfer target=%s store-path=%s closure-items=%s\n' \
    "$target_host" "$store_path" "$(printf '%s\n' "${#closure_paths[@]}")" >&2
  nix-store --export "${closure_paths[@]}" | ssh_as_invoker "$target_host" "$remote_command"
  printf '==> Bench copy completed successfully.\n' >&2
}

receive_bench() {
  [[ "$EUID" -eq 0 ]] || die "receive-bench must be invoked through the target's narrow sudo rule"
  target_bench_dir= target_bench_hash_path= store_path= spec_hash=
  parse_options "$@"
  [[ -n "$target_bench_dir" ]] || die "--target-bench-dir is required"
  [[ -n "$target_bench_hash_path" ]] || die "--target-bench-hash-path is required"
  [[ -n "$store_path" ]] || die "--store-path is required"
  [[ "$spec_hash" =~ ^[a-f0-9]{12}$ ]] || die "--spec-hash must contain 12 lowercase hexadecimal characters"
  validate_frappe_host_path "--target-bench-dir" "$target_bench_dir"
  validate_frappe_host_path "--target-bench-hash-path" "$target_bench_hash_path"
  verify_configured_instance_paths "$target_bench_dir" "$target_bench_hash_path"
  target_bench_resolved=$(realpath -m -- "$target_bench_dir")
  target_hash_resolved=$(realpath -m -- "$target_bench_hash_path")
  [[ "$target_bench_resolved" != "$target_hash_resolved" ]] || die "target bench and hash paths must be different"
  case "$target_hash_resolved/" in
    "$target_bench_resolved/"*) die "target hash file must not be inside the read-only bench store path" ;;
  esac
  store_path=$(realpath -m -- "$store_path")
  [[ "$store_path" == /nix/store/* ]] || die "--store-path must resolve inside /nix/store"
  [[ "${store_path##*-}" == "$spec_hash" ]] || die "--spec-hash does not match the store path"

  printf 'REPORT target-bench-parent before\n' >&2
  report_directory_chain "$(dirname -- "$target_bench_dir")"
  target_parent=$(ensure_directory_tree "$(dirname -- "$target_bench_dir")" 0)
  target_bench_dir="$target_parent/$(basename -- "$target_bench_dir")"

  printf 'REPORT target-hash-parent before-and-after\n' >&2
  hash_parent=$(ensure_directory_tree "$(dirname -- "$target_bench_hash_path")" 1)
  target_bench_hash_path="$hash_parent/$(basename -- "$target_bench_hash_path")"

  report_file "$target_bench_dir"
  if [[ -e "$target_bench_dir" || -L "$target_bench_dir" ]]; then
    [[ -L "$target_bench_dir" ]] || die "target bench path exists and is not a symlink: $target_bench_dir"
    existing_store_path=$(realpath -e -- "$target_bench_dir") || die "target bench path is a broken symlink: $target_bench_dir"
    [[ "$existing_store_path" == /nix/store/* ]] || die "target bench symlink does not point into /nix/store"
  fi
  report_file "$target_bench_hash_path"
  [[ ! -L "$target_bench_hash_path" ]] || die "target hash path must not be a symlink"
  [[ ! -d "$target_bench_hash_path" ]] || die "target hash path must not be a directory"
  if [[ -e "$target_bench_hash_path" ]]; then
    [[ -f "$target_bench_hash_path" ]] || die "target hash path must be a regular file"
    [[ "$(stat -c '%h' -- "$target_bench_hash_path")" == 1 ]] || die "target hash file has multiple hard links"
  fi
  report_file "$target_bench_hash_path"

  printf 'REPORT import store-closure begin store-path=%s\n' "$store_path" >&2
  nix-store --import >/dev/null || die "Nix store import failed; the target bench root and hash file have not been updated"
  [[ -d "$store_path/apps/frappe" ]] || die "imported store path does not contain apps/frappe: $store_path"
  printf 'REPORT import store-closure complete\n' >&2

  nix-store --add-root "$target_bench_dir" --realise "$store_path" >/dev/null \
    || die "could not create or update the target GC root: $target_bench_dir"
  actual_store_path=$(readlink -e -- "$target_bench_dir")
  [[ "$actual_store_path" == "$store_path" ]] || die "target GC root points to $actual_store_path, expected $store_path"

  [[ ! -e "$target_bench_hash_path" || -f "$target_bench_hash_path" ]] \
    || die "target hash path exists but is not a regular file"
  if [[ -f "$target_bench_hash_path" ]]; then
    [[ "$(stat -c '%h' -- "$target_bench_hash_path")" == 1 ]] \
      || die "target hash file has multiple hard links; refusing to replace it"
  fi
  hash_tmp=$(mktemp "${target_bench_hash_path}.XXXXXX")
  trap 'rm -f -- "$hash_tmp"' EXIT
  printf '%s\n' "$spec_hash" > "$hash_tmp"
  chmod 0644 -- "$hash_tmp"
  mv -f -- "$hash_tmp" "$target_bench_hash_path" || die "cannot publish target hash file: $target_bench_hash_path"
  trap - EXIT

  printf 'REPORT target-result\n' >&2
  report_file "$target_bench_dir"
  report_file "$target_bench_hash_path"
  printf '==> Target GC root: %s -> %s\n' "$target_bench_dir" "$actual_store_path" >&2
  printf '==> Target hash:    %s\n' "$target_bench_hash_path" >&2
}

case "${1:-}" in
  copy-bench)
    shift
    copy_bench "$@"
    ;;
  receive-bench)
    shift
    receive_bench "$@"
    ;;
  -h|--help)
    usage
    ;;
  *)
    usage >&2
    exit 2
    ;;
esac
