#!/usr/bin/env bash
set -euo pipefail
umask 077

usage() {
  cat <<'USAGE'
Usage:
  sudo my-frappe-helper copy-bench \
    --target-host HOST \
    --host-bench-dir PATH \
    --host-bench-hash-path PATH \
    --target-bench-dir PATH \
    --target-bench-hash-path PATH

Target operation:
  sudo my-frappe-helper receive-bench \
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

require_root() {
  [[ "$EUID" -eq 0 ]] || die "$1 must be run with sudo"
}

report_file() {
  local path=$1
  if [[ -e "$path" || -L "$path" ]]; then
    stat -c 'REPORT file path=%n owner=%U:%G mode=%a type=%F links=%h' -- "$path" >&2 \
      || printf 'REPORT file path=%s status=stat-failed\n' "$path" >&2
  else
    printf 'REPORT file path=%s status=missing\n' "$path" >&2
  fi
}

report_directory_chain() {
  local directory=$1 current=/ component mode owner_uid owner resolved
  local -a components=()
  resolved=$(realpath -m -- "$directory" 2>/dev/null) || resolved=$directory
  IFS=/ read -r -a components <<< "$resolved"
  printf 'REPORT directory-chain path=%s\n' "$resolved" >&2
  for component in "${components[@]}"; do
    [[ -n "$component" ]] || continue
    current="${current%/}/$component"
    if [[ -d "$current" ]]; then
      if read -r mode owner_uid owner < <(stat -Lc '%a %u %U:%G' -- "$current" 2>/dev/null); then
        printf 'REPORT directory path=%s owner=%s uid=%s mode=%s other-search=%s\n' \
          "$current" "$owner" "$owner_uid" "$mode" "$(( (8#$mode & 1) != 0 ))" >&2
      else
        printf 'REPORT directory path=%s status=stat-failed\n' "$current" >&2
      fi
    else
      printf 'REPORT directory path=%s status=missing-or-inaccessible\n' "$current" >&2
    fi
  done
}

validate_absolute_path() {
  local option_name=$1 path=$2
  [[ "$path" == /* && "$path" != / && "$path" != */ ]] \
    || die "$option_name must be an absolute non-root path without a trailing slash: $path"
  [[ "$path" != *$'\n'* && "$path" != *$'\r'* ]] \
    || die "$option_name must not contain a newline"
  case "$path/" in
    *"/../"*|*"/./"*|*"//"*)
      die "$option_name must not contain empty, . or .. path components: $path"
      ;;
  esac
}

validate_managed_path() {
  local option_name=$1 path=$2 parent resolved
  validate_absolute_path "$option_name" "$path"
  case "$path" in
    /var/lib/*) ;;
    *)
      report_directory_chain "$(dirname -- "$path")"
      die "$option_name must be below /var/lib: $path"
      ;;
  esac
  parent=$(realpath -m -- "$(dirname -- "$path")" 2>/dev/null) || {
    report_directory_chain "$(dirname -- "$path")"
    die "cannot resolve parent of $option_name: $path"
  }
  case "$parent/" in
    /var/lib/*/) ;;
    *)
      report_directory_chain "$parent"
      die "$option_name parent resolves outside /var/lib: $parent"
      ;;
  esac
  resolved="$parent/$(basename -- "$path")"
  printf '%s\n' "$resolved"
}

ensure_directory_tree() {
  local directory=$1 require_world_search=$2
  local current=/ component mode owner_uid owner mode_bits new_mode
  local -a components=()
  directory=$(realpath -m -- "$directory" 2>/dev/null) || {
    report_directory_chain "$directory"
    die "cannot resolve directory: $directory"
  }
  case "$directory/" in
    /var/lib/*/) ;;
    *)
      report_directory_chain "$directory"
      die "refusing to prepare a directory outside /var/lib: $directory"
      ;;
  esac
  IFS=/ read -r -a components <<< "${directory#/}"
  printf 'REPORT ensure-directory path=%s world-search=%s\n' "$directory" "$require_world_search" >&2

  for component in "${components[@]}"; do
    [[ -n "$component" ]] || continue
    current="${current%/}/$component"

    if [[ ! -d "$current" ]]; then
      if [[ -e "$current" || -L "$current" ]]; then
        report_directory_chain "$(dirname -- "$current")"
        report_file "$current"
        die "expected a directory but found another file type: $current"
      fi
      printf 'REPORT action=create-directory path=%s mode=0755\n' "$current" >&2
      mkdir -- "$current" || {
        report_directory_chain "$(dirname -- "$current")"
        die "cannot create directory: $current (run the helper with sudo and inspect the report above)"
      }
      chmod 0755 -- "$current" || {
        report_directory_chain "$(dirname -- "$current")"
        die "cannot set new directory mode to 0755: $current"
      }
    fi

    read -r mode owner_uid owner < <(stat -Lc '%a %u %U:%G' -- "$current" 2>/dev/null) || {
      report_directory_chain "$(dirname -- "$current")"
      die "cannot inspect directory: $current"
    }
    mode_bits=$((8#$mode))
    printf 'REPORT directory-security path=%s owner=%s uid=%s mode=%s group-or-other-write=%s\n' \
      "$current" "$owner" "$owner_uid" "$mode" "$(( (mode_bits & 18) != 0 ))" >&2
    [[ "$owner_uid" == 0 ]] || die "directory must be root-owned: $current (owner uid $owner_uid)"
    (( (mode_bits & 18) == 0 )) \
      || die "directory must not be group- or other-writable: $current (mode $mode)"

    if [[ "$require_world_search" == 1 ]]; then
      if (( (mode_bits & 1) == 0 )); then
        printf 'REPORT action=add-other-execute path=%s owner=%s old-mode=%s\n' \
          "$current" "$owner" "$mode" >&2
        chmod o+x -- "$current" || {
          report_directory_chain "$current"
          die "cannot add world-search permission to $current"
        }
        new_mode=$(stat -Lc '%a' -- "$current") || die "cannot verify permissions after chmod: $current"
        printf 'REPORT result=permissions-updated path=%s old-mode=%s new-mode=%s\n' \
          "$current" "$mode" "$new_mode" >&2
      else
        printf 'REPORT result=already-world-searchable path=%s owner=%s mode=%s\n' \
          "$current" "$owner" "$mode" >&2
      fi
    else
      printf 'REPORT result=directory-ready path=%s owner=%s mode=%s\n' \
        "$current" "$owner" "$mode" >&2
    fi
  done

  printf '%s\n' "$directory"
}

prepare_path_parent() {
  local path=$1 require_world_search=$2 parent
  parent=$(ensure_directory_tree "$(dirname -- "$path")" "$require_world_search")
  printf '%s/%s\n' "$parent" "$(basename -- "$path")"
}

verify_configured_instance_paths() {
  local bench_dir=$1 hash_path=$2
  local config_file=/etc/my-frappe-helper/bench-targets.json
  [[ -r "$config_file" ]] || {
    report_file "$config_file"
    die "Frappe helper target allowlist is missing or unreadable: $config_file"
  }
  jq -e --arg benchDir "$bench_dir" --arg hashPath "$hash_path" \
    'any(.[]; .benchDir == $benchDir and .benchHashPath == $hashPath)' \
    "$config_file" >/dev/null \
    || die "bench and hash paths are not an enabled Frappe instance on this host"
}

validate_separate_paths() {
  local bench_dir=$1 hash_path=$2 description=$3
  [[ "$bench_dir" != "$hash_path" ]] || die "$description bench and hash paths must be different"
  case "$hash_path/" in
    "$bench_dir/"*)
      die "$description hash file must be outside the read-only bench store tree"
      ;;
  esac
}

secure_hash_file() {
  local path=$1 owner_uid mode links
  if [[ -L "$path" ]]; then
    report_file "$path"
    die "hash path must not be a symlink: $path"
  fi
  if [[ ! -e "$path" ]]; then
    report_file "$path"
    return
  fi
  [[ -f "$path" ]] || {
    report_file "$path"
    die "hash path must be a regular file: $path"
  }
  read -r links owner_uid mode < <(stat -c '%h %u %a' -- "$path") \
    || die "cannot inspect hash file: $path"
  [[ "$links" == 1 ]] || die "hash file has multiple hard links; refusing to modify it: $path"
  if [[ "$owner_uid" != 0 || "$mode" != 644 ]]; then
    printf 'REPORT action=secure-hash-file path=%s owner-uid=%s old-mode=%s target-owner=root target-mode=0644\n' \
      "$path" "$owner_uid" "$mode" >&2
    chown root:root -- "$path" || die "cannot make hash file root-owned: $path"
    chmod 0644 -- "$path" || die "cannot set hash file mode to 0644: $path"
  fi
  report_file "$path"
}

write_hash_file() {
  local path=$1 spec_hash=$2 tmp
  tmp=$(mktemp -- "${path}.XXXXXX") || {
    report_directory_chain "$(dirname -- "$path")"
    die "cannot create temporary hash file beside $path"
  }
  if ! printf '%s\n' "$spec_hash" > "$tmp"; then
    rm -f -- "$tmp"
    die "cannot write temporary hash file for $path"
  fi
  chown root:root -- "$tmp" || {
    rm -f -- "$tmp"
    die "cannot set temporary hash file ownership for $path"
  }
  chmod 0644 -- "$tmp" || {
    rm -f -- "$tmp"
    die "cannot set temporary hash file mode to 0644 for $path"
  }
  mv -f -- "$tmp" "$path" || {
    rm -f -- "$tmp"
    report_directory_chain "$(dirname -- "$path")"
    die "cannot publish hash file: $path"
  }
  report_file "$path"
}

parse_options() {
  while (($#)); do
    case "$1" in
      --target-host)
        (($# >= 2)) || die "--target-host requires a value"
        target_host=$2
        shift 2
        ;;
      --host-bench-dir)
        (($# >= 2)) || die "--host-bench-dir requires a value"
        host_bench_dir=$2
        shift 2
        ;;
      --host-bench-hash-path)
        (($# >= 2)) || die "--host-bench-hash-path requires a value"
        host_bench_hash_path=$2
        shift 2
        ;;
      --target-bench-dir)
        (($# >= 2)) || die "--target-bench-dir requires a value"
        target_bench_dir=$2
        shift 2
        ;;
      --target-bench-hash-path)
        (($# >= 2)) || die "--target-bench-hash-path requires a value"
        target_bench_hash_path=$2
        shift 2
        ;;
      --store-path)
        (($# >= 2)) || die "--store-path requires a value"
        store_path=$2
        shift 2
        ;;
      --spec-hash)
        (($# >= 2)) || die "--spec-hash requires a value"
        spec_hash=$2
        shift 2
        ;;
      --help|-h)
        usage
        exit 0
        ;;
      *)
        die "unexpected argument: $1"
        ;;
    esac
  done
}

ssh_as_invoker() {
  local target_host=$1
  shift
  if [[ "${SUDO_UID:-0}" =~ ^[1-9][0-9]*$ ]]; then
    if [[ -n "${SSH_AUTH_SOCK:-}" ]]; then
      sudo -H -u "#$SUDO_UID" -- env "SSH_AUTH_SOCK=$SSH_AUTH_SOCK" \
        ssh -T -o BatchMode=yes "$target_host" "$@"
    else
      sudo -H -u "#$SUDO_UID" -- ssh -T -o BatchMode=yes "$target_host" "$@"
    fi
  else
    ssh -T -o BatchMode=yes "$target_host" "$@"
  fi
}

shell_quote() {
  local value=$1
  value=${value//\'/\'\\\'\'}
  printf "'%s'" "$value"
}

build_remote_command() {
  local arg
  local -a args=(
    sudo -n --
    /run/current-system/sw/bin/my-frappe-helper
    receive-bench
    --target-bench-dir "$target_bench_dir"
    --target-bench-hash-path "$target_bench_hash_path"
    --store-path "$store_path"
    --spec-hash "$spec_hash"
  )
  remote_command=$(shell_quote "${args[0]}")
  for arg in "${args[@]:1}"; do
    remote_command+=" $(shell_quote "$arg")"
  done
}

copy_bench() {
  require_root copy-bench
  local target_host="" host_bench_dir="" host_bench_hash_path=""
  local target_bench_dir="" target_bench_hash_path=""
  local source_bench_path source_hash_path target_bench_path target_hash_path
  local store_path spec_hash closure_output
  local -a closure_paths=()

  parse_options "$@"
  [[ -n "$target_host" ]] || die "--target-host is required"
  [[ -n "$host_bench_dir" ]] || die "--host-bench-dir is required"
  [[ -n "$host_bench_hash_path" ]] || die "--host-bench-hash-path is required"
  [[ -n "$target_bench_dir" ]] || die "--target-bench-dir is required"
  [[ -n "$target_bench_hash_path" ]] || die "--target-bench-hash-path is required"
  [[ "$target_host" != -* && "$target_host" != *[[:space:]]* && "$target_host" != *://* ]] \
    || die "--target-host must be an SSH destination such as user@host or an SSH config alias"

  verify_configured_instance_paths "$host_bench_dir" "$host_bench_hash_path"
  source_bench_path=$(validate_managed_path "--host-bench-dir" "$host_bench_dir")
  source_hash_path=$(validate_managed_path "--host-bench-hash-path" "$host_bench_hash_path")
  target_bench_path=$(validate_managed_path "--target-bench-dir" "$target_bench_dir")
  target_hash_path=$(validate_managed_path "--target-bench-hash-path" "$target_bench_hash_path")
  validate_separate_paths "$source_bench_path" "$source_hash_path" "source"
  validate_separate_paths "$target_bench_path" "$target_hash_path" "target"

  printf 'REPORT source-bench-path\n' >&2
  source_bench_path=$(prepare_path_parent "$source_bench_path" 0)
  report_file "$source_bench_path"
  [[ -L "$source_bench_path" ]] || {
    report_directory_chain "$(dirname -- "$source_bench_path")"
    die "source bench path must be an existing Nix GC-root symlink: $source_bench_path"
  }
  store_path=$(readlink -e -- "$source_bench_path") || {
    report_file "$source_bench_path"
    die "cannot resolve source bench GC root: $source_bench_path"
  }
  [[ "$store_path" == /nix/store/* ]] || die "source bench GC root does not point into /nix/store: $store_path"
  [[ -d "$store_path/apps/frappe" ]] || die "source store path does not contain apps/frappe: $store_path"

  printf 'REPORT source-hash-path\n' >&2
  source_hash_path=$(prepare_path_parent "$source_hash_path" 1)
  secure_hash_file "$source_hash_path"
  [[ -f "$source_hash_path" && -r "$source_hash_path" ]] \
    || die "source hash file is missing or unreadable: $source_hash_path"
  spec_hash=$(<"$source_hash_path")
  [[ "$spec_hash" =~ ^[a-f0-9]{12}$ ]] \
    || die "source hash file must contain exactly 12 lowercase hexadecimal characters: $source_hash_path"
  [[ "${store_path##*-}" == "$spec_hash" ]] \
    || die "source hash file does not match the bench store path: $source_hash_path"

  closure_output=$(nix-store --query --requisites "$store_path") \
    || die "could not query the source Nix store closure: $store_path"
  [[ -n "$closure_output" ]] || die "source Nix store closure is empty: $store_path"
  mapfile -t closure_paths <<< "$closure_output"

  build_remote_command
  printf 'REPORT transfer target=%s store-path=%s closure-items=%s\n' \
    "$target_host" "$store_path" "${#closure_paths[@]}" >&2
  if ! nix-store --export "${closure_paths[@]}" | ssh_as_invoker "$target_host" "$remote_command"; then
    die "bench transfer to $target_host failed; inspect the source and target reports above"
  fi
  printf '==> Bench copy completed successfully.\n' >&2
}

receive_bench() {
  require_root receive-bench
  local target_bench_dir="" target_bench_hash_path=""
  local store_path="" spec_hash=""
  local target_bench_path target_hash_path existing_store_path actual_store_path

  parse_options "$@"
  [[ -n "$target_bench_dir" ]] || die "--target-bench-dir is required"
  [[ -n "$target_bench_hash_path" ]] || die "--target-bench-hash-path is required"
  [[ -n "$store_path" ]] || die "--store-path is required"
  [[ "$spec_hash" =~ ^[a-f0-9]{12}$ ]] || die "--spec-hash must contain 12 lowercase hexadecimal characters"

  verify_configured_instance_paths "$target_bench_dir" "$target_bench_hash_path"
  target_bench_path=$(validate_managed_path "--target-bench-dir" "$target_bench_dir")
  target_hash_path=$(validate_managed_path "--target-bench-hash-path" "$target_bench_hash_path")
  validate_separate_paths "$target_bench_path" "$target_hash_path" "target"

  store_path=$(realpath -m -- "$store_path" 2>/dev/null) || die "cannot resolve imported store path"
  [[ "$store_path" == /nix/store/* && "$store_path" != /nix/store/ ]] \
    || die "--store-path must resolve inside /nix/store: $store_path"
  [[ "${store_path##*-}" == "$spec_hash" ]] \
    || die "--spec-hash does not match the store path: $store_path"

  printf 'REPORT target-bench-parent\n' >&2
  target_bench_path=$(prepare_path_parent "$target_bench_path" 0)
  printf 'REPORT target-hash-parent\n' >&2
  target_hash_path=$(prepare_path_parent "$target_hash_path" 1)

  report_file "$target_bench_path"
  if [[ -e "$target_bench_path" || -L "$target_bench_path" ]]; then
    [[ -L "$target_bench_path" ]] || {
      report_file "$target_bench_path"
      die "target bench path exists and is not a symlink: $target_bench_path"
    }
    existing_store_path=$(readlink -e -- "$target_bench_path") || {
      report_file "$target_bench_path"
      die "target bench path is a broken symlink: $target_bench_path"
    }
    [[ "$existing_store_path" == /nix/store/* ]] \
      || die "target bench symlink does not point into /nix/store: $existing_store_path"
  fi

  secure_hash_file "$target_hash_path"
  printf 'REPORT import store-closure begin store-path=%s\n' "$store_path" >&2
  if ! nix-store --import >/dev/null; then
    die "Nix store import failed; the target bench root and hash file have not been updated"
  fi
  [[ -d "$store_path/apps/frappe" ]] \
    || die "imported store path does not contain apps/frappe: $store_path"
  nix-store --verify-path "$store_path" \
    || die "imported store path failed Nix path verification: $store_path"
  printf 'REPORT import store-closure complete\n' >&2

  nix-store --add-root "$target_bench_path" --realise "$store_path" >/dev/null || {
    report_directory_chain "$(dirname -- "$target_bench_path")"
    die "could not create or update target GC root: $target_bench_path"
  }
  actual_store_path=$(readlink -e -- "$target_bench_path") || {
    report_file "$target_bench_path"
    die "cannot resolve target GC root after import: $target_bench_path"
  }
  [[ "$actual_store_path" == "$store_path" ]] \
    || die "target GC root points to $actual_store_path, expected $store_path"

  write_hash_file "$target_hash_path" "$spec_hash"
  printf 'REPORT target-result\n' >&2
  report_file "$target_bench_path"
  report_file "$target_hash_path"
  printf '==> Target GC root: %s -> %s\n' "$target_bench_path" "$actual_store_path" >&2
  printf '==> Target hash:    %s\n' "$target_hash_path" >&2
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
