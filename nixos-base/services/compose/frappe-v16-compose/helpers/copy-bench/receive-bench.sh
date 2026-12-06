#!/usr/bin/env bash
set -euo pipefail
umask 077
[[ $EUID -eq 0 && $# -eq 5 ]] || { echo "Expected root and five arguments" >&2; exit 1; }
instance=$1 store_hash=$2 store_name=$3 staged_bench=$4 staged_hash=$5
config=/etc/my-frappe-helper/bench-targets.conf
[[ $instance =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ ]] || { echo "Invalid instance name" >&2; exit 1; }
[[ $store_hash =~ ^[0-9a-z]+$ ]] || { echo "Invalid store path hash" >&2; exit 1; }
[[ $store_name =~ ^[[:alnum:]._+?=-]+$ ]] || { echo "Invalid store path name" >&2; exit 1; }
[[ $staged_bench == /* && $staged_bench != *$'\n'* && $staged_bench != *$'\r'* && $staged_bench != *$'\t'* ]] ||
  { echo "Invalid staged bench path" >&2; exit 1; }
[[ $staged_hash == /* && $staged_hash != *$'\n'* && $staged_hash != *$'\r'* && $staged_hash != *$'\t'* ]] ||
  { echo "Invalid staged hash marker path" >&2; exit 1; }
staged_dir=${staged_bench%/*}
[[ $staged_dir == "${staged_hash%/*}" && -d $staged_dir && ! -L $staged_dir ]] ||
  { echo "Staged bench and hash marker do not share a directory" >&2; exit 1; }
[[ $(realpath -e -- "$staged_dir") == "$staged_dir" ]] || { echo "Staged directory is not canonical" >&2; exit 1; }
[[ -d $staged_bench && ! -L $staged_bench && -f $staged_hash && ! -L $staged_hash ]] ||
  { echo "Staged bench or hash marker is missing or unsafe" >&2; exit 1; }
staged_status=$(stat -c '%u %a' -- "$staged_bench") || { echo "Could not inspect staged bench" >&2; exit 1; }
read -r staged_owner staged_mode <<< "$staged_status"
dir_status=$(stat -c '%u %a' -- "$staged_dir") || { echo "Could not inspect the staging directory" >&2; exit 1; }
read -r dir_owner dir_mode <<< "$dir_status"
[[ $staged_owner == "$dir_owner" ]] ||
  { echo "Staged bench and staging directory have different owners" >&2; exit 1; }
(( (8#$staged_mode & 022) == 0 && (8#$dir_mode & 022) == 0 )) ||
  { echo "Staged bench or staging directory is group- or world-writable" >&2; exit 1; }
[[ $(stat -c '%u' -- "$staged_hash") == "$staged_owner" ]] ||
  { echo "Staged hash marker has an unsafe owner" >&2; exit 1; }
hash_contents=$(base64 -w 0 < "$staged_hash") || { echo "Could not read the staged hash marker" >&2; exit 1; }
[[ $hash_contents =~ ^[A-Za-z0-9+/]+={0,2}$ ]] || { echo "Invalid hash marker contents" >&2; exit 1; }

progress_interval=15
child_pid=""
current_step="target configuration validation"
interrupted_signal=""
tmp=""
stored=""
bench=""
hash=""
bench_root_pending=0
transaction_complete=0
bench_was_symlink=0
bench_original_link=""

log() {
  printf '%s %s\n' "$(date +%H:%M:%S)" "$*" >&2
}

run_logged() {
  local label=$1 start=$SECONDS pid status=0 elapsed=0 reported=0
  shift
  current_step=$label
  log "START $label"
  setsid "$@" &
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

cleanup() {
  local status=$?
  local current_target=""
  trap - EXIT HUP INT TERM
  if [[ -n $interrupted_signal ]]; then
    log "Target finalization was interrupted during $current_step by $interrupted_signal; rerun copy-bench to finish."
  elif ((status != 0)); then
    log "Target finalization failed during $current_step (exit $status)."
  fi

  if [[ -n $child_pid ]]; then
    kill -TERM -- "-$child_pid" "$child_pid" 2>/dev/null || :
    wait "$child_pid" 2>/dev/null || :
    child_pid=""
  fi

  if [[ -n $tmp ]]; then
    rm -f -- "$tmp" || status=1
  fi

  if ((transaction_complete)) && [[ -d $staged_dir && ! -L $staged_dir ]]; then
    rm -rf -- "$staged_bench" "$staged_hash" "$staged_bench.store" || status=1
  fi

  if ((transaction_complete == 0)); then
    if ((bench_root_pending)) && [[ -L $bench ]]; then
      current_target=$(readlink -e -- "$bench" 2>/dev/null || :)
      if [[ $current_target == "$stored" ]]; then
        log "Rolling back the incomplete bench GC root."
        if ((bench_was_symlink)); then
          ln -sfn -- "$bench_original_link" "$bench" || status=1
        else
          rm -f -- "$bench" || status=1
        fi
      fi
    fi
  fi

  exit "$status"
}

handle_signal() {
  interrupted_signal=$1
  exit "$2"
}

lookup_instance() {
  local name=$1 target_bench="" target_hash="" matches=0 configured_instance="" bench_field="" hash_field=""
  while IFS=$'\t' read -r configured_instance bench_field hash_field; do
    [[ $configured_instance == "$name" ]] || continue
    matches=$((matches + 1))
    target_bench=$bench_field
    target_hash=$hash_field
  done < "$config"
  ((matches == 1)) || return 1
  printf '%s\n%s\n' "$target_bench" "$target_hash"
}

trap cleanup EXIT
trap 'handle_signal SIGHUP 129' HUP
trap 'handle_signal SIGINT 130' INT
trap 'handle_signal SIGTERM 143' TERM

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

current_step="target directories and permission validation"
[[ $bench != "$hash" && $hash != "$bench/"* ]] || { echo "Hash must be outside the bench" >&2; exit 1; }
log "Checking the target directories..."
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
    [[ -e $current ]] || { echo "Parent directory does not exist: $current" >&2; exit 1; }
    [[ -d $current ]] || { echo "Not a directory: $current" >&2; exit 1; }
    read -r owner mode < <(stat -c '%u %a' -- "$current")
    if [[ $owner != 0 ]] || (( (8#$mode & 022) != 0 || (8#$mode & 0111) != 0111 )); then
      echo "Unsafe directory: $current (owner $owner, mode $mode)" >&2
      exit 1
    fi
  done
done
[[ ! -e $bench || -L $bench ]] || { echo "Bench exists and is not a symlink" >&2; exit 1; }
if [[ -L $bench ]]; then
  bench_owner=$(stat -c '%u' -- "$bench") || { echo "Could not inspect bench symlink" >&2; exit 1; }
  [[ $bench_owner == 0 ]] || { echo "Bench symlink is not root-owned" >&2; exit 1; }
  bench_was_symlink=1
  bench_original_link=$(readlink -- "$bench") || { echo "Could not read bench symlink" >&2; exit 1; }
fi
if [[ -e $hash || -L $hash ]]; then
  [[ -f $hash && ! -L $hash ]] || { echo "Hash marker is not a regular file" >&2; exit 1; }
  hash_status=$(stat -c '%u %a %h' -- "$hash") || { echo "Could not inspect hash marker" >&2; exit 1; }
  read -r hash_owner hash_mode hash_links <<< "$hash_status"
  [[ $hash_owner == 0 && $hash_links == 1 ]] &&
    (( (8#$hash_mode & 022) == 0 && (8#$hash_mode & 0111) == 0 )) ||
    { echo "Unsafe hash marker ownership or permissions" >&2; exit 1; }
fi

current_step="staged bench import"
expected_store="/nix/store/$store_hash-$store_name"
if [[ -d $expected_store && ! -L $expected_store ]]; then
  log "The staged bench is already imported as $expected_store."
  stored=$expected_store
  nix-store --check-validity "$stored" ||
    { echo "The imported store path is registered incorrectly" >&2; exit 1; }
else
  stored=$(nix store add-path --name "$store_name" "$staged_bench") ||
    { echo "Could not import the staged bench into the Nix store" >&2; exit 1; }
  [[ $stored == "$expected_store" ]] || { echo "Imported store path differs from the staged bench" >&2; exit 1; }
fi

current_step="imported Nix store path verification"
[[ -d $stored/apps/frappe ]] || { echo "Imported bench is missing apps/frappe" >&2; exit 1; }
log "Verifying the imported bench $stored..."
run_logged "Nix store path verification" nix-store --verify-path "$stored" ||
  { echo "Imported bench verification failed" >&2; exit 1; }
references=$(nix-store --query --references "$stored") ||
  { echo "Could not read the references of the imported bench" >&2; exit 1; }
for reference in $references; do
  [[ -e $reference ]] || { echo "Imported bench references a missing store path: $reference" >&2; exit 1; }
done

current_step="target bench GC-root registration"
log "Registering the target bench GC root $bench..."
bench_root_pending=1
run_logged "GC-root registration" nix-store --add-root "$bench" --realise "$stored" >/dev/null ||
  { echo "GC-root registration failed" >&2; exit 1; }
[[ $(readlink -e -- "$bench") == "$stored" ]] || { echo "GC root does not point to the imported bench" >&2; exit 1; }

current_step="target hash-marker installation"
log "Installing the bench hash marker $hash..."
tmp=$(mktemp -- "${hash}.XXXXXX")
printf '%s' "$hash_contents" | base64 -d > "$tmp"
chmod 0644 "$tmp"
mv -f -- "$tmp" "$hash"
tmp=""
transaction_complete=1
current_step="completed"
log "Target bench finalization complete."
