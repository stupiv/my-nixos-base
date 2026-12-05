#!/usr/bin/env bash
set -euo pipefail
umask 077
[[ $EUID -eq 0 && $# -eq 6 ]] || { echo "Expected root and six arguments" >&2; exit 1; }
instance=$1 store=$2 hash_contents=$3 archive=$4 expected_size=$5 expected_sha=$6
config=/etc/my-frappe-helper/bench-targets.conf
[[ $instance =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ ]] || { echo "Invalid instance name" >&2; exit 1; }
[[ $expected_size =~ ^[0-9]+$ && $expected_size -gt 0 ]] || { echo "Invalid expected archive size" >&2; exit 1; }
[[ $expected_sha =~ ^[a-f0-9]{64}$ ]] || { echo "Invalid expected archive checksum" >&2; exit 1; }
[[ $archive == /* && $archive != *
   ${archive##*/} =~ ^[a-f0-9]{64}\.export$ ]] || { echo "Invalid transfer archive path" >&2; exit 1; }
archive_dir=${archive%/*}
[[ -n $archive_dir && -d $archive_dir && ! -L $archive_dir && -f $archive && ! -L $archive ]] || { echo "Transfer archive is missing or unsafe" >&2; exit 1; }
read -r dir_owner dir_mode < <(stat -c '%u %a' -- "$archive_dir")
read -r file_owner file_mode < <(stat -c '%u %a' -- "$archive")
if [[ $dir_owner != "$file_owner" ]] || (( (8#$dir_mode & 022) != 0 || (8#$file_mode & 077) != 0 )); then
  echo "Unsafe transfer archive directory or file permissions" >&2
  exit 1
fi

progress_interval=15
child_pid=""
log() {
  printf '%s %s\n' "$(date +%H:%M:%S)" "$*" >&2
}

human_bytes() {
  numfmt --to=iec-i --suffix=B "$1"
}

run_logged() {
  local label=$1 start=$SECONDS pid status=0 elapsed=0 reported=0
  shift
  log "START $label"
  "$@" &
  pid=$!
  child_pid=$pid
  while kill -0 "$pid" 2>/dev/null; do
    sleep 1 || break
    kill -0 "$pid" 2>/dev/null || break
    elapsed=$((SECONDS - start))
    if ((elapsed - reported >= progress_interval)); then
      log "STILL RUNNING $label (${elapsed}s)"
      reported=$elapsed
    fi
  done
  wait "$pid" || status=$?
  child_pid=""
  log "DONE $label (exit $status, $((SECONDS - start))s)"
  return "$status"
}

run_reading_stdin() {
  local label=$1 total=$2 start=$SECONDS pid=0 position=0 status=0 elapsed=0 reported=0
  shift 2
  log "START $label"
  "$@" &
  pid=$!
  child_pid=$pid
  while kill -0 "$pid" 2>/dev/null; do
    sleep 1 || break
    kill -0 "$pid" 2>/dev/null || break
    elapsed=$((SECONDS - start))
    ((elapsed - reported >= progress_interval)) || continue
    reported=$elapsed
    position=$(awk '$1 == "pos:" { print $2 }' "/proc/$pid/fdinfo/0" 2>/dev/null) || position=""
    if [[ $position =~ ^[0-9]+$ ]]; then
      ((position > total)) && position=$total
      log "PROGRESS $label: $(human_bytes "$position") of $(human_bytes "$total") ($((position * 100 / total))%), ${elapsed}s elapsed"
    else
      log "STILL RUNNING $label (${elapsed}s)"
    fi
  done
  wait "$pid" || status=$?
  child_pid=""
  log "DONE $label (exit $status, $((SECONDS - start))s)"
  return "$status"
}

lookup_instance() {
  local name=$1 bench="" hash="" matches=0 local_instance="" bench_field="" hash_field=""
  while IFS=$'\t' read -r local_instance bench_field hash_field; do
    [[ $local_instance == "$name" ]] || continue
    matches=$((matches + 1))
    bench=$bench_field
    hash=$hash_field
  done < "$config"
  ((matches == 1)) || return 1
  printf '%s\n%s\n' "$bench" "$hash"
}

log "Reading the instance configuration from $config..."
target_paths=$(lookup_instance "$instance") ||
  { echo "Instance $instance is not configured exactly once in $config" >&2; exit 1; }
mapfile -t target_fields <<< "$target_paths"
[[ ${#target_fields[@]} == 2 && -n ${target_fields[0]} && -n ${target_fields[1]} ]] ||
  { echo "Instance $instance has an incomplete configuration" >&2; exit 1; }
bench=${target_fields[0]}
hash=${target_fields[1]}
for path in "$bench" "$hash"; do
  [[ $path == /* && $path != */ && $path != *$'\t'* && $path != *$'\n'* && $path != *$'\r'* ]] ||
    { echo "Invalid path in the configuration of instance $instance: $path" >&2; exit 1; }
done
log "Target instance $instance uses $bench and $hash."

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

  if [[ -n $child_pid ]]; then
    kill -TERM -- "-$child_pid" "$child_pid" 2>/dev/null || :
    wait "$child_pid" 2>/dev/null || :
    child_pid=""
  fi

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

log "Validating the target bench configuration..."
[[ $store == /nix/store/* && $store != /nix/store/*/* ]] || { echo "Invalid store path" >&2; exit 1; }
[[ $bench != "$hash" && $hash != "$bench/"* ]] || { echo "Hash must be outside the bench" >&2; exit 1; }
log "Preparing the target directories..."
for path in "$bench" "$hash"; do
  [[ $path == /var/lib/* && $path != */ && $path != *//* && $path != *$'\n'* && $path != *$'\r'* ]] ||
    { echo "Invalid target path: $path" >&2; exit 1; }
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

log "Verifying the transferred archive..."
actual_size=$(stat -c '%s' -- "$archive") || { echo "Could not read transfer archive size" >&2; exit 1; }
[[ $actual_size == "$expected_size" ]] ||
  { printf 'Incomplete transfer archive: received %s of %s bytes\n' "$actual_size" "$expected_size" >&2; exit 1; }
checksum_archive() {
  sha256sum < "$archive"
}
actual_sha=$(run_reading_stdin "archive checksum" "$expected_size" checksum_archive | cut -d ' ' -f 1) ||
  { echo "Could not compute the transfer archive checksum" >&2; exit 1; }
[[ $actual_sha == "$expected_sha" ]] || { echo "Transfer archive checksum mismatch" >&2; exit 1; }
log "Transfer archive verified: $(human_bytes "$expected_size"), sha256 $actual_sha."

log "Importing the Nix store archive..."
import_archive() {
  nix-store --import < "$archive" >/dev/null
}
run_reading_stdin "Nix import" "$expected_size" import_archive ||
  { echo "Nix store import failed" >&2; exit 1; }
[[ -d $store/apps/frappe ]] || { echo "Imported bench is missing apps/frappe" >&2; exit 1; }
log "Nix store archive imported."
log "Verifying the imported bench $store..."
run_logged "path verification" nix-store --verify-path "$store" || { echo "Imported bench verification failed" >&2; exit 1; }
log "Registering the target bench GC root $bench..."
bench_root_pending=1
nix-store --add-root "$bench" --realise "$store" >/dev/null
[[ $(readlink -e -- "$bench") == "$store" ]] || { echo "GC root does not point to the imported bench" >&2; exit 1; }
log "Installing the bench hash marker $hash..."
tmp=$(mktemp -- "${hash}.XXXXXX")
printf '%s' "$hash_contents" | base64 -d > "$tmp"
chmod 0644 "$tmp"
mv -f -- "$tmp" "$hash"
tmp=""
transaction_complete=1
rm -f -- "$archive"
log "Target bench receive complete."
\n'* && $archive != *
   ${archive##*/} =~ ^[a-f0-9]{64}\.export$ ]] || { echo "Invalid transfer archive path" >&2; exit 1; }
archive_dir=${archive%/*}
[[ -n $archive_dir && -d $archive_dir && ! -L $archive_dir && -f $archive && ! -L $archive ]] || { echo "Transfer archive is missing or unsafe" >&2; exit 1; }
read -r dir_owner dir_mode < <(stat -c '%u %a' -- "$archive_dir")
read -r file_owner file_mode < <(stat -c '%u %a' -- "$archive")
if [[ $dir_owner != "$file_owner" ]] || (( (8#$dir_mode & 022) != 0 || (8#$file_mode & 077) != 0 )); then
  echo "Unsafe transfer archive directory or file permissions" >&2
  exit 1
fi

progress_interval=15
child_pid=""
log() {
  printf '%s %s\n' "$(date +%H:%M:%S)" "$*" >&2
}

human_bytes() {
  numfmt --to=iec-i --suffix=B "$1"
}

run_logged() {
  local label=$1 start=$SECONDS pid status=0 elapsed=0 reported=0
  shift
  log "START $label"
  "$@" &
  pid=$!
  child_pid=$pid
  while kill -0 "$pid" 2>/dev/null; do
    sleep 1 || break
    kill -0 "$pid" 2>/dev/null || break
    elapsed=$((SECONDS - start))
    if ((elapsed - reported >= progress_interval)); then
      log "STILL RUNNING $label (${elapsed}s)"
      reported=$elapsed
    fi
  done
  wait "$pid" || status=$?
  child_pid=""
  log "DONE $label (exit $status, $((SECONDS - start))s)"
  return "$status"
}

run_reading_stdin() {
  local label=$1 total=$2 start=$SECONDS pid=0 position=0 status=0 elapsed=0 reported=0
  shift 2
  log "START $label"
  "$@" &
  pid=$!
  child_pid=$pid
  while kill -0 "$pid" 2>/dev/null; do
    sleep 1 || break
    kill -0 "$pid" 2>/dev/null || break
    elapsed=$((SECONDS - start))
    ((elapsed - reported >= progress_interval)) || continue
    reported=$elapsed
    position=$(awk '$1 == "pos:" { print $2 }' "/proc/$pid/fdinfo/0" 2>/dev/null) || position=""
    if [[ $position =~ ^[0-9]+$ ]]; then
      ((position > total)) && position=$total
      log "PROGRESS $label: $(human_bytes "$position") of $(human_bytes "$total") ($((position * 100 / total))%), ${elapsed}s elapsed"
    else
      log "STILL RUNNING $label (${elapsed}s)"
    fi
  done
  wait "$pid" || status=$?
  child_pid=""
  log "DONE $label (exit $status, $((SECONDS - start))s)"
  return "$status"
}

lookup_instance() {
  local name=$1 bench="" hash="" matches=0 local_instance="" bench_field="" hash_field=""
  while IFS=$'\t' read -r local_instance bench_field hash_field; do
    [[ $local_instance == "$name" ]] || continue
    matches=$((matches + 1))
    bench=$bench_field
    hash=$hash_field
  done < "$config"
  ((matches == 1)) || return 1
  printf '%s\n%s\n' "$bench" "$hash"
}

log "Reading the instance configuration from $config..."
target_paths=$(lookup_instance "$instance") ||
  { echo "Instance $instance is not configured exactly once in $config" >&2; exit 1; }
mapfile -t target_fields <<< "$target_paths"
[[ ${#target_fields[@]} == 2 && -n ${target_fields[0]} && -n ${target_fields[1]} ]] ||
  { echo "Instance $instance has an incomplete configuration" >&2; exit 1; }
bench=${target_fields[0]}
hash=${target_fields[1]}
for path in "$bench" "$hash"; do
  [[ $path == /* && $path != */ && $path != *$'\t'* && $path != *$'\n'* && $path != *$'\r'* ]] ||
    { echo "Invalid path in the configuration of instance $instance: $path" >&2; exit 1; }
done
log "Target instance $instance uses $bench and $hash."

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

  if [[ -n $child_pid ]]; then
    kill -TERM -- "-$child_pid" "$child_pid" 2>/dev/null || :
    wait "$child_pid" 2>/dev/null || :
    child_pid=""
  fi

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

log "Validating the target bench configuration..."
[[ $store == /nix/store/* && $store != /nix/store/*/* ]] || { echo "Invalid store path" >&2; exit 1; }
[[ $bench != "$hash" && $hash != "$bench/"* ]] || { echo "Hash must be outside the bench" >&2; exit 1; }
log "Preparing the target directories..."
for path in "$bench" "$hash"; do
  [[ $path == /var/lib/* && $path != */ && $path != *//* && $path != *$'\n'* && $path != *$'\r'* ]] ||
    { echo "Invalid target path: $path" >&2; exit 1; }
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

log "Verifying the transferred archive..."
actual_size=$(stat -c '%s' -- "$archive") || { echo "Could not read transfer archive size" >&2; exit 1; }
[[ $actual_size == "$expected_size" ]] ||
  { printf 'Incomplete transfer archive: received %s of %s bytes\n' "$actual_size" "$expected_size" >&2; exit 1; }
checksum_archive() {
  sha256sum < "$archive"
}
actual_sha=$(run_reading_stdin "archive checksum" "$expected_size" checksum_archive | cut -d ' ' -f 1) ||
  { echo "Could not compute the transfer archive checksum" >&2; exit 1; }
[[ $actual_sha == "$expected_sha" ]] || { echo "Transfer archive checksum mismatch" >&2; exit 1; }
log "Transfer archive verified: $(human_bytes "$expected_size"), sha256 $actual_sha."

log "Importing the Nix store archive..."
import_archive() {
  nix-store --import < "$archive" >/dev/null
}
run_reading_stdin "Nix import" "$expected_size" import_archive ||
  { echo "Nix store import failed" >&2; exit 1; }
[[ -d $store/apps/frappe ]] || { echo "Imported bench is missing apps/frappe" >&2; exit 1; }
log "Nix store archive imported."
log "Verifying the imported bench $store..."
run_logged "path verification" nix-store --verify-path "$store" || { echo "Imported bench verification failed" >&2; exit 1; }
log "Registering the target bench GC root $bench..."
bench_root_pending=1
nix-store --add-root "$bench" --realise "$store" >/dev/null
[[ $(readlink -e -- "$bench") == "$store" ]] || { echo "GC root does not point to the imported bench" >&2; exit 1; }
log "Installing the bench hash marker $hash..."
tmp=$(mktemp -- "${hash}.XXXXXX")
printf '%s' "$hash_contents" | base64 -d > "$tmp"
chmod 0644 "$tmp"
mv -f -- "$tmp" "$hash"
tmp=""
transaction_complete=1
rm -f -- "$archive"
log "Target bench receive complete."
\r'* && $archive != *
   ${archive##*/} =~ ^[a-f0-9]{64}\.export$ ]] || { echo "Invalid transfer archive path" >&2; exit 1; }
archive_dir=${archive%/*}
[[ -n $archive_dir && -d $archive_dir && ! -L $archive_dir && -f $archive && ! -L $archive ]] || { echo "Transfer archive is missing or unsafe" >&2; exit 1; }
read -r dir_owner dir_mode < <(stat -c '%u %a' -- "$archive_dir")
read -r file_owner file_mode < <(stat -c '%u %a' -- "$archive")
if [[ $dir_owner != "$file_owner" ]] || (( (8#$dir_mode & 022) != 0 || (8#$file_mode & 077) != 0 )); then
  echo "Unsafe transfer archive directory or file permissions" >&2
  exit 1
fi

progress_interval=15
child_pid=""
log() {
  printf '%s %s\n' "$(date +%H:%M:%S)" "$*" >&2
}

human_bytes() {
  numfmt --to=iec-i --suffix=B "$1"
}

run_logged() {
  local label=$1 start=$SECONDS pid status=0 elapsed=0 reported=0
  shift
  log "START $label"
  "$@" &
  pid=$!
  child_pid=$pid
  while kill -0 "$pid" 2>/dev/null; do
    sleep 1 || break
    kill -0 "$pid" 2>/dev/null || break
    elapsed=$((SECONDS - start))
    if ((elapsed - reported >= progress_interval)); then
      log "STILL RUNNING $label (${elapsed}s)"
      reported=$elapsed
    fi
  done
  wait "$pid" || status=$?
  child_pid=""
  log "DONE $label (exit $status, $((SECONDS - start))s)"
  return "$status"
}

run_reading_stdin() {
  local label=$1 total=$2 start=$SECONDS pid=0 position=0 status=0 elapsed=0 reported=0
  shift 2
  log "START $label"
  "$@" &
  pid=$!
  child_pid=$pid
  while kill -0 "$pid" 2>/dev/null; do
    sleep 1 || break
    kill -0 "$pid" 2>/dev/null || break
    elapsed=$((SECONDS - start))
    ((elapsed - reported >= progress_interval)) || continue
    reported=$elapsed
    position=$(awk '$1 == "pos:" { print $2 }' "/proc/$pid/fdinfo/0" 2>/dev/null) || position=""
    if [[ $position =~ ^[0-9]+$ ]]; then
      ((position > total)) && position=$total
      log "PROGRESS $label: $(human_bytes "$position") of $(human_bytes "$total") ($((position * 100 / total))%), ${elapsed}s elapsed"
    else
      log "STILL RUNNING $label (${elapsed}s)"
    fi
  done
  wait "$pid" || status=$?
  child_pid=""
  log "DONE $label (exit $status, $((SECONDS - start))s)"
  return "$status"
}

lookup_instance() {
  local name=$1 bench="" hash="" matches=0 local_instance="" bench_field="" hash_field=""
  while IFS=$'\t' read -r local_instance bench_field hash_field; do
    [[ $local_instance == "$name" ]] || continue
    matches=$((matches + 1))
    bench=$bench_field
    hash=$hash_field
  done < "$config"
  ((matches == 1)) || return 1
  printf '%s\n%s\n' "$bench" "$hash"
}

log "Reading the instance configuration from $config..."
target_paths=$(lookup_instance "$instance") ||
  { echo "Instance $instance is not configured exactly once in $config" >&2; exit 1; }
mapfile -t target_fields <<< "$target_paths"
[[ ${#target_fields[@]} == 2 && -n ${target_fields[0]} && -n ${target_fields[1]} ]] ||
  { echo "Instance $instance has an incomplete configuration" >&2; exit 1; }
bench=${target_fields[0]}
hash=${target_fields[1]}
for path in "$bench" "$hash"; do
  [[ $path == /* && $path != */ && $path != *$'\t'* && $path != *$'\n'* && $path != *$'\r'* ]] ||
    { echo "Invalid path in the configuration of instance $instance: $path" >&2; exit 1; }
done
log "Target instance $instance uses $bench and $hash."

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

  if [[ -n $child_pid ]]; then
    kill -TERM -- "-$child_pid" "$child_pid" 2>/dev/null || :
    wait "$child_pid" 2>/dev/null || :
    child_pid=""
  fi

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

log "Validating the target bench configuration..."
[[ $store == /nix/store/* && $store != /nix/store/*/* ]] || { echo "Invalid store path" >&2; exit 1; }
[[ $bench != "$hash" && $hash != "$bench/"* ]] || { echo "Hash must be outside the bench" >&2; exit 1; }
log "Preparing the target directories..."
for path in "$bench" "$hash"; do
  [[ $path == /var/lib/* && $path != */ && $path != *//* && $path != *$'\n'* && $path != *$'\r'* ]] ||
    { echo "Invalid target path: $path" >&2; exit 1; }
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

log "Verifying the transferred archive..."
actual_size=$(stat -c '%s' -- "$archive") || { echo "Could not read transfer archive size" >&2; exit 1; }
[[ $actual_size == "$expected_size" ]] ||
  { printf 'Incomplete transfer archive: received %s of %s bytes\n' "$actual_size" "$expected_size" >&2; exit 1; }
checksum_archive() {
  sha256sum < "$archive"
}
actual_sha=$(run_reading_stdin "archive checksum" "$expected_size" checksum_archive | cut -d ' ' -f 1) ||
  { echo "Could not compute the transfer archive checksum" >&2; exit 1; }
[[ $actual_sha == "$expected_sha" ]] || { echo "Transfer archive checksum mismatch" >&2; exit 1; }
log "Transfer archive verified: $(human_bytes "$expected_size"), sha256 $actual_sha."

log "Importing the Nix store archive..."
import_archive() {
  nix-store --import < "$archive" >/dev/null
}
run_reading_stdin "Nix import" "$expected_size" import_archive ||
  { echo "Nix store import failed" >&2; exit 1; }
[[ -d $store/apps/frappe ]] || { echo "Imported bench is missing apps/frappe" >&2; exit 1; }
log "Nix store archive imported."
log "Verifying the imported bench $store..."
run_logged "path verification" nix-store --verify-path "$store" || { echo "Imported bench verification failed" >&2; exit 1; }
log "Registering the target bench GC root $bench..."
bench_root_pending=1
nix-store --add-root "$bench" --realise "$store" >/dev/null
[[ $(readlink -e -- "$bench") == "$store" ]] || { echo "GC root does not point to the imported bench" >&2; exit 1; }
log "Installing the bench hash marker $hash..."
tmp=$(mktemp -- "${hash}.XXXXXX")
printf '%s' "$hash_contents" | base64 -d > "$tmp"
chmod 0644 "$tmp"
mv -f -- "$tmp" "$hash"
tmp=""
transaction_complete=1
rm -f -- "$archive"
log "Target bench receive complete."
\t'* &&
   ${archive##*/} =~ ^[a-f0-9]{64}\.export$ ]] || { echo "Invalid transfer archive path" >&2; exit 1; }
archive_dir=${archive%/*}
[[ -n $archive_dir && -d $archive_dir && ! -L $archive_dir && -f $archive && ! -L $archive ]] || { echo "Transfer archive is missing or unsafe" >&2; exit 1; }
read -r dir_owner dir_mode < <(stat -c '%u %a' -- "$archive_dir")
read -r file_owner file_mode < <(stat -c '%u %a' -- "$archive")
if [[ $dir_owner != "$file_owner" ]] || (( (8#$dir_mode & 022) != 0 || (8#$file_mode & 077) != 0 )); then
  echo "Unsafe transfer archive directory or file permissions" >&2
  exit 1
fi

progress_interval=15
child_pid=""
log() {
  printf '%s %s\n' "$(date +%H:%M:%S)" "$*" >&2
}

human_bytes() {
  numfmt --to=iec-i --suffix=B "$1"
}

run_logged() {
  local label=$1 start=$SECONDS pid status=0 elapsed=0 reported=0
  shift
  log "START $label"
  "$@" &
  pid=$!
  child_pid=$pid
  while kill -0 "$pid" 2>/dev/null; do
    sleep 1 || break
    kill -0 "$pid" 2>/dev/null || break
    elapsed=$((SECONDS - start))
    if ((elapsed - reported >= progress_interval)); then
      log "STILL RUNNING $label (${elapsed}s)"
      reported=$elapsed
    fi
  done
  wait "$pid" || status=$?
  child_pid=""
  log "DONE $label (exit $status, $((SECONDS - start))s)"
  return "$status"
}

run_reading_stdin() {
  local label=$1 total=$2 start=$SECONDS pid=0 position=0 status=0 elapsed=0 reported=0
  shift 2
  log "START $label"
  "$@" &
  pid=$!
  child_pid=$pid
  while kill -0 "$pid" 2>/dev/null; do
    sleep 1 || break
    kill -0 "$pid" 2>/dev/null || break
    elapsed=$((SECONDS - start))
    ((elapsed - reported >= progress_interval)) || continue
    reported=$elapsed
    position=$(awk '$1 == "pos:" { print $2 }' "/proc/$pid/fdinfo/0" 2>/dev/null) || position=""
    if [[ $position =~ ^[0-9]+$ ]]; then
      ((position > total)) && position=$total
      log "PROGRESS $label: $(human_bytes "$position") of $(human_bytes "$total") ($((position * 100 / total))%), ${elapsed}s elapsed"
    else
      log "STILL RUNNING $label (${elapsed}s)"
    fi
  done
  wait "$pid" || status=$?
  child_pid=""
  log "DONE $label (exit $status, $((SECONDS - start))s)"
  return "$status"
}

lookup_instance() {
  local name=$1 bench="" hash="" matches=0 local_instance="" bench_field="" hash_field=""
  while IFS=$'\t' read -r local_instance bench_field hash_field; do
    [[ $local_instance == "$name" ]] || continue
    matches=$((matches + 1))
    bench=$bench_field
    hash=$hash_field
  done < "$config"
  ((matches == 1)) || return 1
  printf '%s\n%s\n' "$bench" "$hash"
}

log "Reading the instance configuration from $config..."
target_paths=$(lookup_instance "$instance") ||
  { echo "Instance $instance is not configured exactly once in $config" >&2; exit 1; }
mapfile -t target_fields <<< "$target_paths"
[[ ${#target_fields[@]} == 2 && -n ${target_fields[0]} && -n ${target_fields[1]} ]] ||
  { echo "Instance $instance has an incomplete configuration" >&2; exit 1; }
bench=${target_fields[0]}
hash=${target_fields[1]}
for path in "$bench" "$hash"; do
  [[ $path == /* && $path != */ && $path != *$'\t'* && $path != *$'\n'* && $path != *$'\r'* ]] ||
    { echo "Invalid path in the configuration of instance $instance: $path" >&2; exit 1; }
done
log "Target instance $instance uses $bench and $hash."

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

  if [[ -n $child_pid ]]; then
    kill -TERM -- "-$child_pid" "$child_pid" 2>/dev/null || :
    wait "$child_pid" 2>/dev/null || :
    child_pid=""
  fi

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

log "Validating the target bench configuration..."
[[ $store == /nix/store/* && $store != /nix/store/*/* ]] || { echo "Invalid store path" >&2; exit 1; }
[[ $bench != "$hash" && $hash != "$bench/"* ]] || { echo "Hash must be outside the bench" >&2; exit 1; }
log "Preparing the target directories..."
for path in "$bench" "$hash"; do
  [[ $path == /var/lib/* && $path != */ && $path != *//* && $path != *$'\n'* && $path != *$'\r'* ]] ||
    { echo "Invalid target path: $path" >&2; exit 1; }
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

log "Verifying the transferred archive..."
actual_size=$(stat -c '%s' -- "$archive") || { echo "Could not read transfer archive size" >&2; exit 1; }
[[ $actual_size == "$expected_size" ]] ||
  { printf 'Incomplete transfer archive: received %s of %s bytes\n' "$actual_size" "$expected_size" >&2; exit 1; }
checksum_archive() {
  sha256sum < "$archive"
}
actual_sha=$(run_reading_stdin "archive checksum" "$expected_size" checksum_archive | cut -d ' ' -f 1) ||
  { echo "Could not compute the transfer archive checksum" >&2; exit 1; }
[[ $actual_sha == "$expected_sha" ]] || { echo "Transfer archive checksum mismatch" >&2; exit 1; }
log "Transfer archive verified: $(human_bytes "$expected_size"), sha256 $actual_sha."

log "Importing the Nix store archive..."
import_archive() {
  nix-store --import < "$archive" >/dev/null
}
run_reading_stdin "Nix import" "$expected_size" import_archive ||
  { echo "Nix store import failed" >&2; exit 1; }
[[ -d $store/apps/frappe ]] || { echo "Imported bench is missing apps/frappe" >&2; exit 1; }
log "Nix store archive imported."
log "Verifying the imported bench $store..."
run_logged "path verification" nix-store --verify-path "$store" || { echo "Imported bench verification failed" >&2; exit 1; }
log "Registering the target bench GC root $bench..."
bench_root_pending=1
nix-store --add-root "$bench" --realise "$store" >/dev/null
[[ $(readlink -e -- "$bench") == "$store" ]] || { echo "GC root does not point to the imported bench" >&2; exit 1; }
log "Installing the bench hash marker $hash..."
tmp=$(mktemp -- "${hash}.XXXXXX")
printf '%s' "$hash_contents" | base64 -d > "$tmp"
chmod 0644 "$tmp"
mv -f -- "$tmp" "$hash"
tmp=""
transaction_complete=1
rm -f -- "$archive"
log "Target bench receive complete."
