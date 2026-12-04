#!/usr/bin/env bash
set -euo pipefail
umask 077
[[ $EUID -eq 0 && $# -eq 7 ]] || { echo "Expected root and seven arguments" >&2; exit 1; }
bench=$1 hash=$2 store=$3 hash_contents=$4 quiet=$5 archive=$6 expected_size=$7
[[ $quiet == 0 || $quiet == 1 ]] || { echo "Invalid quiet setting" >&2; exit 1; }
[[ $expected_size =~ ^[0-9]+$ && $expected_size -gt 0 ]] || { echo "Invalid expected archive size" >&2; exit 1; }
[[ $archive =~ ^/var/tmp/my-frappe-helper-([0-9]+)/([a-f0-9]{64})\.export$ ]] || { echo "Invalid transfer archive path" >&2; exit 1; }
archive_uid=${BASH_REMATCH[1]}
archive_dir=${archive%/*}
[[ -d $archive_dir && ! -L $archive_dir && -f $archive && ! -L $archive ]] || { echo "Transfer archive is missing or unsafe" >&2; exit 1; }
read -r dir_owner dir_mode < <(stat -c '%u %a' -- "$archive_dir")
[[ $dir_owner == "$archive_uid" && $dir_mode == 700 ]] || { echo "Unsafe transfer archive directory" >&2; exit 1; }
read -r file_owner file_mode < <(stat -c '%u %a' -- "$archive")
[[ $file_owner == "$archive_uid" ]] && (( (8#$file_mode & 077) == 0 )) || { echo "Unsafe transfer archive permissions" >&2; exit 1; }
actual_size=$(stat -c '%s' -- "$archive") || { echo "Could not read transfer archive size" >&2; exit 1; }
[[ $actual_size == "$expected_size" ]] || { printf 'Incomplete transfer archive: received %s of %s bytes\\n' "$actual_size" "$expected_size" >&2; exit 1; }
progress() {
  if ((quiet == 0)); then
    printf '%s\n' "$*"
  fi
}
tmp=""
created_dirs=()
bench_root_pending=0
transaction_complete=0
bench_was_symlink=0
bench_original_link=""
cleanup() {
  local status=$?
  local current_target=""
  local i
  trap - EXIT

  if [[ -n $tmp ]]; then
    rm -f -- "$tmp" || status=1
  fi

  if ((transaction_complete == 0)); then
    if ((bench_root_pending)) && [[ -L $bench ]]; then
      current_target=$(readlink -e -- "$bench" 2>/dev/null || :)
      if [[ $current_target == "$store" ]]; then
        if ((bench_was_symlink)); then
          ln -sfn -- "$bench_original_link" "$bench" || status=1
        else
          rm -f -- "$bench" || status=1
        fi
      fi
    fi

    for ((i=${#created_dirs[@]} - 1; i >= 0; i--)); do
      rmdir -- "${created_dirs[i]}" 2>/dev/null || :
    done
  fi

  exit "$status"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
progress "Validating target bench configuration..."
grep -qxF "$bench"$'\t'"$hash" /etc/my-frappe-helper/bench-targets.conf || { echo "Target paths do not match a configured instance" >&2; exit 1; }
[[ $store == /nix/store/* && $store != /nix/store/*/* ]] || { echo "Invalid store path" >&2; exit 1; }
[[ $bench != "$hash" && $hash != "$bench/"* ]] || { echo "Hash must be outside the bench" >&2; exit 1; }
progress "Preparing target directories..."
for path in "$bench" "$hash"; do
  [[ $path == /var/lib/* && $path != */ && $path != *//* && $path != *$'\n'* && $path != *$'\r'* ]] || { echo "Invalid target path: $path" >&2; exit 1; }
  case "$path/" in */../*|*/./*) echo "Invalid target path: $path" >&2; exit 1 ;; esac
  parent=$(dirname -- "$path")
  current=""
  IFS=/ read -r -a parts <<< "${parent#/}"
  for part in "${parts[@]}"; do
    current+=/$part
    [[ ! -L $current ]] || { echo "Symlinked parent: $current" >&2; exit 1; }
    if [[ ! -e $current ]]; then
      mkdir -m 0755 -- "$current"
      created_dirs+=("$current")
    fi
    [[ -d $current ]] || { echo "Not a directory: $current" >&2; exit 1; }
    read -r owner mode < <(stat -c '%u %a' -- "$current")
    if [[ $owner != 0 ]] || (( (8#$mode & 18) != 0 )); then
      echo "Unsafe directory: $current" >&2
      exit 1
    fi
  done
done
[[ ! -e $bench || -L $bench ]] || { echo "Bench exists and is not a symlink" >&2; exit 1; }
if [[ -L $bench ]]; then
  bench_was_symlink=1
  bench_original_link=$(readlink -- "$bench")
fi
[[ ! -L $hash && ( ! -e $hash || -f $hash ) ]] || { echo "Invalid hash file" >&2; exit 1; }
progress "Importing the completed Nix store archive..."
if ((quiet)); then
  nix-store --import < "$archive" >/dev/null
else
  dd if="$archive" bs=1M status=progress | nix-store --import >/dev/null
fi
progress "Nix store closure import complete."
[[ -d $store/apps/frappe ]] || { echo "Imported bench is missing apps/frappe" >&2; exit 1; }
progress "Verifying imported bench..."
nix-store --verify-path "$store"
progress "Registering target bench GC root..."
bench_root_pending=1
nix-store --add-root "$bench" --realise "$store" >/dev/null
[[ $(readlink -e -- "$bench") == "$store" ]] || { echo "GC root does not point to the imported bench" >&2; exit 1; }
progress "Installing bench hash marker..."
tmp=$(mktemp -- "${hash}.XXXXXX")
printf '%s' "$hash_contents" | base64 -d > "$tmp"
chmod 0644 "$tmp"
mv -f -- "$tmp" "$hash"
tmp=""
transaction_complete=1
rm -f -- "$archive"
progress "Target bench receive complete."
