#!/usr/bin/env bash
set -euo pipefail
umask 077

usage() {
  cat <<'USAGE'
Usage:
  my-frappe-helper copy-bench \
    --host-instance NAME \
    --target-instance NAME \
    --target-host HOST \
    --target-tmp-dir PATH

Copy a configured Frappe bench and its hash marker to another host.

Required options:
  --host-instance NAME
      Instance name configured on this host.
  --target-instance NAME
      Instance name configured on the target host.
  --target-host HOST
      SSH destination, such as user@host or an SSH config alias.
  --target-tmp-dir PATH
      Directory on the target host for the resumable transfer archive.
      It is created automatically; use '~/path' for a path under the
      target user's home directory (quote it to prevent local expansion).

Other options:
  -h, --help
      Show this help and exit.

Run as a normal user, not root. The helper reads the bench paths from the
instance configuration of each host, authenticates source sudo, creates the
export archive, transfers it with rsync, and asks for the target sudo
password once the transfer is complete. SSH key authentication and a
trusted host key must already be configured.
USAGE
}

fail() {
  printf 'Error: %s\n' "$1" >&2
  exit 2
}

config=/etc/my-frappe-helper/bench-targets.conf
progress_interval=15
child_pid=""
host="" source_instance="" target_instance="" target_tmp_dir=""
declare -A seen=()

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

run_growing_file() {
  local label=$1 file=$2 total=$3 start=$SECONDS pid=0 size=0 status=0 elapsed=0 reported=0
  shift 3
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
    size=$(stat -c '%s' -- "$file" 2>/dev/null) || size=0
    [[ $size =~ ^[0-9]+$ ]] || size=0
    ((size > total)) && size=$total
    log "PROGRESS $label: $(human_bytes "$size") of $(human_bytes "$total") ($((size * 100 / total))%), ${elapsed}s elapsed"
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
  local name=$1 bench="" hash="" matches=0 instance="" bench_field="" hash_field=""
  while IFS=$'\t' read -r instance bench_field hash_field; do
    [[ $instance == "$name" ]] || continue
    matches=$((matches + 1))
    bench=$bench_field
    hash=$hash_field
  done < "$config"
  ((matches == 1)) || return 1
  printf '%s\n%s\n' "$bench" "$hash"
}

while (($#)); do
  case "$1" in
    -h|--help)
      usage
      exit 0
      ;;
    --target-host|--host-instance|--target-instance|--target-tmp-dir)
      option=$1
      (($# >= 2)) || fail "$option requires a value."
      [[ $2 != --* ]] || fail "$option requires a value; got another option instead."
      [[ -z ${seen[$option]+x} ]] || fail "$option was specified more than once."
      seen[$option]=1
      case "$option" in
        --target-host) host=$2 ;;
        --host-instance) source_instance=$2 ;;
        --target-instance) target_instance=$2 ;;
        --target-tmp-dir) target_tmp_dir=$2 ;;
      esac
      shift 2
      ;;
    *)
      fail "Unknown option: $1 (use --help for usage)."
      ;;
  esac
done

for option in --target-host --host-instance --target-instance --target-tmp-dir; do
  [[ -n ${seen[$option]+x} ]] || fail "Required option $option is missing (use --help for usage)."
done

[[ $EUID -ne 0 ]] || fail "Run this command as a normal user, not root."
[[ $host =~ ^[A-Za-z0-9_.@:-]+$ ]] || fail "Invalid --target-host value."
for value in "$source_instance" "$target_instance"; do
  [[ $value =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ ]] || fail "Invalid instance name: $value"
done
case "$target_tmp_dir" in
  "~"|"~/"*|/*) ;;
  *) fail "Invalid --target-tmp-dir value; use an absolute path or a quoted ~/ path." ;;
esac
[[ $target_tmp_dir != */ && $target_tmp_dir != *
  fail "Invalid --target-tmp-dir value; it must not have a trailing slash or repeated separators."
case "$target_tmp_dir/" in
  */../*|*/./*) fail "Invalid --target-tmp-dir value; dot path components are not allowed." ;;
esac
[[ -r $config ]] || fail "Cannot read $config."

log "Reading the instance configuration from $config..."
source_paths=$(lookup_instance "$source_instance") ||
  fail "Instance $source_instance is not configured exactly once in $config."
mapfile -t source_fields <<< "$source_paths"
[[ ${#source_fields[@]} == 2 && -n ${source_fields[0]} && -n ${source_fields[1]} ]] ||
  fail "Instance $source_instance has an incomplete configuration."
source_bench=${source_fields[0]}
source_hash=${source_fields[1]}
for path in "$source_bench" "$source_hash"; do
  [[ $path == /* && $path != */ && $path != *$'\t'* && $path != *$'\n'* && $path != *$'\r'* ]] ||
    fail "Invalid path in the configuration of instance $source_instance: $path"
done
log "Source instance $source_instance uses $source_bench and $source_hash."

log "Target transfer directory requested: $target_tmp_dir."

log "Authenticating source sudo..."
sudo -v || fail "Source sudo authentication failed."
log "Resolving the source bench..."
store_path=$(sudo -n readlink -e -- "$source_bench") || store_path=""
[[ $store_path == /nix/store/* && $store_path != /nix/store/*/* && -d $store_path/apps/frappe ]] ||
  fail "Instance $source_instance does not point at a built bench."
log "Source bench resolves to $store_path."
log "Reading the source hash marker $source_hash..."
hash_contents=$(sudo -n cat -- "$source_hash" | base64 -w 0) || hash_contents=""
[[ -n $hash_contents ]] || fail "Cannot read the source hash marker $source_hash."

log "Collecting the Nix store closure of $store_path..."
closure=$(run_logged "Nix store closure query" nix-store --query --requisites "$store_path") || closure=""
[[ -n $closure ]] || fail "The source bench resolves to an empty store closure."
mapfile -t paths <<< "$closure"
log "Closure contains ${#paths[@]} store paths; measuring its size..."
closure_bytes=$(run_logged "closure size measurement" nix-store --query --size "${paths[@]}" |
  awk '{ total += $1 } END { printf "%.0f", total }') || closure_bytes=""
[[ $closure_bytes =~ ^[0-9]+$ && $closure_bytes -gt 0 ]] || fail "Could not measure the Nix store closure."
log "Closure size on disk: $(human_bytes "$closure_bytes")."

source_tmp_dir=${TMPDIR:-/tmp}
[[ -d $source_tmp_dir && -w $source_tmp_dir ]] ||
  fail "The local temporary directory $source_tmp_dir does not exist or is not writable."
read -r avail_kib < <(df -Pk -- "$source_tmp_dir" | awk 'NR == 2 { print $4 }')
[[ $avail_kib =~ ^[0-9]+$ ]] || fail "Could not determine the free space of $source_tmp_dir."
((avail_kib * 1024 >= closure_bytes)) ||
  fail "The local temporary directory needs $(human_bytes "$closure_bytes") free but has $(human_bytes $((avail_kib * 1024)))."

ssh_pid="" ssh_in="" ssh_out="" ssh_reader_pid="" archive="" stage_file="" remote_partial=0
stop_ssh() {
  if [[ -n $ssh_in ]]; then
    exec {ssh_in}>&- || :
    ssh_in=""
  fi
  if [[ -n $ssh_out ]]; then
    exec {ssh_out}<&- || :
    ssh_out=""
  fi
  if [[ -n $ssh_pid ]]; then
    kill "$ssh_pid" 2>/dev/null || :
    wait "$ssh_pid" 2>/dev/null || :
    ssh_pid=""
  fi
  if [[ -n $ssh_reader_pid ]]; then
    kill "$ssh_reader_pid" 2>/dev/null || :
    wait "$ssh_reader_pid" 2>/dev/null || :
    ssh_reader_pid=""
  fi
}
cleanup() {
  local exit_status=$?
  trap - EXIT
  if [[ -n $child_pid ]]; then
    kill -TERM -- "-$child_pid" "$child_pid" 2>/dev/null || :
    wait "$child_pid" 2>/dev/null || :
    child_pid=""
  fi
  stop_ssh
  if [[ -n $archive ]]; then
    rm -f -- "$archive" || exit_status=1
    archive=""
  fi
  if ((remote_partial)) && [[ -n $stage_file ]]; then
    log "The partial archive $stage_file was kept on $host; the next run resumes from it."
  fi
  exit "$exit_status"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

log "Creating the local export archive in $source_tmp_dir..."
archive=$(mktemp -- "$source_tmp_dir/my-frappe-helper.XXXXXX") || fail "Could not create the local export archive in $source_tmp_dir."
export_archive() {
  nix-store --export "${paths[@]}" > "$archive"
}
run_growing_file "Nix export" "$archive" "$closure_bytes" export_archive || fail "Could not create the export archive."
archive_size=$(stat -c '%s' -- "$archive") || fail "Could not read the export archive size."
[[ $archive_size =~ ^[0-9]+$ && $archive_size -gt 0 ]] || fail "The export archive is empty."
log "Export archive ready: $(human_bytes "$archive_size")."

log "Computing the SHA-256 checksum of the export archive..."
checksum_archive() {
  sha256sum < "$archive"
}
archive_sha=$(run_reading_stdin "checksum computation" "$archive_size" checksum_archive | cut -d ' ' -f 1) ||
  fail "Could not compute the export archive checksum."
[[ $archive_sha =~ ^[a-f0-9]{64}$ ]] || fail "Invalid export archive checksum."
log "Export archive checksum: $archive_sha."

cache_key=$(printf '%s\n%s\n%s\n' "$host" "$target_instance" "$store_path" | sha256sum | cut -d ' ' -f 1)
target_tmp_dir_payload=$(printf '%s' "$target_tmp_dir" | base64 -w 0)
receiver=$(base64 -w 0 < "$(command -v my-frappe-helper-receive-bench)")
remote_script=$(cat <<'REMOTE'
set -euo pipefail
umask 077
cache_key=$1 expected_size=$2 target_tmp_dir_input=$3
[[ $cache_key =~ ^[[:xdigit:]]{64}$ && $expected_size =~ ^[0-9]+$ ]] || exit 1
printf 'CONNECTED\n'
case "$target_tmp_dir_input" in
  "~") target_tmp_dir=$HOME ;;
  "~/"*)
    [[ $HOME == /* ]] || { echo "Target HOME is not an absolute path." >&2; exit 1; }
    target_tmp_dir="$HOME/$(printf '%s' "$target_tmp_dir_input" | cut -c 3-)"
    ;;
  /*) target_tmp_dir=$target_tmp_dir_input ;;
  *) echo "Target temporary directory must be absolute or start with ~/." >&2; exit 1 ;;
esac
[[ $target_tmp_dir != "/" && $target_tmp_dir != *//* && $target_tmp_dir != *
  { echo "Invalid target temporary directory." >&2; exit 1; }
case "$target_tmp_dir/" in
  */../*|*/./*) echo "Dot path components are not allowed in the target temporary directory." >&2; exit 1 ;;
esac
mkdir -p -- "$target_tmp_dir" || { echo "Could not create target temporary directory $target_tmp_dir." >&2; exit 1; }
target_tmp_dir=$(realpath -e -- "$target_tmp_dir") || exit 1
[[ -d $target_tmp_dir && ! -L $target_tmp_dir ]] || exit 1
read -r dir_owner dir_mode < <(stat -c '%u %a' -- "$target_tmp_dir") || exit 1
[[ $dir_owner == "$UID" ]] || { echo "Target temporary directory is not owned by the SSH user: $target_tmp_dir." >&2; exit 1; }
(( (8#$dir_mode & 022) == 0 )) || { echo "Target temporary directory must not be group- or world-writable: $target_tmp_dir." >&2; exit 1; }
stage_file="$target_tmp_dir/$cache_key.export"
[[ ! -L $stage_file && ( ! -e $stage_file || -f $stage_file ) ]] || exit 1
stage_size=0
if [[ -f $stage_file ]]; then
  stage_size=$(stat -c '%s' -- "$stage_file") || exit 1
  if ((stage_size > expected_size)); then
    : > "$stage_file" || exit 1
    stage_size=0
  fi
fi
printf 'STAGE_FILE=%s\n' "$stage_file"
printf 'STAGE_SIZE=%s\n' "$stage_size"
head -n 1 | sudo -S -p "" -v || exit 1
printf 'READY\n'
IFS= read -r cmd || exit 1
exec bash -c "$cmd"
REMOTE
)
remote_payload=$(printf '%s' "$remote_script" | base64 -w 0)
remote="bash -c 'eval \"\$(printf %s $remote_payload | base64 -d)\"' _ $cache_key $archive_size $target_tmp_dir_payload"

log "Connecting to $host..."
coproc TRANSFER { exec ssh -T -o BatchMode=yes -o ConnectTimeout=10 "$host" "$remote"; }
ssh_pid=$TRANSFER_PID
exec {ssh_in}>&"${TRANSFER[1]}" {ssh_out}<&"${TRANSFER[0]}"
eval "exec ${TRANSFER[1]}>&- ${TRANSFER[0]}<&-"

connected=0
while IFS= read -r -t 15 line <&"$ssh_out"; do
  if [[ $line == CONNECTED ]]; then
    connected=1
    break
  fi
done
if ((connected == 0)); then
  stop_ssh
  fail "Could not establish an SSH session with $host."
fi

IFS= read -r stage_line <&"$ssh_out" || { stop_ssh; fail "Could not read the target staging path from $host."; }
stage_file=${stage_line#STAGE_FILE=}
[[ $stage_line == STAGE_FILE=* && $stage_file == /* && $stage_file == */"$cache_key".export &&
   $stage_file != *//* && $stage_file != *$'\t'* && $stage_file != *$'\r'* ]] ||
  { stop_ssh; fail "Invalid target staging path: $stage_line"; }
log "Target staging directory ready: ${stage_file%/*}."
IFS= read -r stage_line <&"$ssh_out" || { stop_ssh; fail "Could not read the target staging size from $host."; }
stage_size=${stage_line#STAGE_SIZE=}
[[ $stage_line == STAGE_SIZE=* && $stage_size =~ ^[0-9]+$ ]] ||
  { stop_ssh; fail "Invalid target staging size: $stage_line"; }
if ((stage_size > 0)); then
  log "Target staging file $stage_file holds $(human_bytes "$stage_size") of $(human_bytes "$archive_size"); rsync resumes from there."
else
  log "Target staging file $stage_file is empty; the transfer starts at the beginning."
fi

push_archive() {
  rsync --append-verify --protect-args --times --perms --chmod=F600 --human-readable \
    --info=progress2 --stats --timeout=120 \
    -e "ssh -T -o BatchMode=yes -o ConnectTimeout=10" \
    -- "$archive" "$host:$stage_file" >&2
}
remote_partial=1
run_logged "rsync transfer to $host" push_archive || fail "The rsync transfer to $host did not complete."
log "rsync transfer finished; the target holds $(human_bytes "$archive_size")."

log "Authenticating target sudo..."
IFS= read -r -s -p "Target sudo password for $host: " target_password </dev/tty
printf '\n' >/dev/tty
printf '%s\n' "$target_password" >&"$ssh_in"
unset target_password

ready=0
while IFS= read -r -t 60 line <&"$ssh_out"; do
  if [[ $line == READY ]]; then
    ready=1
    break
  fi
done
if ((ready == 0)); then
  stop_ssh
  fail "Target sudo authentication failed or timed out."
fi
log "Target sudo authenticated; asking $host to verify and import the archive..."

receiver_command="printf %s '$receiver' | base64 -d | sudo -n bash -s --"
for arg in "$target_instance" "$store_path" "$hash_contents" "$stage_file" "$archive_size" "$archive_sha"; do
  printf -v quoted_arg '%q' "$arg"
  receiver_command+=" $quoted_arg"
done

cat <&"$ssh_out" >&2 &
ssh_reader_pid=$!
exec {ssh_out}<&-
ssh_out=""
status=0
printf '%s\n' "$receiver_command" >&"$ssh_in" || status=1
exec {ssh_in}>&-
ssh_in=""
log "Waiting for the target checksum check, import, and GC-root registration; details arrive from $host."
if wait "$ssh_pid"; then
  ssh_status=0
else
  ssh_status=$?
fi
ssh_pid=""
if wait "$ssh_reader_pid"; then
  reader_status=0
else
  reader_status=$?
fi
ssh_reader_pid=""
((status == 0)) || echo "Could not send the import command to $host" >&2
((reader_status == 0)) || status=1
((ssh_status == 0)) || status=1
((status == 0)) || fail "The target import failed."
remote_partial=0
stage_file=""
rm -f -- "$archive"
archive=""
log "Bench transfer complete; the local export archive was removed."
\n'* && $target_tmp_dir != *
  fail "Invalid --target-tmp-dir value; it must not have a trailing slash or repeated separators."
case "$target_tmp_dir/" in
  */../*|*/./*) fail "Invalid --target-tmp-dir value; dot path components are not allowed." ;;
esac
[[ -r $config ]] || fail "Cannot read $config."

log "Reading the instance configuration from $config..."
source_paths=$(lookup_instance "$source_instance") ||
  fail "Instance $source_instance is not configured exactly once in $config."
mapfile -t source_fields <<< "$source_paths"
[[ ${#source_fields[@]} == 2 && -n ${source_fields[0]} && -n ${source_fields[1]} ]] ||
  fail "Instance $source_instance has an incomplete configuration."
source_bench=${source_fields[0]}
source_hash=${source_fields[1]}
for path in "$source_bench" "$source_hash"; do
  [[ $path == /* && $path != */ && $path != *$'\t'* && $path != *$'\n'* && $path != *$'\r'* ]] ||
    fail "Invalid path in the configuration of instance $source_instance: $path"
done
log "Source instance $source_instance uses $source_bench and $source_hash."

log "Target transfer directory requested: $target_tmp_dir."

log "Authenticating source sudo..."
sudo -v || fail "Source sudo authentication failed."
log "Resolving the source bench..."
store_path=$(sudo -n readlink -e -- "$source_bench") || store_path=""
[[ $store_path == /nix/store/* && $store_path != /nix/store/*/* && -d $store_path/apps/frappe ]] ||
  fail "Instance $source_instance does not point at a built bench."
log "Source bench resolves to $store_path."
log "Reading the source hash marker $source_hash..."
hash_contents=$(sudo -n cat -- "$source_hash" | base64 -w 0) || hash_contents=""
[[ -n $hash_contents ]] || fail "Cannot read the source hash marker $source_hash."

log "Collecting the Nix store closure of $store_path..."
closure=$(run_logged "Nix store closure query" nix-store --query --requisites "$store_path") || closure=""
[[ -n $closure ]] || fail "The source bench resolves to an empty store closure."
mapfile -t paths <<< "$closure"
log "Closure contains ${#paths[@]} store paths; measuring its size..."
closure_bytes=$(run_logged "closure size measurement" nix-store --query --size "${paths[@]}" |
  awk '{ total += $1 } END { printf "%.0f", total }') || closure_bytes=""
[[ $closure_bytes =~ ^[0-9]+$ && $closure_bytes -gt 0 ]] || fail "Could not measure the Nix store closure."
log "Closure size on disk: $(human_bytes "$closure_bytes")."

source_tmp_dir=${TMPDIR:-/tmp}
[[ -d $source_tmp_dir && -w $source_tmp_dir ]] ||
  fail "The local temporary directory $source_tmp_dir does not exist or is not writable."
read -r avail_kib < <(df -Pk -- "$source_tmp_dir" | awk 'NR == 2 { print $4 }')
[[ $avail_kib =~ ^[0-9]+$ ]] || fail "Could not determine the free space of $source_tmp_dir."
((avail_kib * 1024 >= closure_bytes)) ||
  fail "The local temporary directory needs $(human_bytes "$closure_bytes") free but has $(human_bytes $((avail_kib * 1024)))."

ssh_pid="" ssh_in="" ssh_out="" ssh_reader_pid="" archive="" stage_file="" remote_partial=0
stop_ssh() {
  if [[ -n $ssh_in ]]; then
    exec {ssh_in}>&- || :
    ssh_in=""
  fi
  if [[ -n $ssh_out ]]; then
    exec {ssh_out}<&- || :
    ssh_out=""
  fi
  if [[ -n $ssh_pid ]]; then
    kill "$ssh_pid" 2>/dev/null || :
    wait "$ssh_pid" 2>/dev/null || :
    ssh_pid=""
  fi
  if [[ -n $ssh_reader_pid ]]; then
    kill "$ssh_reader_pid" 2>/dev/null || :
    wait "$ssh_reader_pid" 2>/dev/null || :
    ssh_reader_pid=""
  fi
}
cleanup() {
  local exit_status=$?
  trap - EXIT
  if [[ -n $child_pid ]]; then
    kill -TERM -- "-$child_pid" "$child_pid" 2>/dev/null || :
    wait "$child_pid" 2>/dev/null || :
    child_pid=""
  fi
  stop_ssh
  if [[ -n $archive ]]; then
    rm -f -- "$archive" || exit_status=1
    archive=""
  fi
  if ((remote_partial)) && [[ -n $stage_file ]]; then
    log "The partial archive $stage_file was kept on $host; the next run resumes from it."
  fi
  exit "$exit_status"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

log "Creating the local export archive in $source_tmp_dir..."
archive=$(mktemp -- "$source_tmp_dir/my-frappe-helper.XXXXXX") || fail "Could not create the local export archive in $source_tmp_dir."
export_archive() {
  nix-store --export "${paths[@]}" > "$archive"
}
run_growing_file "Nix export" "$archive" "$closure_bytes" export_archive || fail "Could not create the export archive."
archive_size=$(stat -c '%s' -- "$archive") || fail "Could not read the export archive size."
[[ $archive_size =~ ^[0-9]+$ && $archive_size -gt 0 ]] || fail "The export archive is empty."
log "Export archive ready: $(human_bytes "$archive_size")."

log "Computing the SHA-256 checksum of the export archive..."
checksum_archive() {
  sha256sum < "$archive"
}
archive_sha=$(run_reading_stdin "checksum computation" "$archive_size" checksum_archive | cut -d ' ' -f 1) ||
  fail "Could not compute the export archive checksum."
[[ $archive_sha =~ ^[a-f0-9]{64}$ ]] || fail "Invalid export archive checksum."
log "Export archive checksum: $archive_sha."

cache_key=$(printf '%s\n%s\n%s\n' "$host" "$target_instance" "$store_path" | sha256sum | cut -d ' ' -f 1)
target_tmp_dir_payload=$(printf '%s' "$target_tmp_dir" | base64 -w 0)
receiver=$(base64 -w 0 < "$(command -v my-frappe-helper-receive-bench)")
remote_script=$(cat <<'REMOTE'
set -euo pipefail
umask 077
cache_key=$1 expected_size=$2 target_tmp_dir_input=$3
[[ $cache_key =~ ^[[:xdigit:]]{64}$ && $expected_size =~ ^[0-9]+$ ]] || exit 1
printf 'CONNECTED\n'
case "$target_tmp_dir_input" in
  "~") target_tmp_dir=$HOME ;;
  "~/"*)
    [[ $HOME == /* ]] || { echo "Target HOME is not an absolute path." >&2; exit 1; }
    target_tmp_dir="$HOME/$(printf '%s' "$target_tmp_dir_input" | cut -c 3-)"
    ;;
  /*) target_tmp_dir=$target_tmp_dir_input ;;
  *) echo "Target temporary directory must be absolute or start with ~/." >&2; exit 1 ;;
esac
[[ $target_tmp_dir != "/" && $target_tmp_dir != *//* && $target_tmp_dir != *$'\n'* && $target_tmp_dir != *$'\r'* ]] ||
  { echo "Invalid target temporary directory." >&2; exit 1; }
case "$target_tmp_dir/" in
  */../*|*/./*) echo "Dot path components are not allowed in the target temporary directory." >&2; exit 1 ;;
esac
mkdir -p -- "$target_tmp_dir" || { echo "Could not create target temporary directory $target_tmp_dir." >&2; exit 1; }
target_tmp_dir=$(realpath -e -- "$target_tmp_dir") || exit 1
[[ -d $target_tmp_dir && ! -L $target_tmp_dir ]] || exit 1
read -r dir_owner dir_mode < <(stat -c '%u %a' -- "$target_tmp_dir") || exit 1
[[ $dir_owner == "$UID" ]] || { echo "Target temporary directory is not owned by the SSH user: $target_tmp_dir." >&2; exit 1; }
(( (8#$dir_mode & 022) == 0 )) || { echo "Target temporary directory must not be group- or world-writable: $target_tmp_dir." >&2; exit 1; }
stage_file="$target_tmp_dir/$cache_key.export"
[[ ! -L $stage_file && ( ! -e $stage_file || -f $stage_file ) ]] || exit 1
stage_size=0
if [[ -f $stage_file ]]; then
  stage_size=$(stat -c '%s' -- "$stage_file") || exit 1
  if ((stage_size > expected_size)); then
    : > "$stage_file" || exit 1
    stage_size=0
  fi
fi
printf 'STAGE_FILE=%s\n' "$stage_file"
printf 'STAGE_SIZE=%s\n' "$stage_size"
head -n 1 | sudo -S -p "" -v || exit 1
printf 'READY\n'
IFS= read -r cmd || exit 1
exec bash -c "$cmd"
REMOTE
)
remote_payload=$(printf '%s' "$remote_script" | base64 -w 0)
remote="bash -c 'eval \"\$(printf %s $remote_payload | base64 -d)\"' _ $cache_key $archive_size $target_tmp_dir_payload"

log "Connecting to $host..."
coproc TRANSFER { exec ssh -T -o BatchMode=yes -o ConnectTimeout=10 "$host" "$remote"; }
ssh_pid=$TRANSFER_PID
exec {ssh_in}>&"${TRANSFER[1]}" {ssh_out}<&"${TRANSFER[0]}"
eval "exec ${TRANSFER[1]}>&- ${TRANSFER[0]}<&-"

connected=0
while IFS= read -r -t 15 line <&"$ssh_out"; do
  if [[ $line == CONNECTED ]]; then
    connected=1
    break
  fi
done
if ((connected == 0)); then
  stop_ssh
  fail "Could not establish an SSH session with $host."
fi

IFS= read -r stage_line <&"$ssh_out" || { stop_ssh; fail "Could not read the target staging path from $host."; }
stage_file=${stage_line#STAGE_FILE=}
[[ $stage_line == STAGE_FILE=* && $stage_file == /* && $stage_file == */"$cache_key".export &&
   $stage_file != *//* && $stage_file != *$'\t'* && $stage_file != *$'\r'* ]] ||
  { stop_ssh; fail "Invalid target staging path: $stage_line"; }
log "Target staging directory ready: ${stage_file%/*}."
IFS= read -r stage_line <&"$ssh_out" || { stop_ssh; fail "Could not read the target staging size from $host."; }
stage_size=${stage_line#STAGE_SIZE=}
[[ $stage_line == STAGE_SIZE=* && $stage_size =~ ^[0-9]+$ ]] ||
  { stop_ssh; fail "Invalid target staging size: $stage_line"; }
if ((stage_size > 0)); then
  log "Target staging file $stage_file holds $(human_bytes "$stage_size") of $(human_bytes "$archive_size"); rsync resumes from there."
else
  log "Target staging file $stage_file is empty; the transfer starts at the beginning."
fi

push_archive() {
  rsync --append-verify --protect-args --times --perms --chmod=F600 --human-readable \
    --info=progress2 --stats --timeout=120 \
    -e "ssh -T -o BatchMode=yes -o ConnectTimeout=10" \
    -- "$archive" "$host:$stage_file" >&2
}
remote_partial=1
run_logged "rsync transfer to $host" push_archive || fail "The rsync transfer to $host did not complete."
log "rsync transfer finished; the target holds $(human_bytes "$archive_size")."

log "Authenticating target sudo..."
IFS= read -r -s -p "Target sudo password for $host: " target_password </dev/tty
printf '\n' >/dev/tty
printf '%s\n' "$target_password" >&"$ssh_in"
unset target_password

ready=0
while IFS= read -r -t 60 line <&"$ssh_out"; do
  if [[ $line == READY ]]; then
    ready=1
    break
  fi
done
if ((ready == 0)); then
  stop_ssh
  fail "Target sudo authentication failed or timed out."
fi
log "Target sudo authenticated; asking $host to verify and import the archive..."

receiver_command="printf %s '$receiver' | base64 -d | sudo -n bash -s --"
for arg in "$target_instance" "$store_path" "$hash_contents" "$stage_file" "$archive_size" "$archive_sha"; do
  printf -v quoted_arg '%q' "$arg"
  receiver_command+=" $quoted_arg"
done

cat <&"$ssh_out" >&2 &
ssh_reader_pid=$!
exec {ssh_out}<&-
ssh_out=""
status=0
printf '%s\n' "$receiver_command" >&"$ssh_in" || status=1
exec {ssh_in}>&-
ssh_in=""
log "Waiting for the target checksum check, import, and GC-root registration; details arrive from $host."
if wait "$ssh_pid"; then
  ssh_status=0
else
  ssh_status=$?
fi
ssh_pid=""
if wait "$ssh_reader_pid"; then
  reader_status=0
else
  reader_status=$?
fi
ssh_reader_pid=""
((status == 0)) || echo "Could not send the import command to $host" >&2
((reader_status == 0)) || status=1
((ssh_status == 0)) || status=1
((status == 0)) || fail "The target import failed."
remote_partial=0
stage_file=""
rm -f -- "$archive"
archive=""
log "Bench transfer complete; the local export archive was removed."
\r'* && $target_tmp_dir != *
  fail "Invalid --target-tmp-dir value; it must not have a trailing slash or repeated separators."
case "$target_tmp_dir/" in
  */../*|*/./*) fail "Invalid --target-tmp-dir value; dot path components are not allowed." ;;
esac
[[ -r $config ]] || fail "Cannot read $config."

log "Reading the instance configuration from $config..."
source_paths=$(lookup_instance "$source_instance") ||
  fail "Instance $source_instance is not configured exactly once in $config."
mapfile -t source_fields <<< "$source_paths"
[[ ${#source_fields[@]} == 2 && -n ${source_fields[0]} && -n ${source_fields[1]} ]] ||
  fail "Instance $source_instance has an incomplete configuration."
source_bench=${source_fields[0]}
source_hash=${source_fields[1]}
for path in "$source_bench" "$source_hash"; do
  [[ $path == /* && $path != */ && $path != *$'\t'* && $path != *$'\n'* && $path != *$'\r'* ]] ||
    fail "Invalid path in the configuration of instance $source_instance: $path"
done
log "Source instance $source_instance uses $source_bench and $source_hash."

log "Target transfer directory requested: $target_tmp_dir."

log "Authenticating source sudo..."
sudo -v || fail "Source sudo authentication failed."
log "Resolving the source bench..."
store_path=$(sudo -n readlink -e -- "$source_bench") || store_path=""
[[ $store_path == /nix/store/* && $store_path != /nix/store/*/* && -d $store_path/apps/frappe ]] ||
  fail "Instance $source_instance does not point at a built bench."
log "Source bench resolves to $store_path."
log "Reading the source hash marker $source_hash..."
hash_contents=$(sudo -n cat -- "$source_hash" | base64 -w 0) || hash_contents=""
[[ -n $hash_contents ]] || fail "Cannot read the source hash marker $source_hash."

log "Collecting the Nix store closure of $store_path..."
closure=$(run_logged "Nix store closure query" nix-store --query --requisites "$store_path") || closure=""
[[ -n $closure ]] || fail "The source bench resolves to an empty store closure."
mapfile -t paths <<< "$closure"
log "Closure contains ${#paths[@]} store paths; measuring its size..."
closure_bytes=$(run_logged "closure size measurement" nix-store --query --size "${paths[@]}" |
  awk '{ total += $1 } END { printf "%.0f", total }') || closure_bytes=""
[[ $closure_bytes =~ ^[0-9]+$ && $closure_bytes -gt 0 ]] || fail "Could not measure the Nix store closure."
log "Closure size on disk: $(human_bytes "$closure_bytes")."

source_tmp_dir=${TMPDIR:-/tmp}
[[ -d $source_tmp_dir && -w $source_tmp_dir ]] ||
  fail "The local temporary directory $source_tmp_dir does not exist or is not writable."
read -r avail_kib < <(df -Pk -- "$source_tmp_dir" | awk 'NR == 2 { print $4 }')
[[ $avail_kib =~ ^[0-9]+$ ]] || fail "Could not determine the free space of $source_tmp_dir."
((avail_kib * 1024 >= closure_bytes)) ||
  fail "The local temporary directory needs $(human_bytes "$closure_bytes") free but has $(human_bytes $((avail_kib * 1024)))."

ssh_pid="" ssh_in="" ssh_out="" ssh_reader_pid="" archive="" stage_file="" remote_partial=0
stop_ssh() {
  if [[ -n $ssh_in ]]; then
    exec {ssh_in}>&- || :
    ssh_in=""
  fi
  if [[ -n $ssh_out ]]; then
    exec {ssh_out}<&- || :
    ssh_out=""
  fi
  if [[ -n $ssh_pid ]]; then
    kill "$ssh_pid" 2>/dev/null || :
    wait "$ssh_pid" 2>/dev/null || :
    ssh_pid=""
  fi
  if [[ -n $ssh_reader_pid ]]; then
    kill "$ssh_reader_pid" 2>/dev/null || :
    wait "$ssh_reader_pid" 2>/dev/null || :
    ssh_reader_pid=""
  fi
}
cleanup() {
  local exit_status=$?
  trap - EXIT
  if [[ -n $child_pid ]]; then
    kill -TERM -- "-$child_pid" "$child_pid" 2>/dev/null || :
    wait "$child_pid" 2>/dev/null || :
    child_pid=""
  fi
  stop_ssh
  if [[ -n $archive ]]; then
    rm -f -- "$archive" || exit_status=1
    archive=""
  fi
  if ((remote_partial)) && [[ -n $stage_file ]]; then
    log "The partial archive $stage_file was kept on $host; the next run resumes from it."
  fi
  exit "$exit_status"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

log "Creating the local export archive in $source_tmp_dir..."
archive=$(mktemp -- "$source_tmp_dir/my-frappe-helper.XXXXXX") || fail "Could not create the local export archive in $source_tmp_dir."
export_archive() {
  nix-store --export "${paths[@]}" > "$archive"
}
run_growing_file "Nix export" "$archive" "$closure_bytes" export_archive || fail "Could not create the export archive."
archive_size=$(stat -c '%s' -- "$archive") || fail "Could not read the export archive size."
[[ $archive_size =~ ^[0-9]+$ && $archive_size -gt 0 ]] || fail "The export archive is empty."
log "Export archive ready: $(human_bytes "$archive_size")."

log "Computing the SHA-256 checksum of the export archive..."
checksum_archive() {
  sha256sum < "$archive"
}
archive_sha=$(run_reading_stdin "checksum computation" "$archive_size" checksum_archive | cut -d ' ' -f 1) ||
  fail "Could not compute the export archive checksum."
[[ $archive_sha =~ ^[a-f0-9]{64}$ ]] || fail "Invalid export archive checksum."
log "Export archive checksum: $archive_sha."

cache_key=$(printf '%s\n%s\n%s\n' "$host" "$target_instance" "$store_path" | sha256sum | cut -d ' ' -f 1)
target_tmp_dir_payload=$(printf '%s' "$target_tmp_dir" | base64 -w 0)
receiver=$(base64 -w 0 < "$(command -v my-frappe-helper-receive-bench)")
remote_script=$(cat <<'REMOTE'
set -euo pipefail
umask 077
cache_key=$1 expected_size=$2 target_tmp_dir_input=$3
[[ $cache_key =~ ^[[:xdigit:]]{64}$ && $expected_size =~ ^[0-9]+$ ]] || exit 1
printf 'CONNECTED\n'
case "$target_tmp_dir_input" in
  "~") target_tmp_dir=$HOME ;;
  "~/"*)
    [[ $HOME == /* ]] || { echo "Target HOME is not an absolute path." >&2; exit 1; }
    target_tmp_dir="$HOME/$(printf '%s' "$target_tmp_dir_input" | cut -c 3-)"
    ;;
  /*) target_tmp_dir=$target_tmp_dir_input ;;
  *) echo "Target temporary directory must be absolute or start with ~/." >&2; exit 1 ;;
esac
[[ $target_tmp_dir != "/" && $target_tmp_dir != *//* && $target_tmp_dir != *$'\n'* && $target_tmp_dir != *$'\r'* ]] ||
  { echo "Invalid target temporary directory." >&2; exit 1; }
case "$target_tmp_dir/" in
  */../*|*/./*) echo "Dot path components are not allowed in the target temporary directory." >&2; exit 1 ;;
esac
mkdir -p -- "$target_tmp_dir" || { echo "Could not create target temporary directory $target_tmp_dir." >&2; exit 1; }
target_tmp_dir=$(realpath -e -- "$target_tmp_dir") || exit 1
[[ -d $target_tmp_dir && ! -L $target_tmp_dir ]] || exit 1
read -r dir_owner dir_mode < <(stat -c '%u %a' -- "$target_tmp_dir") || exit 1
[[ $dir_owner == "$UID" ]] || { echo "Target temporary directory is not owned by the SSH user: $target_tmp_dir." >&2; exit 1; }
(( (8#$dir_mode & 022) == 0 )) || { echo "Target temporary directory must not be group- or world-writable: $target_tmp_dir." >&2; exit 1; }
stage_file="$target_tmp_dir/$cache_key.export"
[[ ! -L $stage_file && ( ! -e $stage_file || -f $stage_file ) ]] || exit 1
stage_size=0
if [[ -f $stage_file ]]; then
  stage_size=$(stat -c '%s' -- "$stage_file") || exit 1
  if ((stage_size > expected_size)); then
    : > "$stage_file" || exit 1
    stage_size=0
  fi
fi
printf 'STAGE_FILE=%s\n' "$stage_file"
printf 'STAGE_SIZE=%s\n' "$stage_size"
head -n 1 | sudo -S -p "" -v || exit 1
printf 'READY\n'
IFS= read -r cmd || exit 1
exec bash -c "$cmd"
REMOTE
)
remote_payload=$(printf '%s' "$remote_script" | base64 -w 0)
remote="bash -c 'eval \"\$(printf %s $remote_payload | base64 -d)\"' _ $cache_key $archive_size $target_tmp_dir_payload"

log "Connecting to $host..."
coproc TRANSFER { exec ssh -T -o BatchMode=yes -o ConnectTimeout=10 "$host" "$remote"; }
ssh_pid=$TRANSFER_PID
exec {ssh_in}>&"${TRANSFER[1]}" {ssh_out}<&"${TRANSFER[0]}"
eval "exec ${TRANSFER[1]}>&- ${TRANSFER[0]}<&-"

connected=0
while IFS= read -r -t 15 line <&"$ssh_out"; do
  if [[ $line == CONNECTED ]]; then
    connected=1
    break
  fi
done
if ((connected == 0)); then
  stop_ssh
  fail "Could not establish an SSH session with $host."
fi

IFS= read -r stage_line <&"$ssh_out" || { stop_ssh; fail "Could not read the target staging path from $host."; }
stage_file=${stage_line#STAGE_FILE=}
[[ $stage_line == STAGE_FILE=* && $stage_file == /* && $stage_file == */"$cache_key".export &&
   $stage_file != *//* && $stage_file != *$'\t'* && $stage_file != *$'\r'* ]] ||
  { stop_ssh; fail "Invalid target staging path: $stage_line"; }
log "Target staging directory ready: ${stage_file%/*}."
IFS= read -r stage_line <&"$ssh_out" || { stop_ssh; fail "Could not read the target staging size from $host."; }
stage_size=${stage_line#STAGE_SIZE=}
[[ $stage_line == STAGE_SIZE=* && $stage_size =~ ^[0-9]+$ ]] ||
  { stop_ssh; fail "Invalid target staging size: $stage_line"; }
if ((stage_size > 0)); then
  log "Target staging file $stage_file holds $(human_bytes "$stage_size") of $(human_bytes "$archive_size"); rsync resumes from there."
else
  log "Target staging file $stage_file is empty; the transfer starts at the beginning."
fi

push_archive() {
  rsync --append-verify --protect-args --times --perms --chmod=F600 --human-readable \
    --info=progress2 --stats --timeout=120 \
    -e "ssh -T -o BatchMode=yes -o ConnectTimeout=10" \
    -- "$archive" "$host:$stage_file" >&2
}
remote_partial=1
run_logged "rsync transfer to $host" push_archive || fail "The rsync transfer to $host did not complete."
log "rsync transfer finished; the target holds $(human_bytes "$archive_size")."

log "Authenticating target sudo..."
IFS= read -r -s -p "Target sudo password for $host: " target_password </dev/tty
printf '\n' >/dev/tty
printf '%s\n' "$target_password" >&"$ssh_in"
unset target_password

ready=0
while IFS= read -r -t 60 line <&"$ssh_out"; do
  if [[ $line == READY ]]; then
    ready=1
    break
  fi
done
if ((ready == 0)); then
  stop_ssh
  fail "Target sudo authentication failed or timed out."
fi
log "Target sudo authenticated; asking $host to verify and import the archive..."

receiver_command="printf %s '$receiver' | base64 -d | sudo -n bash -s --"
for arg in "$target_instance" "$store_path" "$hash_contents" "$stage_file" "$archive_size" "$archive_sha"; do
  printf -v quoted_arg '%q' "$arg"
  receiver_command+=" $quoted_arg"
done

cat <&"$ssh_out" >&2 &
ssh_reader_pid=$!
exec {ssh_out}<&-
ssh_out=""
status=0
printf '%s\n' "$receiver_command" >&"$ssh_in" || status=1
exec {ssh_in}>&-
ssh_in=""
log "Waiting for the target checksum check, import, and GC-root registration; details arrive from $host."
if wait "$ssh_pid"; then
  ssh_status=0
else
  ssh_status=$?
fi
ssh_pid=""
if wait "$ssh_reader_pid"; then
  reader_status=0
else
  reader_status=$?
fi
ssh_reader_pid=""
((status == 0)) || echo "Could not send the import command to $host" >&2
((reader_status == 0)) || status=1
((ssh_status == 0)) || status=1
((status == 0)) || fail "The target import failed."
remote_partial=0
stage_file=""
rm -f -- "$archive"
archive=""
log "Bench transfer complete; the local export archive was removed."
\t'* && $target_tmp_dir != *//* ]] ||
  fail "Invalid --target-tmp-dir value; it must not have a trailing slash or repeated separators."
case "$target_tmp_dir/" in
  */../*|*/./*) fail "Invalid --target-tmp-dir value; dot path components are not allowed." ;;
esac
[[ -r $config ]] || fail "Cannot read $config."

log "Reading the instance configuration from $config..."
source_paths=$(lookup_instance "$source_instance") ||
  fail "Instance $source_instance is not configured exactly once in $config."
mapfile -t source_fields <<< "$source_paths"
[[ ${#source_fields[@]} == 2 && -n ${source_fields[0]} && -n ${source_fields[1]} ]] ||
  fail "Instance $source_instance has an incomplete configuration."
source_bench=${source_fields[0]}
source_hash=${source_fields[1]}
for path in "$source_bench" "$source_hash"; do
  [[ $path == /* && $path != */ && $path != *$'\t'* && $path != *$'\n'* && $path != *$'\r'* ]] ||
    fail "Invalid path in the configuration of instance $source_instance: $path"
done
log "Source instance $source_instance uses $source_bench and $source_hash."

log "Target transfer directory requested: $target_tmp_dir."

log "Authenticating source sudo..."
sudo -v || fail "Source sudo authentication failed."
log "Resolving the source bench..."
store_path=$(sudo -n readlink -e -- "$source_bench") || store_path=""
[[ $store_path == /nix/store/* && $store_path != /nix/store/*/* && -d $store_path/apps/frappe ]] ||
  fail "Instance $source_instance does not point at a built bench."
log "Source bench resolves to $store_path."
log "Reading the source hash marker $source_hash..."
hash_contents=$(sudo -n cat -- "$source_hash" | base64 -w 0) || hash_contents=""
[[ -n $hash_contents ]] || fail "Cannot read the source hash marker $source_hash."

log "Collecting the Nix store closure of $store_path..."
closure=$(run_logged "Nix store closure query" nix-store --query --requisites "$store_path") || closure=""
[[ -n $closure ]] || fail "The source bench resolves to an empty store closure."
mapfile -t paths <<< "$closure"
log "Closure contains ${#paths[@]} store paths; measuring its size..."
closure_bytes=$(run_logged "closure size measurement" nix-store --query --size "${paths[@]}" |
  awk '{ total += $1 } END { printf "%.0f", total }') || closure_bytes=""
[[ $closure_bytes =~ ^[0-9]+$ && $closure_bytes -gt 0 ]] || fail "Could not measure the Nix store closure."
log "Closure size on disk: $(human_bytes "$closure_bytes")."

source_tmp_dir=${TMPDIR:-/tmp}
[[ -d $source_tmp_dir && -w $source_tmp_dir ]] ||
  fail "The local temporary directory $source_tmp_dir does not exist or is not writable."
read -r avail_kib < <(df -Pk -- "$source_tmp_dir" | awk 'NR == 2 { print $4 }')
[[ $avail_kib =~ ^[0-9]+$ ]] || fail "Could not determine the free space of $source_tmp_dir."
((avail_kib * 1024 >= closure_bytes)) ||
  fail "The local temporary directory needs $(human_bytes "$closure_bytes") free but has $(human_bytes $((avail_kib * 1024)))."

ssh_pid="" ssh_in="" ssh_out="" ssh_reader_pid="" archive="" stage_file="" remote_partial=0
stop_ssh() {
  if [[ -n $ssh_in ]]; then
    exec {ssh_in}>&- || :
    ssh_in=""
  fi
  if [[ -n $ssh_out ]]; then
    exec {ssh_out}<&- || :
    ssh_out=""
  fi
  if [[ -n $ssh_pid ]]; then
    kill "$ssh_pid" 2>/dev/null || :
    wait "$ssh_pid" 2>/dev/null || :
    ssh_pid=""
  fi
  if [[ -n $ssh_reader_pid ]]; then
    kill "$ssh_reader_pid" 2>/dev/null || :
    wait "$ssh_reader_pid" 2>/dev/null || :
    ssh_reader_pid=""
  fi
}
cleanup() {
  local exit_status=$?
  trap - EXIT
  if [[ -n $child_pid ]]; then
    kill -TERM -- "-$child_pid" "$child_pid" 2>/dev/null || :
    wait "$child_pid" 2>/dev/null || :
    child_pid=""
  fi
  stop_ssh
  if [[ -n $archive ]]; then
    rm -f -- "$archive" || exit_status=1
    archive=""
  fi
  if ((remote_partial)) && [[ -n $stage_file ]]; then
    log "The partial archive $stage_file was kept on $host; the next run resumes from it."
  fi
  exit "$exit_status"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

log "Creating the local export archive in $source_tmp_dir..."
archive=$(mktemp -- "$source_tmp_dir/my-frappe-helper.XXXXXX") || fail "Could not create the local export archive in $source_tmp_dir."
export_archive() {
  nix-store --export "${paths[@]}" > "$archive"
}
run_growing_file "Nix export" "$archive" "$closure_bytes" export_archive || fail "Could not create the export archive."
archive_size=$(stat -c '%s' -- "$archive") || fail "Could not read the export archive size."
[[ $archive_size =~ ^[0-9]+$ && $archive_size -gt 0 ]] || fail "The export archive is empty."
log "Export archive ready: $(human_bytes "$archive_size")."

log "Computing the SHA-256 checksum of the export archive..."
checksum_archive() {
  sha256sum < "$archive"
}
archive_sha=$(run_reading_stdin "checksum computation" "$archive_size" checksum_archive | cut -d ' ' -f 1) ||
  fail "Could not compute the export archive checksum."
[[ $archive_sha =~ ^[a-f0-9]{64}$ ]] || fail "Invalid export archive checksum."
log "Export archive checksum: $archive_sha."

cache_key=$(printf '%s\n%s\n%s\n' "$host" "$target_instance" "$store_path" | sha256sum | cut -d ' ' -f 1)
target_tmp_dir_payload=$(printf '%s' "$target_tmp_dir" | base64 -w 0)
receiver=$(base64 -w 0 < "$(command -v my-frappe-helper-receive-bench)")
remote_script=$(cat <<'REMOTE'
set -euo pipefail
umask 077
cache_key=$1 expected_size=$2 target_tmp_dir_input=$3
[[ $cache_key =~ ^[[:xdigit:]]{64}$ && $expected_size =~ ^[0-9]+$ ]] || exit 1
printf 'CONNECTED\n'
case "$target_tmp_dir_input" in
  "~") target_tmp_dir=$HOME ;;
  "~/"*)
    [[ $HOME == /* ]] || { echo "Target HOME is not an absolute path." >&2; exit 1; }
    target_tmp_dir="$HOME/$(printf '%s' "$target_tmp_dir_input" | cut -c 3-)"
    ;;
  /*) target_tmp_dir=$target_tmp_dir_input ;;
  *) echo "Target temporary directory must be absolute or start with ~/." >&2; exit 1 ;;
esac
[[ $target_tmp_dir != "/" && $target_tmp_dir != *//* && $target_tmp_dir != *$'\n'* && $target_tmp_dir != *$'\r'* ]] ||
  { echo "Invalid target temporary directory." >&2; exit 1; }
case "$target_tmp_dir/" in
  */../*|*/./*) echo "Dot path components are not allowed in the target temporary directory." >&2; exit 1 ;;
esac
mkdir -p -- "$target_tmp_dir" || { echo "Could not create target temporary directory $target_tmp_dir." >&2; exit 1; }
target_tmp_dir=$(realpath -e -- "$target_tmp_dir") || exit 1
[[ -d $target_tmp_dir && ! -L $target_tmp_dir ]] || exit 1
read -r dir_owner dir_mode < <(stat -c '%u %a' -- "$target_tmp_dir") || exit 1
[[ $dir_owner == "$UID" ]] || { echo "Target temporary directory is not owned by the SSH user: $target_tmp_dir." >&2; exit 1; }
(( (8#$dir_mode & 022) == 0 )) || { echo "Target temporary directory must not be group- or world-writable: $target_tmp_dir." >&2; exit 1; }
stage_file="$target_tmp_dir/$cache_key.export"
[[ ! -L $stage_file && ( ! -e $stage_file || -f $stage_file ) ]] || exit 1
stage_size=0
if [[ -f $stage_file ]]; then
  stage_size=$(stat -c '%s' -- "$stage_file") || exit 1
  if ((stage_size > expected_size)); then
    : > "$stage_file" || exit 1
    stage_size=0
  fi
fi
printf 'STAGE_FILE=%s\n' "$stage_file"
printf 'STAGE_SIZE=%s\n' "$stage_size"
head -n 1 | sudo -S -p "" -v || exit 1
printf 'READY\n'
IFS= read -r cmd || exit 1
exec bash -c "$cmd"
REMOTE
)
remote_payload=$(printf '%s' "$remote_script" | base64 -w 0)
remote="bash -c 'eval \"\$(printf %s $remote_payload | base64 -d)\"' _ $cache_key $archive_size $target_tmp_dir_payload"

log "Connecting to $host..."
coproc TRANSFER { exec ssh -T -o BatchMode=yes -o ConnectTimeout=10 "$host" "$remote"; }
ssh_pid=$TRANSFER_PID
exec {ssh_in}>&"${TRANSFER[1]}" {ssh_out}<&"${TRANSFER[0]}"
eval "exec ${TRANSFER[1]}>&- ${TRANSFER[0]}<&-"

connected=0
while IFS= read -r -t 15 line <&"$ssh_out"; do
  if [[ $line == CONNECTED ]]; then
    connected=1
    break
  fi
done
if ((connected == 0)); then
  stop_ssh
  fail "Could not establish an SSH session with $host."
fi

IFS= read -r stage_line <&"$ssh_out" || { stop_ssh; fail "Could not read the target staging path from $host."; }
stage_file=${stage_line#STAGE_FILE=}
[[ $stage_line == STAGE_FILE=* && $stage_file == /* && $stage_file == */"$cache_key".export &&
   $stage_file != *//* && $stage_file != *$'\t'* && $stage_file != *$'\r'* ]] ||
  { stop_ssh; fail "Invalid target staging path: $stage_line"; }
log "Target staging directory ready: ${stage_file%/*}."
IFS= read -r stage_line <&"$ssh_out" || { stop_ssh; fail "Could not read the target staging size from $host."; }
stage_size=${stage_line#STAGE_SIZE=}
[[ $stage_line == STAGE_SIZE=* && $stage_size =~ ^[0-9]+$ ]] ||
  { stop_ssh; fail "Invalid target staging size: $stage_line"; }
if ((stage_size > 0)); then
  log "Target staging file $stage_file holds $(human_bytes "$stage_size") of $(human_bytes "$archive_size"); rsync resumes from there."
else
  log "Target staging file $stage_file is empty; the transfer starts at the beginning."
fi

push_archive() {
  rsync --append-verify --protect-args --times --perms --chmod=F600 --human-readable \
    --info=progress2 --stats --timeout=120 \
    -e "ssh -T -o BatchMode=yes -o ConnectTimeout=10" \
    -- "$archive" "$host:$stage_file" >&2
}
remote_partial=1
run_logged "rsync transfer to $host" push_archive || fail "The rsync transfer to $host did not complete."
log "rsync transfer finished; the target holds $(human_bytes "$archive_size")."

log "Authenticating target sudo..."
IFS= read -r -s -p "Target sudo password for $host: " target_password </dev/tty
printf '\n' >/dev/tty
printf '%s\n' "$target_password" >&"$ssh_in"
unset target_password

ready=0
while IFS= read -r -t 60 line <&"$ssh_out"; do
  if [[ $line == READY ]]; then
    ready=1
    break
  fi
done
if ((ready == 0)); then
  stop_ssh
  fail "Target sudo authentication failed or timed out."
fi
log "Target sudo authenticated; asking $host to verify and import the archive..."

receiver_command="printf %s '$receiver' | base64 -d | sudo -n bash -s --"
for arg in "$target_instance" "$store_path" "$hash_contents" "$stage_file" "$archive_size" "$archive_sha"; do
  printf -v quoted_arg '%q' "$arg"
  receiver_command+=" $quoted_arg"
done

cat <&"$ssh_out" >&2 &
ssh_reader_pid=$!
exec {ssh_out}<&-
ssh_out=""
status=0
printf '%s\n' "$receiver_command" >&"$ssh_in" || status=1
exec {ssh_in}>&-
ssh_in=""
log "Waiting for the target checksum check, import, and GC-root registration; details arrive from $host."
if wait "$ssh_pid"; then
  ssh_status=0
else
  ssh_status=$?
fi
ssh_pid=""
if wait "$ssh_reader_pid"; then
  reader_status=0
else
  reader_status=$?
fi
ssh_reader_pid=""
((status == 0)) || echo "Could not send the import command to $host" >&2
((reader_status == 0)) || status=1
((ssh_status == 0)) || status=1
((status == 0)) || fail "The target import failed."
remote_partial=0
stage_file=""
rm -f -- "$archive"
archive=""
log "Bench transfer complete; the local export archive was removed."
\n'* && $target_tmp_dir != *
  { echo "Invalid target temporary directory." >&2; exit 1; }
case "$target_tmp_dir/" in
  */../*|*/./*) echo "Dot path components are not allowed in the target temporary directory." >&2; exit 1 ;;
esac
mkdir -p -- "$target_tmp_dir" || { echo "Could not create target temporary directory $target_tmp_dir." >&2; exit 1; }
target_tmp_dir=$(realpath -e -- "$target_tmp_dir") || exit 1
[[ -d $target_tmp_dir && ! -L $target_tmp_dir ]] || exit 1
read -r dir_owner dir_mode < <(stat -c '%u %a' -- "$target_tmp_dir") || exit 1
[[ $dir_owner == "$UID" ]] || { echo "Target temporary directory is not owned by the SSH user: $target_tmp_dir." >&2; exit 1; }
(( (8#$dir_mode & 022) == 0 )) || { echo "Target temporary directory must not be group- or world-writable: $target_tmp_dir." >&2; exit 1; }
stage_file="$target_tmp_dir/$cache_key.export"
[[ ! -L $stage_file && ( ! -e $stage_file || -f $stage_file ) ]] || exit 1
stage_size=0
if [[ -f $stage_file ]]; then
  stage_size=$(stat -c '%s' -- "$stage_file") || exit 1
  if ((stage_size > expected_size)); then
    : > "$stage_file" || exit 1
    stage_size=0
  fi
fi
printf 'STAGE_FILE=%s\n' "$stage_file"
printf 'STAGE_SIZE=%s\n' "$stage_size"
head -n 1 | sudo -S -p "" -v || exit 1
printf 'READY\n'
IFS= read -r cmd || exit 1
exec bash -c "$cmd"
REMOTE
)
remote_payload=$(printf '%s' "$remote_script" | base64 -w 0)
remote="bash -c 'eval \"\$(printf %s $remote_payload | base64 -d)\"' _ $cache_key $archive_size $target_tmp_dir_payload"

log "Connecting to $host..."
coproc TRANSFER { exec ssh -T -o BatchMode=yes -o ConnectTimeout=10 "$host" "$remote"; }
ssh_pid=$TRANSFER_PID
exec {ssh_in}>&"${TRANSFER[1]}" {ssh_out}<&"${TRANSFER[0]}"
eval "exec ${TRANSFER[1]}>&- ${TRANSFER[0]}<&-"

connected=0
while IFS= read -r -t 15 line <&"$ssh_out"; do
  if [[ $line == CONNECTED ]]; then
    connected=1
    break
  fi
done
if ((connected == 0)); then
  stop_ssh
  fail "Could not establish an SSH session with $host."
fi

IFS= read -r stage_line <&"$ssh_out" || { stop_ssh; fail "Could not read the target staging path from $host."; }
stage_file=${stage_line#STAGE_FILE=}
[[ $stage_line == STAGE_FILE=* && $stage_file == /* && $stage_file == */"$cache_key".export &&
   $stage_file != *//* && $stage_file != *$'\t'* && $stage_file != *$'\r'* ]] ||
  { stop_ssh; fail "Invalid target staging path: $stage_line"; }
log "Target staging directory ready: ${stage_file%/*}."
IFS= read -r stage_line <&"$ssh_out" || { stop_ssh; fail "Could not read the target staging size from $host."; }
stage_size=${stage_line#STAGE_SIZE=}
[[ $stage_line == STAGE_SIZE=* && $stage_size =~ ^[0-9]+$ ]] ||
  { stop_ssh; fail "Invalid target staging size: $stage_line"; }
if ((stage_size > 0)); then
  log "Target staging file $stage_file holds $(human_bytes "$stage_size") of $(human_bytes "$archive_size"); rsync resumes from there."
else
  log "Target staging file $stage_file is empty; the transfer starts at the beginning."
fi

push_archive() {
  rsync --append-verify --protect-args --times --perms --chmod=F600 --human-readable \
    --info=progress2 --stats --timeout=120 \
    -e "ssh -T -o BatchMode=yes -o ConnectTimeout=10" \
    -- "$archive" "$host:$stage_file" >&2
}
remote_partial=1
run_logged "rsync transfer to $host" push_archive || fail "The rsync transfer to $host did not complete."
log "rsync transfer finished; the target holds $(human_bytes "$archive_size")."

log "Authenticating target sudo..."
IFS= read -r -s -p "Target sudo password for $host: " target_password </dev/tty
printf '\n' >/dev/tty
printf '%s\n' "$target_password" >&"$ssh_in"
unset target_password

ready=0
while IFS= read -r -t 60 line <&"$ssh_out"; do
  if [[ $line == READY ]]; then
    ready=1
    break
  fi
done
if ((ready == 0)); then
  stop_ssh
  fail "Target sudo authentication failed or timed out."
fi
log "Target sudo authenticated; asking $host to verify and import the archive..."

receiver_command="printf %s '$receiver' | base64 -d | sudo -n bash -s --"
for arg in "$target_instance" "$store_path" "$hash_contents" "$stage_file" "$archive_size" "$archive_sha"; do
  printf -v quoted_arg '%q' "$arg"
  receiver_command+=" $quoted_arg"
done

cat <&"$ssh_out" >&2 &
ssh_reader_pid=$!
exec {ssh_out}<&-
ssh_out=""
status=0
printf '%s\n' "$receiver_command" >&"$ssh_in" || status=1
exec {ssh_in}>&-
ssh_in=""
log "Waiting for the target checksum check, import, and GC-root registration; details arrive from $host."
if wait "$ssh_pid"; then
  ssh_status=0
else
  ssh_status=$?
fi
ssh_pid=""
if wait "$ssh_reader_pid"; then
  reader_status=0
else
  reader_status=$?
fi
ssh_reader_pid=""
((status == 0)) || echo "Could not send the import command to $host" >&2
((reader_status == 0)) || status=1
((ssh_status == 0)) || status=1
((status == 0)) || fail "The target import failed."
remote_partial=0
stage_file=""
rm -f -- "$archive"
archive=""
log "Bench transfer complete; the local export archive was removed."
\n'* && $target_tmp_dir != *
  fail "Invalid --target-tmp-dir value; it must not have a trailing slash or repeated separators."
case "$target_tmp_dir/" in
  */../*|*/./*) fail "Invalid --target-tmp-dir value; dot path components are not allowed." ;;
esac
[[ -r $config ]] || fail "Cannot read $config."

log "Reading the instance configuration from $config..."
source_paths=$(lookup_instance "$source_instance") ||
  fail "Instance $source_instance is not configured exactly once in $config."
mapfile -t source_fields <<< "$source_paths"
[[ ${#source_fields[@]} == 2 && -n ${source_fields[0]} && -n ${source_fields[1]} ]] ||
  fail "Instance $source_instance has an incomplete configuration."
source_bench=${source_fields[0]}
source_hash=${source_fields[1]}
for path in "$source_bench" "$source_hash"; do
  [[ $path == /* && $path != */ && $path != *$'\t'* && $path != *$'\n'* && $path != *$'\r'* ]] ||
    fail "Invalid path in the configuration of instance $source_instance: $path"
done
log "Source instance $source_instance uses $source_bench and $source_hash."

log "Target transfer directory requested: $target_tmp_dir."

log "Authenticating source sudo..."
sudo -v || fail "Source sudo authentication failed."
log "Resolving the source bench..."
store_path=$(sudo -n readlink -e -- "$source_bench") || store_path=""
[[ $store_path == /nix/store/* && $store_path != /nix/store/*/* && -d $store_path/apps/frappe ]] ||
  fail "Instance $source_instance does not point at a built bench."
log "Source bench resolves to $store_path."
log "Reading the source hash marker $source_hash..."
hash_contents=$(sudo -n cat -- "$source_hash" | base64 -w 0) || hash_contents=""
[[ -n $hash_contents ]] || fail "Cannot read the source hash marker $source_hash."

log "Collecting the Nix store closure of $store_path..."
closure=$(run_logged "Nix store closure query" nix-store --query --requisites "$store_path") || closure=""
[[ -n $closure ]] || fail "The source bench resolves to an empty store closure."
mapfile -t paths <<< "$closure"
log "Closure contains ${#paths[@]} store paths; measuring its size..."
closure_bytes=$(run_logged "closure size measurement" nix-store --query --size "${paths[@]}" |
  awk '{ total += $1 } END { printf "%.0f", total }') || closure_bytes=""
[[ $closure_bytes =~ ^[0-9]+$ && $closure_bytes -gt 0 ]] || fail "Could not measure the Nix store closure."
log "Closure size on disk: $(human_bytes "$closure_bytes")."

source_tmp_dir=${TMPDIR:-/tmp}
[[ -d $source_tmp_dir && -w $source_tmp_dir ]] ||
  fail "The local temporary directory $source_tmp_dir does not exist or is not writable."
read -r avail_kib < <(df -Pk -- "$source_tmp_dir" | awk 'NR == 2 { print $4 }')
[[ $avail_kib =~ ^[0-9]+$ ]] || fail "Could not determine the free space of $source_tmp_dir."
((avail_kib * 1024 >= closure_bytes)) ||
  fail "The local temporary directory needs $(human_bytes "$closure_bytes") free but has $(human_bytes $((avail_kib * 1024)))."

ssh_pid="" ssh_in="" ssh_out="" ssh_reader_pid="" archive="" stage_file="" remote_partial=0
stop_ssh() {
  if [[ -n $ssh_in ]]; then
    exec {ssh_in}>&- || :
    ssh_in=""
  fi
  if [[ -n $ssh_out ]]; then
    exec {ssh_out}<&- || :
    ssh_out=""
  fi
  if [[ -n $ssh_pid ]]; then
    kill "$ssh_pid" 2>/dev/null || :
    wait "$ssh_pid" 2>/dev/null || :
    ssh_pid=""
  fi
  if [[ -n $ssh_reader_pid ]]; then
    kill "$ssh_reader_pid" 2>/dev/null || :
    wait "$ssh_reader_pid" 2>/dev/null || :
    ssh_reader_pid=""
  fi
}
cleanup() {
  local exit_status=$?
  trap - EXIT
  if [[ -n $child_pid ]]; then
    kill -TERM -- "-$child_pid" "$child_pid" 2>/dev/null || :
    wait "$child_pid" 2>/dev/null || :
    child_pid=""
  fi
  stop_ssh
  if [[ -n $archive ]]; then
    rm -f -- "$archive" || exit_status=1
    archive=""
  fi
  if ((remote_partial)) && [[ -n $stage_file ]]; then
    log "The partial archive $stage_file was kept on $host; the next run resumes from it."
  fi
  exit "$exit_status"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

log "Creating the local export archive in $source_tmp_dir..."
archive=$(mktemp -- "$source_tmp_dir/my-frappe-helper.XXXXXX") || fail "Could not create the local export archive in $source_tmp_dir."
export_archive() {
  nix-store --export "${paths[@]}" > "$archive"
}
run_growing_file "Nix export" "$archive" "$closure_bytes" export_archive || fail "Could not create the export archive."
archive_size=$(stat -c '%s' -- "$archive") || fail "Could not read the export archive size."
[[ $archive_size =~ ^[0-9]+$ && $archive_size -gt 0 ]] || fail "The export archive is empty."
log "Export archive ready: $(human_bytes "$archive_size")."

log "Computing the SHA-256 checksum of the export archive..."
checksum_archive() {
  sha256sum < "$archive"
}
archive_sha=$(run_reading_stdin "checksum computation" "$archive_size" checksum_archive | cut -d ' ' -f 1) ||
  fail "Could not compute the export archive checksum."
[[ $archive_sha =~ ^[a-f0-9]{64}$ ]] || fail "Invalid export archive checksum."
log "Export archive checksum: $archive_sha."

cache_key=$(printf '%s\n%s\n%s\n' "$host" "$target_instance" "$store_path" | sha256sum | cut -d ' ' -f 1)
target_tmp_dir_payload=$(printf '%s' "$target_tmp_dir" | base64 -w 0)
receiver=$(base64 -w 0 < "$(command -v my-frappe-helper-receive-bench)")
remote_script=$(cat <<'REMOTE'
set -euo pipefail
umask 077
cache_key=$1 expected_size=$2 target_tmp_dir_input=$3
[[ $cache_key =~ ^[[:xdigit:]]{64}$ && $expected_size =~ ^[0-9]+$ ]] || exit 1
printf 'CONNECTED\n'
case "$target_tmp_dir_input" in
  "~") target_tmp_dir=$HOME ;;
  "~/"*)
    [[ $HOME == /* ]] || { echo "Target HOME is not an absolute path." >&2; exit 1; }
    target_tmp_dir="$HOME/$(printf '%s' "$target_tmp_dir_input" | cut -c 3-)"
    ;;
  /*) target_tmp_dir=$target_tmp_dir_input ;;
  *) echo "Target temporary directory must be absolute or start with ~/." >&2; exit 1 ;;
esac
[[ $target_tmp_dir != "/" && $target_tmp_dir != *//* && $target_tmp_dir != *$'\n'* && $target_tmp_dir != *$'\r'* ]] ||
  { echo "Invalid target temporary directory." >&2; exit 1; }
case "$target_tmp_dir/" in
  */../*|*/./*) echo "Dot path components are not allowed in the target temporary directory." >&2; exit 1 ;;
esac
mkdir -p -- "$target_tmp_dir" || { echo "Could not create target temporary directory $target_tmp_dir." >&2; exit 1; }
target_tmp_dir=$(realpath -e -- "$target_tmp_dir") || exit 1
[[ -d $target_tmp_dir && ! -L $target_tmp_dir ]] || exit 1
read -r dir_owner dir_mode < <(stat -c '%u %a' -- "$target_tmp_dir") || exit 1
[[ $dir_owner == "$UID" ]] || { echo "Target temporary directory is not owned by the SSH user: $target_tmp_dir." >&2; exit 1; }
(( (8#$dir_mode & 022) == 0 )) || { echo "Target temporary directory must not be group- or world-writable: $target_tmp_dir." >&2; exit 1; }
stage_file="$target_tmp_dir/$cache_key.export"
[[ ! -L $stage_file && ( ! -e $stage_file || -f $stage_file ) ]] || exit 1
stage_size=0
if [[ -f $stage_file ]]; then
  stage_size=$(stat -c '%s' -- "$stage_file") || exit 1
  if ((stage_size > expected_size)); then
    : > "$stage_file" || exit 1
    stage_size=0
  fi
fi
printf 'STAGE_FILE=%s\n' "$stage_file"
printf 'STAGE_SIZE=%s\n' "$stage_size"
head -n 1 | sudo -S -p "" -v || exit 1
printf 'READY\n'
IFS= read -r cmd || exit 1
exec bash -c "$cmd"
REMOTE
)
remote_payload=$(printf '%s' "$remote_script" | base64 -w 0)
remote="bash -c 'eval \"\$(printf %s $remote_payload | base64 -d)\"' _ $cache_key $archive_size $target_tmp_dir_payload"

log "Connecting to $host..."
coproc TRANSFER { exec ssh -T -o BatchMode=yes -o ConnectTimeout=10 "$host" "$remote"; }
ssh_pid=$TRANSFER_PID
exec {ssh_in}>&"${TRANSFER[1]}" {ssh_out}<&"${TRANSFER[0]}"
eval "exec ${TRANSFER[1]}>&- ${TRANSFER[0]}<&-"

connected=0
while IFS= read -r -t 15 line <&"$ssh_out"; do
  if [[ $line == CONNECTED ]]; then
    connected=1
    break
  fi
done
if ((connected == 0)); then
  stop_ssh
  fail "Could not establish an SSH session with $host."
fi

IFS= read -r stage_line <&"$ssh_out" || { stop_ssh; fail "Could not read the target staging path from $host."; }
stage_file=${stage_line#STAGE_FILE=}
[[ $stage_line == STAGE_FILE=* && $stage_file == /* && $stage_file == */"$cache_key".export &&
   $stage_file != *//* && $stage_file != *$'\t'* && $stage_file != *$'\r'* ]] ||
  { stop_ssh; fail "Invalid target staging path: $stage_line"; }
log "Target staging directory ready: ${stage_file%/*}."
IFS= read -r stage_line <&"$ssh_out" || { stop_ssh; fail "Could not read the target staging size from $host."; }
stage_size=${stage_line#STAGE_SIZE=}
[[ $stage_line == STAGE_SIZE=* && $stage_size =~ ^[0-9]+$ ]] ||
  { stop_ssh; fail "Invalid target staging size: $stage_line"; }
if ((stage_size > 0)); then
  log "Target staging file $stage_file holds $(human_bytes "$stage_size") of $(human_bytes "$archive_size"); rsync resumes from there."
else
  log "Target staging file $stage_file is empty; the transfer starts at the beginning."
fi

push_archive() {
  rsync --append-verify --protect-args --times --perms --chmod=F600 --human-readable \
    --info=progress2 --stats --timeout=120 \
    -e "ssh -T -o BatchMode=yes -o ConnectTimeout=10" \
    -- "$archive" "$host:$stage_file" >&2
}
remote_partial=1
run_logged "rsync transfer to $host" push_archive || fail "The rsync transfer to $host did not complete."
log "rsync transfer finished; the target holds $(human_bytes "$archive_size")."

log "Authenticating target sudo..."
IFS= read -r -s -p "Target sudo password for $host: " target_password </dev/tty
printf '\n' >/dev/tty
printf '%s\n' "$target_password" >&"$ssh_in"
unset target_password

ready=0
while IFS= read -r -t 60 line <&"$ssh_out"; do
  if [[ $line == READY ]]; then
    ready=1
    break
  fi
done
if ((ready == 0)); then
  stop_ssh
  fail "Target sudo authentication failed or timed out."
fi
log "Target sudo authenticated; asking $host to verify and import the archive..."

receiver_command="printf %s '$receiver' | base64 -d | sudo -n bash -s --"
for arg in "$target_instance" "$store_path" "$hash_contents" "$stage_file" "$archive_size" "$archive_sha"; do
  printf -v quoted_arg '%q' "$arg"
  receiver_command+=" $quoted_arg"
done

cat <&"$ssh_out" >&2 &
ssh_reader_pid=$!
exec {ssh_out}<&-
ssh_out=""
status=0
printf '%s\n' "$receiver_command" >&"$ssh_in" || status=1
exec {ssh_in}>&-
ssh_in=""
log "Waiting for the target checksum check, import, and GC-root registration; details arrive from $host."
if wait "$ssh_pid"; then
  ssh_status=0
else
  ssh_status=$?
fi
ssh_pid=""
if wait "$ssh_reader_pid"; then
  reader_status=0
else
  reader_status=$?
fi
ssh_reader_pid=""
((status == 0)) || echo "Could not send the import command to $host" >&2
((reader_status == 0)) || status=1
((ssh_status == 0)) || status=1
((status == 0)) || fail "The target import failed."
remote_partial=0
stage_file=""
rm -f -- "$archive"
archive=""
log "Bench transfer complete; the local export archive was removed."
\r'* && $target_tmp_dir != *
  fail "Invalid --target-tmp-dir value; it must not have a trailing slash or repeated separators."
case "$target_tmp_dir/" in
  */../*|*/./*) fail "Invalid --target-tmp-dir value; dot path components are not allowed." ;;
esac
[[ -r $config ]] || fail "Cannot read $config."

log "Reading the instance configuration from $config..."
source_paths=$(lookup_instance "$source_instance") ||
  fail "Instance $source_instance is not configured exactly once in $config."
mapfile -t source_fields <<< "$source_paths"
[[ ${#source_fields[@]} == 2 && -n ${source_fields[0]} && -n ${source_fields[1]} ]] ||
  fail "Instance $source_instance has an incomplete configuration."
source_bench=${source_fields[0]}
source_hash=${source_fields[1]}
for path in "$source_bench" "$source_hash"; do
  [[ $path == /* && $path != */ && $path != *$'\t'* && $path != *$'\n'* && $path != *$'\r'* ]] ||
    fail "Invalid path in the configuration of instance $source_instance: $path"
done
log "Source instance $source_instance uses $source_bench and $source_hash."

log "Target transfer directory requested: $target_tmp_dir."

log "Authenticating source sudo..."
sudo -v || fail "Source sudo authentication failed."
log "Resolving the source bench..."
store_path=$(sudo -n readlink -e -- "$source_bench") || store_path=""
[[ $store_path == /nix/store/* && $store_path != /nix/store/*/* && -d $store_path/apps/frappe ]] ||
  fail "Instance $source_instance does not point at a built bench."
log "Source bench resolves to $store_path."
log "Reading the source hash marker $source_hash..."
hash_contents=$(sudo -n cat -- "$source_hash" | base64 -w 0) || hash_contents=""
[[ -n $hash_contents ]] || fail "Cannot read the source hash marker $source_hash."

log "Collecting the Nix store closure of $store_path..."
closure=$(run_logged "Nix store closure query" nix-store --query --requisites "$store_path") || closure=""
[[ -n $closure ]] || fail "The source bench resolves to an empty store closure."
mapfile -t paths <<< "$closure"
log "Closure contains ${#paths[@]} store paths; measuring its size..."
closure_bytes=$(run_logged "closure size measurement" nix-store --query --size "${paths[@]}" |
  awk '{ total += $1 } END { printf "%.0f", total }') || closure_bytes=""
[[ $closure_bytes =~ ^[0-9]+$ && $closure_bytes -gt 0 ]] || fail "Could not measure the Nix store closure."
log "Closure size on disk: $(human_bytes "$closure_bytes")."

source_tmp_dir=${TMPDIR:-/tmp}
[[ -d $source_tmp_dir && -w $source_tmp_dir ]] ||
  fail "The local temporary directory $source_tmp_dir does not exist or is not writable."
read -r avail_kib < <(df -Pk -- "$source_tmp_dir" | awk 'NR == 2 { print $4 }')
[[ $avail_kib =~ ^[0-9]+$ ]] || fail "Could not determine the free space of $source_tmp_dir."
((avail_kib * 1024 >= closure_bytes)) ||
  fail "The local temporary directory needs $(human_bytes "$closure_bytes") free but has $(human_bytes $((avail_kib * 1024)))."

ssh_pid="" ssh_in="" ssh_out="" ssh_reader_pid="" archive="" stage_file="" remote_partial=0
stop_ssh() {
  if [[ -n $ssh_in ]]; then
    exec {ssh_in}>&- || :
    ssh_in=""
  fi
  if [[ -n $ssh_out ]]; then
    exec {ssh_out}<&- || :
    ssh_out=""
  fi
  if [[ -n $ssh_pid ]]; then
    kill "$ssh_pid" 2>/dev/null || :
    wait "$ssh_pid" 2>/dev/null || :
    ssh_pid=""
  fi
  if [[ -n $ssh_reader_pid ]]; then
    kill "$ssh_reader_pid" 2>/dev/null || :
    wait "$ssh_reader_pid" 2>/dev/null || :
    ssh_reader_pid=""
  fi
}
cleanup() {
  local exit_status=$?
  trap - EXIT
  if [[ -n $child_pid ]]; then
    kill -TERM -- "-$child_pid" "$child_pid" 2>/dev/null || :
    wait "$child_pid" 2>/dev/null || :
    child_pid=""
  fi
  stop_ssh
  if [[ -n $archive ]]; then
    rm -f -- "$archive" || exit_status=1
    archive=""
  fi
  if ((remote_partial)) && [[ -n $stage_file ]]; then
    log "The partial archive $stage_file was kept on $host; the next run resumes from it."
  fi
  exit "$exit_status"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

log "Creating the local export archive in $source_tmp_dir..."
archive=$(mktemp -- "$source_tmp_dir/my-frappe-helper.XXXXXX") || fail "Could not create the local export archive in $source_tmp_dir."
export_archive() {
  nix-store --export "${paths[@]}" > "$archive"
}
run_growing_file "Nix export" "$archive" "$closure_bytes" export_archive || fail "Could not create the export archive."
archive_size=$(stat -c '%s' -- "$archive") || fail "Could not read the export archive size."
[[ $archive_size =~ ^[0-9]+$ && $archive_size -gt 0 ]] || fail "The export archive is empty."
log "Export archive ready: $(human_bytes "$archive_size")."

log "Computing the SHA-256 checksum of the export archive..."
checksum_archive() {
  sha256sum < "$archive"
}
archive_sha=$(run_reading_stdin "checksum computation" "$archive_size" checksum_archive | cut -d ' ' -f 1) ||
  fail "Could not compute the export archive checksum."
[[ $archive_sha =~ ^[a-f0-9]{64}$ ]] || fail "Invalid export archive checksum."
log "Export archive checksum: $archive_sha."

cache_key=$(printf '%s\n%s\n%s\n' "$host" "$target_instance" "$store_path" | sha256sum | cut -d ' ' -f 1)
target_tmp_dir_payload=$(printf '%s' "$target_tmp_dir" | base64 -w 0)
receiver=$(base64 -w 0 < "$(command -v my-frappe-helper-receive-bench)")
remote_script=$(cat <<'REMOTE'
set -euo pipefail
umask 077
cache_key=$1 expected_size=$2 target_tmp_dir_input=$3
[[ $cache_key =~ ^[[:xdigit:]]{64}$ && $expected_size =~ ^[0-9]+$ ]] || exit 1
printf 'CONNECTED\n'
case "$target_tmp_dir_input" in
  "~") target_tmp_dir=$HOME ;;
  "~/"*)
    [[ $HOME == /* ]] || { echo "Target HOME is not an absolute path." >&2; exit 1; }
    target_tmp_dir="$HOME/$(printf '%s' "$target_tmp_dir_input" | cut -c 3-)"
    ;;
  /*) target_tmp_dir=$target_tmp_dir_input ;;
  *) echo "Target temporary directory must be absolute or start with ~/." >&2; exit 1 ;;
esac
[[ $target_tmp_dir != "/" && $target_tmp_dir != *//* && $target_tmp_dir != *$'\n'* && $target_tmp_dir != *$'\r'* ]] ||
  { echo "Invalid target temporary directory." >&2; exit 1; }
case "$target_tmp_dir/" in
  */../*|*/./*) echo "Dot path components are not allowed in the target temporary directory." >&2; exit 1 ;;
esac
mkdir -p -- "$target_tmp_dir" || { echo "Could not create target temporary directory $target_tmp_dir." >&2; exit 1; }
target_tmp_dir=$(realpath -e -- "$target_tmp_dir") || exit 1
[[ -d $target_tmp_dir && ! -L $target_tmp_dir ]] || exit 1
read -r dir_owner dir_mode < <(stat -c '%u %a' -- "$target_tmp_dir") || exit 1
[[ $dir_owner == "$UID" ]] || { echo "Target temporary directory is not owned by the SSH user: $target_tmp_dir." >&2; exit 1; }
(( (8#$dir_mode & 022) == 0 )) || { echo "Target temporary directory must not be group- or world-writable: $target_tmp_dir." >&2; exit 1; }
stage_file="$target_tmp_dir/$cache_key.export"
[[ ! -L $stage_file && ( ! -e $stage_file || -f $stage_file ) ]] || exit 1
stage_size=0
if [[ -f $stage_file ]]; then
  stage_size=$(stat -c '%s' -- "$stage_file") || exit 1
  if ((stage_size > expected_size)); then
    : > "$stage_file" || exit 1
    stage_size=0
  fi
fi
printf 'STAGE_FILE=%s\n' "$stage_file"
printf 'STAGE_SIZE=%s\n' "$stage_size"
head -n 1 | sudo -S -p "" -v || exit 1
printf 'READY\n'
IFS= read -r cmd || exit 1
exec bash -c "$cmd"
REMOTE
)
remote_payload=$(printf '%s' "$remote_script" | base64 -w 0)
remote="bash -c 'eval \"\$(printf %s $remote_payload | base64 -d)\"' _ $cache_key $archive_size $target_tmp_dir_payload"

log "Connecting to $host..."
coproc TRANSFER { exec ssh -T -o BatchMode=yes -o ConnectTimeout=10 "$host" "$remote"; }
ssh_pid=$TRANSFER_PID
exec {ssh_in}>&"${TRANSFER[1]}" {ssh_out}<&"${TRANSFER[0]}"
eval "exec ${TRANSFER[1]}>&- ${TRANSFER[0]}<&-"

connected=0
while IFS= read -r -t 15 line <&"$ssh_out"; do
  if [[ $line == CONNECTED ]]; then
    connected=1
    break
  fi
done
if ((connected == 0)); then
  stop_ssh
  fail "Could not establish an SSH session with $host."
fi

IFS= read -r stage_line <&"$ssh_out" || { stop_ssh; fail "Could not read the target staging path from $host."; }
stage_file=${stage_line#STAGE_FILE=}
[[ $stage_line == STAGE_FILE=* && $stage_file == /* && $stage_file == */"$cache_key".export &&
   $stage_file != *//* && $stage_file != *$'\t'* && $stage_file != *$'\r'* ]] ||
  { stop_ssh; fail "Invalid target staging path: $stage_line"; }
log "Target staging directory ready: ${stage_file%/*}."
IFS= read -r stage_line <&"$ssh_out" || { stop_ssh; fail "Could not read the target staging size from $host."; }
stage_size=${stage_line#STAGE_SIZE=}
[[ $stage_line == STAGE_SIZE=* && $stage_size =~ ^[0-9]+$ ]] ||
  { stop_ssh; fail "Invalid target staging size: $stage_line"; }
if ((stage_size > 0)); then
  log "Target staging file $stage_file holds $(human_bytes "$stage_size") of $(human_bytes "$archive_size"); rsync resumes from there."
else
  log "Target staging file $stage_file is empty; the transfer starts at the beginning."
fi

push_archive() {
  rsync --append-verify --protect-args --times --perms --chmod=F600 --human-readable \
    --info=progress2 --stats --timeout=120 \
    -e "ssh -T -o BatchMode=yes -o ConnectTimeout=10" \
    -- "$archive" "$host:$stage_file" >&2
}
remote_partial=1
run_logged "rsync transfer to $host" push_archive || fail "The rsync transfer to $host did not complete."
log "rsync transfer finished; the target holds $(human_bytes "$archive_size")."

log "Authenticating target sudo..."
IFS= read -r -s -p "Target sudo password for $host: " target_password </dev/tty
printf '\n' >/dev/tty
printf '%s\n' "$target_password" >&"$ssh_in"
unset target_password

ready=0
while IFS= read -r -t 60 line <&"$ssh_out"; do
  if [[ $line == READY ]]; then
    ready=1
    break
  fi
done
if ((ready == 0)); then
  stop_ssh
  fail "Target sudo authentication failed or timed out."
fi
log "Target sudo authenticated; asking $host to verify and import the archive..."

receiver_command="printf %s '$receiver' | base64 -d | sudo -n bash -s --"
for arg in "$target_instance" "$store_path" "$hash_contents" "$stage_file" "$archive_size" "$archive_sha"; do
  printf -v quoted_arg '%q' "$arg"
  receiver_command+=" $quoted_arg"
done

cat <&"$ssh_out" >&2 &
ssh_reader_pid=$!
exec {ssh_out}<&-
ssh_out=""
status=0
printf '%s\n' "$receiver_command" >&"$ssh_in" || status=1
exec {ssh_in}>&-
ssh_in=""
log "Waiting for the target checksum check, import, and GC-root registration; details arrive from $host."
if wait "$ssh_pid"; then
  ssh_status=0
else
  ssh_status=$?
fi
ssh_pid=""
if wait "$ssh_reader_pid"; then
  reader_status=0
else
  reader_status=$?
fi
ssh_reader_pid=""
((status == 0)) || echo "Could not send the import command to $host" >&2
((reader_status == 0)) || status=1
((ssh_status == 0)) || status=1
((status == 0)) || fail "The target import failed."
remote_partial=0
stage_file=""
rm -f -- "$archive"
archive=""
log "Bench transfer complete; the local export archive was removed."
\t'* && $target_tmp_dir != *//* ]] ||
  fail "Invalid --target-tmp-dir value; it must not have a trailing slash or repeated separators."
case "$target_tmp_dir/" in
  */../*|*/./*) fail "Invalid --target-tmp-dir value; dot path components are not allowed." ;;
esac
[[ -r $config ]] || fail "Cannot read $config."

log "Reading the instance configuration from $config..."
source_paths=$(lookup_instance "$source_instance") ||
  fail "Instance $source_instance is not configured exactly once in $config."
mapfile -t source_fields <<< "$source_paths"
[[ ${#source_fields[@]} == 2 && -n ${source_fields[0]} && -n ${source_fields[1]} ]] ||
  fail "Instance $source_instance has an incomplete configuration."
source_bench=${source_fields[0]}
source_hash=${source_fields[1]}
for path in "$source_bench" "$source_hash"; do
  [[ $path == /* && $path != */ && $path != *$'\t'* && $path != *$'\n'* && $path != *$'\r'* ]] ||
    fail "Invalid path in the configuration of instance $source_instance: $path"
done
log "Source instance $source_instance uses $source_bench and $source_hash."

log "Target transfer directory requested: $target_tmp_dir."

log "Authenticating source sudo..."
sudo -v || fail "Source sudo authentication failed."
log "Resolving the source bench..."
store_path=$(sudo -n readlink -e -- "$source_bench") || store_path=""
[[ $store_path == /nix/store/* && $store_path != /nix/store/*/* && -d $store_path/apps/frappe ]] ||
  fail "Instance $source_instance does not point at a built bench."
log "Source bench resolves to $store_path."
log "Reading the source hash marker $source_hash..."
hash_contents=$(sudo -n cat -- "$source_hash" | base64 -w 0) || hash_contents=""
[[ -n $hash_contents ]] || fail "Cannot read the source hash marker $source_hash."

log "Collecting the Nix store closure of $store_path..."
closure=$(run_logged "Nix store closure query" nix-store --query --requisites "$store_path") || closure=""
[[ -n $closure ]] || fail "The source bench resolves to an empty store closure."
mapfile -t paths <<< "$closure"
log "Closure contains ${#paths[@]} store paths; measuring its size..."
closure_bytes=$(run_logged "closure size measurement" nix-store --query --size "${paths[@]}" |
  awk '{ total += $1 } END { printf "%.0f", total }') || closure_bytes=""
[[ $closure_bytes =~ ^[0-9]+$ && $closure_bytes -gt 0 ]] || fail "Could not measure the Nix store closure."
log "Closure size on disk: $(human_bytes "$closure_bytes")."

source_tmp_dir=${TMPDIR:-/tmp}
[[ -d $source_tmp_dir && -w $source_tmp_dir ]] ||
  fail "The local temporary directory $source_tmp_dir does not exist or is not writable."
read -r avail_kib < <(df -Pk -- "$source_tmp_dir" | awk 'NR == 2 { print $4 }')
[[ $avail_kib =~ ^[0-9]+$ ]] || fail "Could not determine the free space of $source_tmp_dir."
((avail_kib * 1024 >= closure_bytes)) ||
  fail "The local temporary directory needs $(human_bytes "$closure_bytes") free but has $(human_bytes $((avail_kib * 1024)))."

ssh_pid="" ssh_in="" ssh_out="" ssh_reader_pid="" archive="" stage_file="" remote_partial=0
stop_ssh() {
  if [[ -n $ssh_in ]]; then
    exec {ssh_in}>&- || :
    ssh_in=""
  fi
  if [[ -n $ssh_out ]]; then
    exec {ssh_out}<&- || :
    ssh_out=""
  fi
  if [[ -n $ssh_pid ]]; then
    kill "$ssh_pid" 2>/dev/null || :
    wait "$ssh_pid" 2>/dev/null || :
    ssh_pid=""
  fi
  if [[ -n $ssh_reader_pid ]]; then
    kill "$ssh_reader_pid" 2>/dev/null || :
    wait "$ssh_reader_pid" 2>/dev/null || :
    ssh_reader_pid=""
  fi
}
cleanup() {
  local exit_status=$?
  trap - EXIT
  if [[ -n $child_pid ]]; then
    kill -TERM -- "-$child_pid" "$child_pid" 2>/dev/null || :
    wait "$child_pid" 2>/dev/null || :
    child_pid=""
  fi
  stop_ssh
  if [[ -n $archive ]]; then
    rm -f -- "$archive" || exit_status=1
    archive=""
  fi
  if ((remote_partial)) && [[ -n $stage_file ]]; then
    log "The partial archive $stage_file was kept on $host; the next run resumes from it."
  fi
  exit "$exit_status"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

log "Creating the local export archive in $source_tmp_dir..."
archive=$(mktemp -- "$source_tmp_dir/my-frappe-helper.XXXXXX") || fail "Could not create the local export archive in $source_tmp_dir."
export_archive() {
  nix-store --export "${paths[@]}" > "$archive"
}
run_growing_file "Nix export" "$archive" "$closure_bytes" export_archive || fail "Could not create the export archive."
archive_size=$(stat -c '%s' -- "$archive") || fail "Could not read the export archive size."
[[ $archive_size =~ ^[0-9]+$ && $archive_size -gt 0 ]] || fail "The export archive is empty."
log "Export archive ready: $(human_bytes "$archive_size")."

log "Computing the SHA-256 checksum of the export archive..."
checksum_archive() {
  sha256sum < "$archive"
}
archive_sha=$(run_reading_stdin "checksum computation" "$archive_size" checksum_archive | cut -d ' ' -f 1) ||
  fail "Could not compute the export archive checksum."
[[ $archive_sha =~ ^[a-f0-9]{64}$ ]] || fail "Invalid export archive checksum."
log "Export archive checksum: $archive_sha."

cache_key=$(printf '%s\n%s\n%s\n' "$host" "$target_instance" "$store_path" | sha256sum | cut -d ' ' -f 1)
target_tmp_dir_payload=$(printf '%s' "$target_tmp_dir" | base64 -w 0)
receiver=$(base64 -w 0 < "$(command -v my-frappe-helper-receive-bench)")
remote_script=$(cat <<'REMOTE'
set -euo pipefail
umask 077
cache_key=$1 expected_size=$2 target_tmp_dir_input=$3
[[ $cache_key =~ ^[[:xdigit:]]{64}$ && $expected_size =~ ^[0-9]+$ ]] || exit 1
printf 'CONNECTED\n'
case "$target_tmp_dir_input" in
  "~") target_tmp_dir=$HOME ;;
  "~/"*)
    [[ $HOME == /* ]] || { echo "Target HOME is not an absolute path." >&2; exit 1; }
    target_tmp_dir="$HOME/$(printf '%s' "$target_tmp_dir_input" | cut -c 3-)"
    ;;
  /*) target_tmp_dir=$target_tmp_dir_input ;;
  *) echo "Target temporary directory must be absolute or start with ~/." >&2; exit 1 ;;
esac
[[ $target_tmp_dir != "/" && $target_tmp_dir != *//* && $target_tmp_dir != *$'\n'* && $target_tmp_dir != *$'\r'* ]] ||
  { echo "Invalid target temporary directory." >&2; exit 1; }
case "$target_tmp_dir/" in
  */../*|*/./*) echo "Dot path components are not allowed in the target temporary directory." >&2; exit 1 ;;
esac
mkdir -p -- "$target_tmp_dir" || { echo "Could not create target temporary directory $target_tmp_dir." >&2; exit 1; }
target_tmp_dir=$(realpath -e -- "$target_tmp_dir") || exit 1
[[ -d $target_tmp_dir && ! -L $target_tmp_dir ]] || exit 1
read -r dir_owner dir_mode < <(stat -c '%u %a' -- "$target_tmp_dir") || exit 1
[[ $dir_owner == "$UID" ]] || { echo "Target temporary directory is not owned by the SSH user: $target_tmp_dir." >&2; exit 1; }
(( (8#$dir_mode & 022) == 0 )) || { echo "Target temporary directory must not be group- or world-writable: $target_tmp_dir." >&2; exit 1; }
stage_file="$target_tmp_dir/$cache_key.export"
[[ ! -L $stage_file && ( ! -e $stage_file || -f $stage_file ) ]] || exit 1
stage_size=0
if [[ -f $stage_file ]]; then
  stage_size=$(stat -c '%s' -- "$stage_file") || exit 1
  if ((stage_size > expected_size)); then
    : > "$stage_file" || exit 1
    stage_size=0
  fi
fi
printf 'STAGE_FILE=%s\n' "$stage_file"
printf 'STAGE_SIZE=%s\n' "$stage_size"
head -n 1 | sudo -S -p "" -v || exit 1
printf 'READY\n'
IFS= read -r cmd || exit 1
exec bash -c "$cmd"
REMOTE
)
remote_payload=$(printf '%s' "$remote_script" | base64 -w 0)
remote="bash -c 'eval \"\$(printf %s $remote_payload | base64 -d)\"' _ $cache_key $archive_size $target_tmp_dir_payload"

log "Connecting to $host..."
coproc TRANSFER { exec ssh -T -o BatchMode=yes -o ConnectTimeout=10 "$host" "$remote"; }
ssh_pid=$TRANSFER_PID
exec {ssh_in}>&"${TRANSFER[1]}" {ssh_out}<&"${TRANSFER[0]}"
eval "exec ${TRANSFER[1]}>&- ${TRANSFER[0]}<&-"

connected=0
while IFS= read -r -t 15 line <&"$ssh_out"; do
  if [[ $line == CONNECTED ]]; then
    connected=1
    break
  fi
done
if ((connected == 0)); then
  stop_ssh
  fail "Could not establish an SSH session with $host."
fi

IFS= read -r stage_line <&"$ssh_out" || { stop_ssh; fail "Could not read the target staging path from $host."; }
stage_file=${stage_line#STAGE_FILE=}
[[ $stage_line == STAGE_FILE=* && $stage_file == /* && $stage_file == */"$cache_key".export &&
   $stage_file != *//* && $stage_file != *$'\t'* && $stage_file != *$'\r'* ]] ||
  { stop_ssh; fail "Invalid target staging path: $stage_line"; }
log "Target staging directory ready: ${stage_file%/*}."
IFS= read -r stage_line <&"$ssh_out" || { stop_ssh; fail "Could not read the target staging size from $host."; }
stage_size=${stage_line#STAGE_SIZE=}
[[ $stage_line == STAGE_SIZE=* && $stage_size =~ ^[0-9]+$ ]] ||
  { stop_ssh; fail "Invalid target staging size: $stage_line"; }
if ((stage_size > 0)); then
  log "Target staging file $stage_file holds $(human_bytes "$stage_size") of $(human_bytes "$archive_size"); rsync resumes from there."
else
  log "Target staging file $stage_file is empty; the transfer starts at the beginning."
fi

push_archive() {
  rsync --append-verify --protect-args --times --perms --chmod=F600 --human-readable \
    --info=progress2 --stats --timeout=120 \
    -e "ssh -T -o BatchMode=yes -o ConnectTimeout=10" \
    -- "$archive" "$host:$stage_file" >&2
}
remote_partial=1
run_logged "rsync transfer to $host" push_archive || fail "The rsync transfer to $host did not complete."
log "rsync transfer finished; the target holds $(human_bytes "$archive_size")."

log "Authenticating target sudo..."
IFS= read -r -s -p "Target sudo password for $host: " target_password </dev/tty
printf '\n' >/dev/tty
printf '%s\n' "$target_password" >&"$ssh_in"
unset target_password

ready=0
while IFS= read -r -t 60 line <&"$ssh_out"; do
  if [[ $line == READY ]]; then
    ready=1
    break
  fi
done
if ((ready == 0)); then
  stop_ssh
  fail "Target sudo authentication failed or timed out."
fi
log "Target sudo authenticated; asking $host to verify and import the archive..."

receiver_command="printf %s '$receiver' | base64 -d | sudo -n bash -s --"
for arg in "$target_instance" "$store_path" "$hash_contents" "$stage_file" "$archive_size" "$archive_sha"; do
  printf -v quoted_arg '%q' "$arg"
  receiver_command+=" $quoted_arg"
done

cat <&"$ssh_out" >&2 &
ssh_reader_pid=$!
exec {ssh_out}<&-
ssh_out=""
status=0
printf '%s\n' "$receiver_command" >&"$ssh_in" || status=1
exec {ssh_in}>&-
ssh_in=""
log "Waiting for the target checksum check, import, and GC-root registration; details arrive from $host."
if wait "$ssh_pid"; then
  ssh_status=0
else
  ssh_status=$?
fi
ssh_pid=""
if wait "$ssh_reader_pid"; then
  reader_status=0
else
  reader_status=$?
fi
ssh_reader_pid=""
((status == 0)) || echo "Could not send the import command to $host" >&2
((reader_status == 0)) || status=1
((ssh_status == 0)) || status=1
((status == 0)) || fail "The target import failed."
remote_partial=0
stage_file=""
rm -f -- "$archive"
archive=""
log "Bench transfer complete; the local export archive was removed."
\r'* && $target_tmp_dir != *
  { echo "Invalid target temporary directory." >&2; exit 1; }
case "$target_tmp_dir/" in
  */../*|*/./*) echo "Dot path components are not allowed in the target temporary directory." >&2; exit 1 ;;
esac
mkdir -p -- "$target_tmp_dir" || { echo "Could not create target temporary directory $target_tmp_dir." >&2; exit 1; }
target_tmp_dir=$(realpath -e -- "$target_tmp_dir") || exit 1
[[ -d $target_tmp_dir && ! -L $target_tmp_dir ]] || exit 1
read -r dir_owner dir_mode < <(stat -c '%u %a' -- "$target_tmp_dir") || exit 1
[[ $dir_owner == "$UID" ]] || { echo "Target temporary directory is not owned by the SSH user: $target_tmp_dir." >&2; exit 1; }
(( (8#$dir_mode & 022) == 0 )) || { echo "Target temporary directory must not be group- or world-writable: $target_tmp_dir." >&2; exit 1; }
stage_file="$target_tmp_dir/$cache_key.export"
[[ ! -L $stage_file && ( ! -e $stage_file || -f $stage_file ) ]] || exit 1
stage_size=0
if [[ -f $stage_file ]]; then
  stage_size=$(stat -c '%s' -- "$stage_file") || exit 1
  if ((stage_size > expected_size)); then
    : > "$stage_file" || exit 1
    stage_size=0
  fi
fi
printf 'STAGE_FILE=%s\n' "$stage_file"
printf 'STAGE_SIZE=%s\n' "$stage_size"
head -n 1 | sudo -S -p "" -v || exit 1
printf 'READY\n'
IFS= read -r cmd || exit 1
exec bash -c "$cmd"
REMOTE
)
remote_payload=$(printf '%s' "$remote_script" | base64 -w 0)
remote="bash -c 'eval \"\$(printf %s $remote_payload | base64 -d)\"' _ $cache_key $archive_size $target_tmp_dir_payload"

log "Connecting to $host..."
coproc TRANSFER { exec ssh -T -o BatchMode=yes -o ConnectTimeout=10 "$host" "$remote"; }
ssh_pid=$TRANSFER_PID
exec {ssh_in}>&"${TRANSFER[1]}" {ssh_out}<&"${TRANSFER[0]}"
eval "exec ${TRANSFER[1]}>&- ${TRANSFER[0]}<&-"

connected=0
while IFS= read -r -t 15 line <&"$ssh_out"; do
  if [[ $line == CONNECTED ]]; then
    connected=1
    break
  fi
done
if ((connected == 0)); then
  stop_ssh
  fail "Could not establish an SSH session with $host."
fi

IFS= read -r stage_line <&"$ssh_out" || { stop_ssh; fail "Could not read the target staging path from $host."; }
stage_file=${stage_line#STAGE_FILE=}
[[ $stage_line == STAGE_FILE=* && $stage_file == /* && $stage_file == */"$cache_key".export &&
   $stage_file != *//* && $stage_file != *$'\t'* && $stage_file != *$'\r'* ]] ||
  { stop_ssh; fail "Invalid target staging path: $stage_line"; }
log "Target staging directory ready: ${stage_file%/*}."
IFS= read -r stage_line <&"$ssh_out" || { stop_ssh; fail "Could not read the target staging size from $host."; }
stage_size=${stage_line#STAGE_SIZE=}
[[ $stage_line == STAGE_SIZE=* && $stage_size =~ ^[0-9]+$ ]] ||
  { stop_ssh; fail "Invalid target staging size: $stage_line"; }
if ((stage_size > 0)); then
  log "Target staging file $stage_file holds $(human_bytes "$stage_size") of $(human_bytes "$archive_size"); rsync resumes from there."
else
  log "Target staging file $stage_file is empty; the transfer starts at the beginning."
fi

push_archive() {
  rsync --append-verify --protect-args --times --perms --chmod=F600 --human-readable \
    --info=progress2 --stats --timeout=120 \
    -e "ssh -T -o BatchMode=yes -o ConnectTimeout=10" \
    -- "$archive" "$host:$stage_file" >&2
}
remote_partial=1
run_logged "rsync transfer to $host" push_archive || fail "The rsync transfer to $host did not complete."
log "rsync transfer finished; the target holds $(human_bytes "$archive_size")."

log "Authenticating target sudo..."
IFS= read -r -s -p "Target sudo password for $host: " target_password </dev/tty
printf '\n' >/dev/tty
printf '%s\n' "$target_password" >&"$ssh_in"
unset target_password

ready=0
while IFS= read -r -t 60 line <&"$ssh_out"; do
  if [[ $line == READY ]]; then
    ready=1
    break
  fi
done
if ((ready == 0)); then
  stop_ssh
  fail "Target sudo authentication failed or timed out."
fi
log "Target sudo authenticated; asking $host to verify and import the archive..."

receiver_command="printf %s '$receiver' | base64 -d | sudo -n bash -s --"
for arg in "$target_instance" "$store_path" "$hash_contents" "$stage_file" "$archive_size" "$archive_sha"; do
  printf -v quoted_arg '%q' "$arg"
  receiver_command+=" $quoted_arg"
done

cat <&"$ssh_out" >&2 &
ssh_reader_pid=$!
exec {ssh_out}<&-
ssh_out=""
status=0
printf '%s\n' "$receiver_command" >&"$ssh_in" || status=1
exec {ssh_in}>&-
ssh_in=""
log "Waiting for the target checksum check, import, and GC-root registration; details arrive from $host."
if wait "$ssh_pid"; then
  ssh_status=0
else
  ssh_status=$?
fi
ssh_pid=""
if wait "$ssh_reader_pid"; then
  reader_status=0
else
  reader_status=$?
fi
ssh_reader_pid=""
((status == 0)) || echo "Could not send the import command to $host" >&2
((reader_status == 0)) || status=1
((ssh_status == 0)) || status=1
((status == 0)) || fail "The target import failed."
remote_partial=0
stage_file=""
rm -f -- "$archive"
archive=""
log "Bench transfer complete; the local export archive was removed."
\n'* && $target_tmp_dir != *
  fail "Invalid --target-tmp-dir value; it must not have a trailing slash or repeated separators."
case "$target_tmp_dir/" in
  */../*|*/./*) fail "Invalid --target-tmp-dir value; dot path components are not allowed." ;;
esac
[[ -r $config ]] || fail "Cannot read $config."

log "Reading the instance configuration from $config..."
source_paths=$(lookup_instance "$source_instance") ||
  fail "Instance $source_instance is not configured exactly once in $config."
mapfile -t source_fields <<< "$source_paths"
[[ ${#source_fields[@]} == 2 && -n ${source_fields[0]} && -n ${source_fields[1]} ]] ||
  fail "Instance $source_instance has an incomplete configuration."
source_bench=${source_fields[0]}
source_hash=${source_fields[1]}
for path in "$source_bench" "$source_hash"; do
  [[ $path == /* && $path != */ && $path != *$'\t'* && $path != *$'\n'* && $path != *$'\r'* ]] ||
    fail "Invalid path in the configuration of instance $source_instance: $path"
done
log "Source instance $source_instance uses $source_bench and $source_hash."

log "Target transfer directory requested: $target_tmp_dir."

log "Authenticating source sudo..."
sudo -v || fail "Source sudo authentication failed."
log "Resolving the source bench..."
store_path=$(sudo -n readlink -e -- "$source_bench") || store_path=""
[[ $store_path == /nix/store/* && $store_path != /nix/store/*/* && -d $store_path/apps/frappe ]] ||
  fail "Instance $source_instance does not point at a built bench."
log "Source bench resolves to $store_path."
log "Reading the source hash marker $source_hash..."
hash_contents=$(sudo -n cat -- "$source_hash" | base64 -w 0) || hash_contents=""
[[ -n $hash_contents ]] || fail "Cannot read the source hash marker $source_hash."

log "Collecting the Nix store closure of $store_path..."
closure=$(run_logged "Nix store closure query" nix-store --query --requisites "$store_path") || closure=""
[[ -n $closure ]] || fail "The source bench resolves to an empty store closure."
mapfile -t paths <<< "$closure"
log "Closure contains ${#paths[@]} store paths; measuring its size..."
closure_bytes=$(run_logged "closure size measurement" nix-store --query --size "${paths[@]}" |
  awk '{ total += $1 } END { printf "%.0f", total }') || closure_bytes=""
[[ $closure_bytes =~ ^[0-9]+$ && $closure_bytes -gt 0 ]] || fail "Could not measure the Nix store closure."
log "Closure size on disk: $(human_bytes "$closure_bytes")."

source_tmp_dir=${TMPDIR:-/tmp}
[[ -d $source_tmp_dir && -w $source_tmp_dir ]] ||
  fail "The local temporary directory $source_tmp_dir does not exist or is not writable."
read -r avail_kib < <(df -Pk -- "$source_tmp_dir" | awk 'NR == 2 { print $4 }')
[[ $avail_kib =~ ^[0-9]+$ ]] || fail "Could not determine the free space of $source_tmp_dir."
((avail_kib * 1024 >= closure_bytes)) ||
  fail "The local temporary directory needs $(human_bytes "$closure_bytes") free but has $(human_bytes $((avail_kib * 1024)))."

ssh_pid="" ssh_in="" ssh_out="" ssh_reader_pid="" archive="" stage_file="" remote_partial=0
stop_ssh() {
  if [[ -n $ssh_in ]]; then
    exec {ssh_in}>&- || :
    ssh_in=""
  fi
  if [[ -n $ssh_out ]]; then
    exec {ssh_out}<&- || :
    ssh_out=""
  fi
  if [[ -n $ssh_pid ]]; then
    kill "$ssh_pid" 2>/dev/null || :
    wait "$ssh_pid" 2>/dev/null || :
    ssh_pid=""
  fi
  if [[ -n $ssh_reader_pid ]]; then
    kill "$ssh_reader_pid" 2>/dev/null || :
    wait "$ssh_reader_pid" 2>/dev/null || :
    ssh_reader_pid=""
  fi
}
cleanup() {
  local exit_status=$?
  trap - EXIT
  if [[ -n $child_pid ]]; then
    kill -TERM -- "-$child_pid" "$child_pid" 2>/dev/null || :
    wait "$child_pid" 2>/dev/null || :
    child_pid=""
  fi
  stop_ssh
  if [[ -n $archive ]]; then
    rm -f -- "$archive" || exit_status=1
    archive=""
  fi
  if ((remote_partial)) && [[ -n $stage_file ]]; then
    log "The partial archive $stage_file was kept on $host; the next run resumes from it."
  fi
  exit "$exit_status"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

log "Creating the local export archive in $source_tmp_dir..."
archive=$(mktemp -- "$source_tmp_dir/my-frappe-helper.XXXXXX") || fail "Could not create the local export archive in $source_tmp_dir."
export_archive() {
  nix-store --export "${paths[@]}" > "$archive"
}
run_growing_file "Nix export" "$archive" "$closure_bytes" export_archive || fail "Could not create the export archive."
archive_size=$(stat -c '%s' -- "$archive") || fail "Could not read the export archive size."
[[ $archive_size =~ ^[0-9]+$ && $archive_size -gt 0 ]] || fail "The export archive is empty."
log "Export archive ready: $(human_bytes "$archive_size")."

log "Computing the SHA-256 checksum of the export archive..."
checksum_archive() {
  sha256sum < "$archive"
}
archive_sha=$(run_reading_stdin "checksum computation" "$archive_size" checksum_archive | cut -d ' ' -f 1) ||
  fail "Could not compute the export archive checksum."
[[ $archive_sha =~ ^[a-f0-9]{64}$ ]] || fail "Invalid export archive checksum."
log "Export archive checksum: $archive_sha."

cache_key=$(printf '%s\n%s\n%s\n' "$host" "$target_instance" "$store_path" | sha256sum | cut -d ' ' -f 1)
target_tmp_dir_payload=$(printf '%s' "$target_tmp_dir" | base64 -w 0)
receiver=$(base64 -w 0 < "$(command -v my-frappe-helper-receive-bench)")
remote_script=$(cat <<'REMOTE'
set -euo pipefail
umask 077
cache_key=$1 expected_size=$2 target_tmp_dir_input=$3
[[ $cache_key =~ ^[[:xdigit:]]{64}$ && $expected_size =~ ^[0-9]+$ ]] || exit 1
printf 'CONNECTED\n'
case "$target_tmp_dir_input" in
  "~") target_tmp_dir=$HOME ;;
  "~/"*)
    [[ $HOME == /* ]] || { echo "Target HOME is not an absolute path." >&2; exit 1; }
    target_tmp_dir="$HOME/$(printf '%s' "$target_tmp_dir_input" | cut -c 3-)"
    ;;
  /*) target_tmp_dir=$target_tmp_dir_input ;;
  *) echo "Target temporary directory must be absolute or start with ~/." >&2; exit 1 ;;
esac
[[ $target_tmp_dir != "/" && $target_tmp_dir != *//* && $target_tmp_dir != *$'\n'* && $target_tmp_dir != *$'\r'* ]] ||
  { echo "Invalid target temporary directory." >&2; exit 1; }
case "$target_tmp_dir/" in
  */../*|*/./*) echo "Dot path components are not allowed in the target temporary directory." >&2; exit 1 ;;
esac
mkdir -p -- "$target_tmp_dir" || { echo "Could not create target temporary directory $target_tmp_dir." >&2; exit 1; }
target_tmp_dir=$(realpath -e -- "$target_tmp_dir") || exit 1
[[ -d $target_tmp_dir && ! -L $target_tmp_dir ]] || exit 1
read -r dir_owner dir_mode < <(stat -c '%u %a' -- "$target_tmp_dir") || exit 1
[[ $dir_owner == "$UID" ]] || { echo "Target temporary directory is not owned by the SSH user: $target_tmp_dir." >&2; exit 1; }
(( (8#$dir_mode & 022) == 0 )) || { echo "Target temporary directory must not be group- or world-writable: $target_tmp_dir." >&2; exit 1; }
stage_file="$target_tmp_dir/$cache_key.export"
[[ ! -L $stage_file && ( ! -e $stage_file || -f $stage_file ) ]] || exit 1
stage_size=0
if [[ -f $stage_file ]]; then
  stage_size=$(stat -c '%s' -- "$stage_file") || exit 1
  if ((stage_size > expected_size)); then
    : > "$stage_file" || exit 1
    stage_size=0
  fi
fi
printf 'STAGE_FILE=%s\n' "$stage_file"
printf 'STAGE_SIZE=%s\n' "$stage_size"
head -n 1 | sudo -S -p "" -v || exit 1
printf 'READY\n'
IFS= read -r cmd || exit 1
exec bash -c "$cmd"
REMOTE
)
remote_payload=$(printf '%s' "$remote_script" | base64 -w 0)
remote="bash -c 'eval \"\$(printf %s $remote_payload | base64 -d)\"' _ $cache_key $archive_size $target_tmp_dir_payload"

log "Connecting to $host..."
coproc TRANSFER { exec ssh -T -o BatchMode=yes -o ConnectTimeout=10 "$host" "$remote"; }
ssh_pid=$TRANSFER_PID
exec {ssh_in}>&"${TRANSFER[1]}" {ssh_out}<&"${TRANSFER[0]}"
eval "exec ${TRANSFER[1]}>&- ${TRANSFER[0]}<&-"

connected=0
while IFS= read -r -t 15 line <&"$ssh_out"; do
  if [[ $line == CONNECTED ]]; then
    connected=1
    break
  fi
done
if ((connected == 0)); then
  stop_ssh
  fail "Could not establish an SSH session with $host."
fi

IFS= read -r stage_line <&"$ssh_out" || { stop_ssh; fail "Could not read the target staging path from $host."; }
stage_file=${stage_line#STAGE_FILE=}
[[ $stage_line == STAGE_FILE=* && $stage_file == /* && $stage_file == */"$cache_key".export &&
   $stage_file != *//* && $stage_file != *$'\t'* && $stage_file != *$'\r'* ]] ||
  { stop_ssh; fail "Invalid target staging path: $stage_line"; }
log "Target staging directory ready: ${stage_file%/*}."
IFS= read -r stage_line <&"$ssh_out" || { stop_ssh; fail "Could not read the target staging size from $host."; }
stage_size=${stage_line#STAGE_SIZE=}
[[ $stage_line == STAGE_SIZE=* && $stage_size =~ ^[0-9]+$ ]] ||
  { stop_ssh; fail "Invalid target staging size: $stage_line"; }
if ((stage_size > 0)); then
  log "Target staging file $stage_file holds $(human_bytes "$stage_size") of $(human_bytes "$archive_size"); rsync resumes from there."
else
  log "Target staging file $stage_file is empty; the transfer starts at the beginning."
fi

push_archive() {
  rsync --append-verify --protect-args --times --perms --chmod=F600 --human-readable \
    --info=progress2 --stats --timeout=120 \
    -e "ssh -T -o BatchMode=yes -o ConnectTimeout=10" \
    -- "$archive" "$host:$stage_file" >&2
}
remote_partial=1
run_logged "rsync transfer to $host" push_archive || fail "The rsync transfer to $host did not complete."
log "rsync transfer finished; the target holds $(human_bytes "$archive_size")."

log "Authenticating target sudo..."
IFS= read -r -s -p "Target sudo password for $host: " target_password </dev/tty
printf '\n' >/dev/tty
printf '%s\n' "$target_password" >&"$ssh_in"
unset target_password

ready=0
while IFS= read -r -t 60 line <&"$ssh_out"; do
  if [[ $line == READY ]]; then
    ready=1
    break
  fi
done
if ((ready == 0)); then
  stop_ssh
  fail "Target sudo authentication failed or timed out."
fi
log "Target sudo authenticated; asking $host to verify and import the archive..."

receiver_command="printf %s '$receiver' | base64 -d | sudo -n bash -s --"
for arg in "$target_instance" "$store_path" "$hash_contents" "$stage_file" "$archive_size" "$archive_sha"; do
  printf -v quoted_arg '%q' "$arg"
  receiver_command+=" $quoted_arg"
done

cat <&"$ssh_out" >&2 &
ssh_reader_pid=$!
exec {ssh_out}<&-
ssh_out=""
status=0
printf '%s\n' "$receiver_command" >&"$ssh_in" || status=1
exec {ssh_in}>&-
ssh_in=""
log "Waiting for the target checksum check, import, and GC-root registration; details arrive from $host."
if wait "$ssh_pid"; then
  ssh_status=0
else
  ssh_status=$?
fi
ssh_pid=""
if wait "$ssh_reader_pid"; then
  reader_status=0
else
  reader_status=$?
fi
ssh_reader_pid=""
((status == 0)) || echo "Could not send the import command to $host" >&2
((reader_status == 0)) || status=1
((ssh_status == 0)) || status=1
((status == 0)) || fail "The target import failed."
remote_partial=0
stage_file=""
rm -f -- "$archive"
archive=""
log "Bench transfer complete; the local export archive was removed."
\r'* && $target_tmp_dir != *
  fail "Invalid --target-tmp-dir value; it must not have a trailing slash or repeated separators."
case "$target_tmp_dir/" in
  */../*|*/./*) fail "Invalid --target-tmp-dir value; dot path components are not allowed." ;;
esac
[[ -r $config ]] || fail "Cannot read $config."

log "Reading the instance configuration from $config..."
source_paths=$(lookup_instance "$source_instance") ||
  fail "Instance $source_instance is not configured exactly once in $config."
mapfile -t source_fields <<< "$source_paths"
[[ ${#source_fields[@]} == 2 && -n ${source_fields[0]} && -n ${source_fields[1]} ]] ||
  fail "Instance $source_instance has an incomplete configuration."
source_bench=${source_fields[0]}
source_hash=${source_fields[1]}
for path in "$source_bench" "$source_hash"; do
  [[ $path == /* && $path != */ && $path != *$'\t'* && $path != *$'\n'* && $path != *$'\r'* ]] ||
    fail "Invalid path in the configuration of instance $source_instance: $path"
done
log "Source instance $source_instance uses $source_bench and $source_hash."

log "Target transfer directory requested: $target_tmp_dir."

log "Authenticating source sudo..."
sudo -v || fail "Source sudo authentication failed."
log "Resolving the source bench..."
store_path=$(sudo -n readlink -e -- "$source_bench") || store_path=""
[[ $store_path == /nix/store/* && $store_path != /nix/store/*/* && -d $store_path/apps/frappe ]] ||
  fail "Instance $source_instance does not point at a built bench."
log "Source bench resolves to $store_path."
log "Reading the source hash marker $source_hash..."
hash_contents=$(sudo -n cat -- "$source_hash" | base64 -w 0) || hash_contents=""
[[ -n $hash_contents ]] || fail "Cannot read the source hash marker $source_hash."

log "Collecting the Nix store closure of $store_path..."
closure=$(run_logged "Nix store closure query" nix-store --query --requisites "$store_path") || closure=""
[[ -n $closure ]] || fail "The source bench resolves to an empty store closure."
mapfile -t paths <<< "$closure"
log "Closure contains ${#paths[@]} store paths; measuring its size..."
closure_bytes=$(run_logged "closure size measurement" nix-store --query --size "${paths[@]}" |
  awk '{ total += $1 } END { printf "%.0f", total }') || closure_bytes=""
[[ $closure_bytes =~ ^[0-9]+$ && $closure_bytes -gt 0 ]] || fail "Could not measure the Nix store closure."
log "Closure size on disk: $(human_bytes "$closure_bytes")."

source_tmp_dir=${TMPDIR:-/tmp}
[[ -d $source_tmp_dir && -w $source_tmp_dir ]] ||
  fail "The local temporary directory $source_tmp_dir does not exist or is not writable."
read -r avail_kib < <(df -Pk -- "$source_tmp_dir" | awk 'NR == 2 { print $4 }')
[[ $avail_kib =~ ^[0-9]+$ ]] || fail "Could not determine the free space of $source_tmp_dir."
((avail_kib * 1024 >= closure_bytes)) ||
  fail "The local temporary directory needs $(human_bytes "$closure_bytes") free but has $(human_bytes $((avail_kib * 1024)))."

ssh_pid="" ssh_in="" ssh_out="" ssh_reader_pid="" archive="" stage_file="" remote_partial=0
stop_ssh() {
  if [[ -n $ssh_in ]]; then
    exec {ssh_in}>&- || :
    ssh_in=""
  fi
  if [[ -n $ssh_out ]]; then
    exec {ssh_out}<&- || :
    ssh_out=""
  fi
  if [[ -n $ssh_pid ]]; then
    kill "$ssh_pid" 2>/dev/null || :
    wait "$ssh_pid" 2>/dev/null || :
    ssh_pid=""
  fi
  if [[ -n $ssh_reader_pid ]]; then
    kill "$ssh_reader_pid" 2>/dev/null || :
    wait "$ssh_reader_pid" 2>/dev/null || :
    ssh_reader_pid=""
  fi
}
cleanup() {
  local exit_status=$?
  trap - EXIT
  if [[ -n $child_pid ]]; then
    kill -TERM -- "-$child_pid" "$child_pid" 2>/dev/null || :
    wait "$child_pid" 2>/dev/null || :
    child_pid=""
  fi
  stop_ssh
  if [[ -n $archive ]]; then
    rm -f -- "$archive" || exit_status=1
    archive=""
  fi
  if ((remote_partial)) && [[ -n $stage_file ]]; then
    log "The partial archive $stage_file was kept on $host; the next run resumes from it."
  fi
  exit "$exit_status"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

log "Creating the local export archive in $source_tmp_dir..."
archive=$(mktemp -- "$source_tmp_dir/my-frappe-helper.XXXXXX") || fail "Could not create the local export archive in $source_tmp_dir."
export_archive() {
  nix-store --export "${paths[@]}" > "$archive"
}
run_growing_file "Nix export" "$archive" "$closure_bytes" export_archive || fail "Could not create the export archive."
archive_size=$(stat -c '%s' -- "$archive") || fail "Could not read the export archive size."
[[ $archive_size =~ ^[0-9]+$ && $archive_size -gt 0 ]] || fail "The export archive is empty."
log "Export archive ready: $(human_bytes "$archive_size")."

log "Computing the SHA-256 checksum of the export archive..."
checksum_archive() {
  sha256sum < "$archive"
}
archive_sha=$(run_reading_stdin "checksum computation" "$archive_size" checksum_archive | cut -d ' ' -f 1) ||
  fail "Could not compute the export archive checksum."
[[ $archive_sha =~ ^[a-f0-9]{64}$ ]] || fail "Invalid export archive checksum."
log "Export archive checksum: $archive_sha."

cache_key=$(printf '%s\n%s\n%s\n' "$host" "$target_instance" "$store_path" | sha256sum | cut -d ' ' -f 1)
target_tmp_dir_payload=$(printf '%s' "$target_tmp_dir" | base64 -w 0)
receiver=$(base64 -w 0 < "$(command -v my-frappe-helper-receive-bench)")
remote_script=$(cat <<'REMOTE'
set -euo pipefail
umask 077
cache_key=$1 expected_size=$2 target_tmp_dir_input=$3
[[ $cache_key =~ ^[[:xdigit:]]{64}$ && $expected_size =~ ^[0-9]+$ ]] || exit 1
printf 'CONNECTED\n'
case "$target_tmp_dir_input" in
  "~") target_tmp_dir=$HOME ;;
  "~/"*)
    [[ $HOME == /* ]] || { echo "Target HOME is not an absolute path." >&2; exit 1; }
    target_tmp_dir="$HOME/$(printf '%s' "$target_tmp_dir_input" | cut -c 3-)"
    ;;
  /*) target_tmp_dir=$target_tmp_dir_input ;;
  *) echo "Target temporary directory must be absolute or start with ~/." >&2; exit 1 ;;
esac
[[ $target_tmp_dir != "/" && $target_tmp_dir != *//* && $target_tmp_dir != *$'\n'* && $target_tmp_dir != *$'\r'* ]] ||
  { echo "Invalid target temporary directory." >&2; exit 1; }
case "$target_tmp_dir/" in
  */../*|*/./*) echo "Dot path components are not allowed in the target temporary directory." >&2; exit 1 ;;
esac
mkdir -p -- "$target_tmp_dir" || { echo "Could not create target temporary directory $target_tmp_dir." >&2; exit 1; }
target_tmp_dir=$(realpath -e -- "$target_tmp_dir") || exit 1
[[ -d $target_tmp_dir && ! -L $target_tmp_dir ]] || exit 1
read -r dir_owner dir_mode < <(stat -c '%u %a' -- "$target_tmp_dir") || exit 1
[[ $dir_owner == "$UID" ]] || { echo "Target temporary directory is not owned by the SSH user: $target_tmp_dir." >&2; exit 1; }
(( (8#$dir_mode & 022) == 0 )) || { echo "Target temporary directory must not be group- or world-writable: $target_tmp_dir." >&2; exit 1; }
stage_file="$target_tmp_dir/$cache_key.export"
[[ ! -L $stage_file && ( ! -e $stage_file || -f $stage_file ) ]] || exit 1
stage_size=0
if [[ -f $stage_file ]]; then
  stage_size=$(stat -c '%s' -- "$stage_file") || exit 1
  if ((stage_size > expected_size)); then
    : > "$stage_file" || exit 1
    stage_size=0
  fi
fi
printf 'STAGE_FILE=%s\n' "$stage_file"
printf 'STAGE_SIZE=%s\n' "$stage_size"
head -n 1 | sudo -S -p "" -v || exit 1
printf 'READY\n'
IFS= read -r cmd || exit 1
exec bash -c "$cmd"
REMOTE
)
remote_payload=$(printf '%s' "$remote_script" | base64 -w 0)
remote="bash -c 'eval \"\$(printf %s $remote_payload | base64 -d)\"' _ $cache_key $archive_size $target_tmp_dir_payload"

log "Connecting to $host..."
coproc TRANSFER { exec ssh -T -o BatchMode=yes -o ConnectTimeout=10 "$host" "$remote"; }
ssh_pid=$TRANSFER_PID
exec {ssh_in}>&"${TRANSFER[1]}" {ssh_out}<&"${TRANSFER[0]}"
eval "exec ${TRANSFER[1]}>&- ${TRANSFER[0]}<&-"

connected=0
while IFS= read -r -t 15 line <&"$ssh_out"; do
  if [[ $line == CONNECTED ]]; then
    connected=1
    break
  fi
done
if ((connected == 0)); then
  stop_ssh
  fail "Could not establish an SSH session with $host."
fi

IFS= read -r stage_line <&"$ssh_out" || { stop_ssh; fail "Could not read the target staging path from $host."; }
stage_file=${stage_line#STAGE_FILE=}
[[ $stage_line == STAGE_FILE=* && $stage_file == /* && $stage_file == */"$cache_key".export &&
   $stage_file != *//* && $stage_file != *$'\t'* && $stage_file != *$'\r'* ]] ||
  { stop_ssh; fail "Invalid target staging path: $stage_line"; }
log "Target staging directory ready: ${stage_file%/*}."
IFS= read -r stage_line <&"$ssh_out" || { stop_ssh; fail "Could not read the target staging size from $host."; }
stage_size=${stage_line#STAGE_SIZE=}
[[ $stage_line == STAGE_SIZE=* && $stage_size =~ ^[0-9]+$ ]] ||
  { stop_ssh; fail "Invalid target staging size: $stage_line"; }
if ((stage_size > 0)); then
  log "Target staging file $stage_file holds $(human_bytes "$stage_size") of $(human_bytes "$archive_size"); rsync resumes from there."
else
  log "Target staging file $stage_file is empty; the transfer starts at the beginning."
fi

push_archive() {
  rsync --append-verify --protect-args --times --perms --chmod=F600 --human-readable \
    --info=progress2 --stats --timeout=120 \
    -e "ssh -T -o BatchMode=yes -o ConnectTimeout=10" \
    -- "$archive" "$host:$stage_file" >&2
}
remote_partial=1
run_logged "rsync transfer to $host" push_archive || fail "The rsync transfer to $host did not complete."
log "rsync transfer finished; the target holds $(human_bytes "$archive_size")."

log "Authenticating target sudo..."
IFS= read -r -s -p "Target sudo password for $host: " target_password </dev/tty
printf '\n' >/dev/tty
printf '%s\n' "$target_password" >&"$ssh_in"
unset target_password

ready=0
while IFS= read -r -t 60 line <&"$ssh_out"; do
  if [[ $line == READY ]]; then
    ready=1
    break
  fi
done
if ((ready == 0)); then
  stop_ssh
  fail "Target sudo authentication failed or timed out."
fi
log "Target sudo authenticated; asking $host to verify and import the archive..."

receiver_command="printf %s '$receiver' | base64 -d | sudo -n bash -s --"
for arg in "$target_instance" "$store_path" "$hash_contents" "$stage_file" "$archive_size" "$archive_sha"; do
  printf -v quoted_arg '%q' "$arg"
  receiver_command+=" $quoted_arg"
done

cat <&"$ssh_out" >&2 &
ssh_reader_pid=$!
exec {ssh_out}<&-
ssh_out=""
status=0
printf '%s\n' "$receiver_command" >&"$ssh_in" || status=1
exec {ssh_in}>&-
ssh_in=""
log "Waiting for the target checksum check, import, and GC-root registration; details arrive from $host."
if wait "$ssh_pid"; then
  ssh_status=0
else
  ssh_status=$?
fi
ssh_pid=""
if wait "$ssh_reader_pid"; then
  reader_status=0
else
  reader_status=$?
fi
ssh_reader_pid=""
((status == 0)) || echo "Could not send the import command to $host" >&2
((reader_status == 0)) || status=1
((ssh_status == 0)) || status=1
((status == 0)) || fail "The target import failed."
remote_partial=0
stage_file=""
rm -f -- "$archive"
archive=""
log "Bench transfer complete; the local export archive was removed."
\t'* && $target_tmp_dir != *//* ]] ||
  fail "Invalid --target-tmp-dir value; it must not have a trailing slash or repeated separators."
case "$target_tmp_dir/" in
  */../*|*/./*) fail "Invalid --target-tmp-dir value; dot path components are not allowed." ;;
esac
[[ -r $config ]] || fail "Cannot read $config."

log "Reading the instance configuration from $config..."
source_paths=$(lookup_instance "$source_instance") ||
  fail "Instance $source_instance is not configured exactly once in $config."
mapfile -t source_fields <<< "$source_paths"
[[ ${#source_fields[@]} == 2 && -n ${source_fields[0]} && -n ${source_fields[1]} ]] ||
  fail "Instance $source_instance has an incomplete configuration."
source_bench=${source_fields[0]}
source_hash=${source_fields[1]}
for path in "$source_bench" "$source_hash"; do
  [[ $path == /* && $path != */ && $path != *$'\t'* && $path != *$'\n'* && $path != *$'\r'* ]] ||
    fail "Invalid path in the configuration of instance $source_instance: $path"
done
log "Source instance $source_instance uses $source_bench and $source_hash."

log "Target transfer directory requested: $target_tmp_dir."

log "Authenticating source sudo..."
sudo -v || fail "Source sudo authentication failed."
log "Resolving the source bench..."
store_path=$(sudo -n readlink -e -- "$source_bench") || store_path=""
[[ $store_path == /nix/store/* && $store_path != /nix/store/*/* && -d $store_path/apps/frappe ]] ||
  fail "Instance $source_instance does not point at a built bench."
log "Source bench resolves to $store_path."
log "Reading the source hash marker $source_hash..."
hash_contents=$(sudo -n cat -- "$source_hash" | base64 -w 0) || hash_contents=""
[[ -n $hash_contents ]] || fail "Cannot read the source hash marker $source_hash."

log "Collecting the Nix store closure of $store_path..."
closure=$(run_logged "Nix store closure query" nix-store --query --requisites "$store_path") || closure=""
[[ -n $closure ]] || fail "The source bench resolves to an empty store closure."
mapfile -t paths <<< "$closure"
log "Closure contains ${#paths[@]} store paths; measuring its size..."
closure_bytes=$(run_logged "closure size measurement" nix-store --query --size "${paths[@]}" |
  awk '{ total += $1 } END { printf "%.0f", total }') || closure_bytes=""
[[ $closure_bytes =~ ^[0-9]+$ && $closure_bytes -gt 0 ]] || fail "Could not measure the Nix store closure."
log "Closure size on disk: $(human_bytes "$closure_bytes")."

source_tmp_dir=${TMPDIR:-/tmp}
[[ -d $source_tmp_dir && -w $source_tmp_dir ]] ||
  fail "The local temporary directory $source_tmp_dir does not exist or is not writable."
read -r avail_kib < <(df -Pk -- "$source_tmp_dir" | awk 'NR == 2 { print $4 }')
[[ $avail_kib =~ ^[0-9]+$ ]] || fail "Could not determine the free space of $source_tmp_dir."
((avail_kib * 1024 >= closure_bytes)) ||
  fail "The local temporary directory needs $(human_bytes "$closure_bytes") free but has $(human_bytes $((avail_kib * 1024)))."

ssh_pid="" ssh_in="" ssh_out="" ssh_reader_pid="" archive="" stage_file="" remote_partial=0
stop_ssh() {
  if [[ -n $ssh_in ]]; then
    exec {ssh_in}>&- || :
    ssh_in=""
  fi
  if [[ -n $ssh_out ]]; then
    exec {ssh_out}<&- || :
    ssh_out=""
  fi
  if [[ -n $ssh_pid ]]; then
    kill "$ssh_pid" 2>/dev/null || :
    wait "$ssh_pid" 2>/dev/null || :
    ssh_pid=""
  fi
  if [[ -n $ssh_reader_pid ]]; then
    kill "$ssh_reader_pid" 2>/dev/null || :
    wait "$ssh_reader_pid" 2>/dev/null || :
    ssh_reader_pid=""
  fi
}
cleanup() {
  local exit_status=$?
  trap - EXIT
  if [[ -n $child_pid ]]; then
    kill -TERM -- "-$child_pid" "$child_pid" 2>/dev/null || :
    wait "$child_pid" 2>/dev/null || :
    child_pid=""
  fi
  stop_ssh
  if [[ -n $archive ]]; then
    rm -f -- "$archive" || exit_status=1
    archive=""
  fi
  if ((remote_partial)) && [[ -n $stage_file ]]; then
    log "The partial archive $stage_file was kept on $host; the next run resumes from it."
  fi
  exit "$exit_status"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

log "Creating the local export archive in $source_tmp_dir..."
archive=$(mktemp -- "$source_tmp_dir/my-frappe-helper.XXXXXX") || fail "Could not create the local export archive in $source_tmp_dir."
export_archive() {
  nix-store --export "${paths[@]}" > "$archive"
}
run_growing_file "Nix export" "$archive" "$closure_bytes" export_archive || fail "Could not create the export archive."
archive_size=$(stat -c '%s' -- "$archive") || fail "Could not read the export archive size."
[[ $archive_size =~ ^[0-9]+$ && $archive_size -gt 0 ]] || fail "The export archive is empty."
log "Export archive ready: $(human_bytes "$archive_size")."

log "Computing the SHA-256 checksum of the export archive..."
checksum_archive() {
  sha256sum < "$archive"
}
archive_sha=$(run_reading_stdin "checksum computation" "$archive_size" checksum_archive | cut -d ' ' -f 1) ||
  fail "Could not compute the export archive checksum."
[[ $archive_sha =~ ^[a-f0-9]{64}$ ]] || fail "Invalid export archive checksum."
log "Export archive checksum: $archive_sha."

cache_key=$(printf '%s\n%s\n%s\n' "$host" "$target_instance" "$store_path" | sha256sum | cut -d ' ' -f 1)
target_tmp_dir_payload=$(printf '%s' "$target_tmp_dir" | base64 -w 0)
receiver=$(base64 -w 0 < "$(command -v my-frappe-helper-receive-bench)")
remote_script=$(cat <<'REMOTE'
set -euo pipefail
umask 077
cache_key=$1 expected_size=$2 target_tmp_dir_input=$3
[[ $cache_key =~ ^[[:xdigit:]]{64}$ && $expected_size =~ ^[0-9]+$ ]] || exit 1
printf 'CONNECTED\n'
case "$target_tmp_dir_input" in
  "~") target_tmp_dir=$HOME ;;
  "~/"*)
    [[ $HOME == /* ]] || { echo "Target HOME is not an absolute path." >&2; exit 1; }
    target_tmp_dir="$HOME/$(printf '%s' "$target_tmp_dir_input" | cut -c 3-)"
    ;;
  /*) target_tmp_dir=$target_tmp_dir_input ;;
  *) echo "Target temporary directory must be absolute or start with ~/." >&2; exit 1 ;;
esac
[[ $target_tmp_dir != "/" && $target_tmp_dir != *//* && $target_tmp_dir != *$'\n'* && $target_tmp_dir != *$'\r'* ]] ||
  { echo "Invalid target temporary directory." >&2; exit 1; }
case "$target_tmp_dir/" in
  */../*|*/./*) echo "Dot path components are not allowed in the target temporary directory." >&2; exit 1 ;;
esac
mkdir -p -- "$target_tmp_dir" || { echo "Could not create target temporary directory $target_tmp_dir." >&2; exit 1; }
target_tmp_dir=$(realpath -e -- "$target_tmp_dir") || exit 1
[[ -d $target_tmp_dir && ! -L $target_tmp_dir ]] || exit 1
read -r dir_owner dir_mode < <(stat -c '%u %a' -- "$target_tmp_dir") || exit 1
[[ $dir_owner == "$UID" ]] || { echo "Target temporary directory is not owned by the SSH user: $target_tmp_dir." >&2; exit 1; }
(( (8#$dir_mode & 022) == 0 )) || { echo "Target temporary directory must not be group- or world-writable: $target_tmp_dir." >&2; exit 1; }
stage_file="$target_tmp_dir/$cache_key.export"
[[ ! -L $stage_file && ( ! -e $stage_file || -f $stage_file ) ]] || exit 1
stage_size=0
if [[ -f $stage_file ]]; then
  stage_size=$(stat -c '%s' -- "$stage_file") || exit 1
  if ((stage_size > expected_size)); then
    : > "$stage_file" || exit 1
    stage_size=0
  fi
fi
printf 'STAGE_FILE=%s\n' "$stage_file"
printf 'STAGE_SIZE=%s\n' "$stage_size"
head -n 1 | sudo -S -p "" -v || exit 1
printf 'READY\n'
IFS= read -r cmd || exit 1
exec bash -c "$cmd"
REMOTE
)
remote_payload=$(printf '%s' "$remote_script" | base64 -w 0)
remote="bash -c 'eval \"\$(printf %s $remote_payload | base64 -d)\"' _ $cache_key $archive_size $target_tmp_dir_payload"

log "Connecting to $host..."
coproc TRANSFER { exec ssh -T -o BatchMode=yes -o ConnectTimeout=10 "$host" "$remote"; }
ssh_pid=$TRANSFER_PID
exec {ssh_in}>&"${TRANSFER[1]}" {ssh_out}<&"${TRANSFER[0]}"
eval "exec ${TRANSFER[1]}>&- ${TRANSFER[0]}<&-"

connected=0
while IFS= read -r -t 15 line <&"$ssh_out"; do
  if [[ $line == CONNECTED ]]; then
    connected=1
    break
  fi
done
if ((connected == 0)); then
  stop_ssh
  fail "Could not establish an SSH session with $host."
fi

IFS= read -r stage_line <&"$ssh_out" || { stop_ssh; fail "Could not read the target staging path from $host."; }
stage_file=${stage_line#STAGE_FILE=}
[[ $stage_line == STAGE_FILE=* && $stage_file == /* && $stage_file == */"$cache_key".export &&
   $stage_file != *//* && $stage_file != *$'\t'* && $stage_file != *$'\r'* ]] ||
  { stop_ssh; fail "Invalid target staging path: $stage_line"; }
log "Target staging directory ready: ${stage_file%/*}."
IFS= read -r stage_line <&"$ssh_out" || { stop_ssh; fail "Could not read the target staging size from $host."; }
stage_size=${stage_line#STAGE_SIZE=}
[[ $stage_line == STAGE_SIZE=* && $stage_size =~ ^[0-9]+$ ]] ||
  { stop_ssh; fail "Invalid target staging size: $stage_line"; }
if ((stage_size > 0)); then
  log "Target staging file $stage_file holds $(human_bytes "$stage_size") of $(human_bytes "$archive_size"); rsync resumes from there."
else
  log "Target staging file $stage_file is empty; the transfer starts at the beginning."
fi

push_archive() {
  rsync --append-verify --protect-args --times --perms --chmod=F600 --human-readable \
    --info=progress2 --stats --timeout=120 \
    -e "ssh -T -o BatchMode=yes -o ConnectTimeout=10" \
    -- "$archive" "$host:$stage_file" >&2
}
remote_partial=1
run_logged "rsync transfer to $host" push_archive || fail "The rsync transfer to $host did not complete."
log "rsync transfer finished; the target holds $(human_bytes "$archive_size")."

log "Authenticating target sudo..."
IFS= read -r -s -p "Target sudo password for $host: " target_password </dev/tty
printf '\n' >/dev/tty
printf '%s\n' "$target_password" >&"$ssh_in"
unset target_password

ready=0
while IFS= read -r -t 60 line <&"$ssh_out"; do
  if [[ $line == READY ]]; then
    ready=1
    break
  fi
done
if ((ready == 0)); then
  stop_ssh
  fail "Target sudo authentication failed or timed out."
fi
log "Target sudo authenticated; asking $host to verify and import the archive..."

receiver_command="printf %s '$receiver' | base64 -d | sudo -n bash -s --"
for arg in "$target_instance" "$store_path" "$hash_contents" "$stage_file" "$archive_size" "$archive_sha"; do
  printf -v quoted_arg '%q' "$arg"
  receiver_command+=" $quoted_arg"
done

cat <&"$ssh_out" >&2 &
ssh_reader_pid=$!
exec {ssh_out}<&-
ssh_out=""
status=0
printf '%s\n' "$receiver_command" >&"$ssh_in" || status=1
exec {ssh_in}>&-
ssh_in=""
log "Waiting for the target checksum check, import, and GC-root registration; details arrive from $host."
if wait "$ssh_pid"; then
  ssh_status=0
else
  ssh_status=$?
fi
ssh_pid=""
if wait "$ssh_reader_pid"; then
  reader_status=0
else
  reader_status=$?
fi
ssh_reader_pid=""
((status == 0)) || echo "Could not send the import command to $host" >&2
((reader_status == 0)) || status=1
((ssh_status == 0)) || status=1
((status == 0)) || fail "The target import failed."
remote_partial=0
stage_file=""
rm -f -- "$archive"
archive=""
log "Bench transfer complete; the local export archive was removed."
\t'* ]] ||
  { echo "Invalid target temporary directory." >&2; exit 1; }
case "$target_tmp_dir/" in
  */../*|*/./*) echo "Dot path components are not allowed in the target temporary directory." >&2; exit 1 ;;
esac
mkdir -p -- "$target_tmp_dir" || { echo "Could not create target temporary directory $target_tmp_dir." >&2; exit 1; }
target_tmp_dir=$(realpath -e -- "$target_tmp_dir") || exit 1
[[ -d $target_tmp_dir && ! -L $target_tmp_dir ]] || exit 1
read -r dir_owner dir_mode < <(stat -c '%u %a' -- "$target_tmp_dir") || exit 1
[[ $dir_owner == "$UID" ]] || { echo "Target temporary directory is not owned by the SSH user: $target_tmp_dir." >&2; exit 1; }
(( (8#$dir_mode & 022) == 0 )) || { echo "Target temporary directory must not be group- or world-writable: $target_tmp_dir." >&2; exit 1; }
stage_file="$target_tmp_dir/$cache_key.export"
[[ ! -L $stage_file && ( ! -e $stage_file || -f $stage_file ) ]] || exit 1
stage_size=0
if [[ -f $stage_file ]]; then
  stage_size=$(stat -c '%s' -- "$stage_file") || exit 1
  if ((stage_size > expected_size)); then
    : > "$stage_file" || exit 1
    stage_size=0
  fi
fi
printf 'STAGE_FILE=%s\n' "$stage_file"
printf 'STAGE_SIZE=%s\n' "$stage_size"
head -n 1 | sudo -S -p "" -v || exit 1
printf 'READY\n'
IFS= read -r cmd || exit 1
exec bash -c "$cmd"
REMOTE
)
remote_payload=$(printf '%s' "$remote_script" | base64 -w 0)
remote="bash -c 'eval \"\$(printf %s $remote_payload | base64 -d)\"' _ $cache_key $archive_size $target_tmp_dir_payload"

log "Connecting to $host..."
coproc TRANSFER { exec ssh -T -o BatchMode=yes -o ConnectTimeout=10 "$host" "$remote"; }
ssh_pid=$TRANSFER_PID
exec {ssh_in}>&"${TRANSFER[1]}" {ssh_out}<&"${TRANSFER[0]}"
eval "exec ${TRANSFER[1]}>&- ${TRANSFER[0]}<&-"

connected=0
while IFS= read -r -t 15 line <&"$ssh_out"; do
  if [[ $line == CONNECTED ]]; then
    connected=1
    break
  fi
done
if ((connected == 0)); then
  stop_ssh
  fail "Could not establish an SSH session with $host."
fi

IFS= read -r stage_line <&"$ssh_out" || { stop_ssh; fail "Could not read the target staging path from $host."; }
stage_file=${stage_line#STAGE_FILE=}
[[ $stage_line == STAGE_FILE=* && $stage_file == /* && $stage_file == */"$cache_key".export &&
   $stage_file != *//* && $stage_file != *$'\t'* && $stage_file != *$'\r'* ]] ||
  { stop_ssh; fail "Invalid target staging path: $stage_line"; }
log "Target staging directory ready: ${stage_file%/*}."
IFS= read -r stage_line <&"$ssh_out" || { stop_ssh; fail "Could not read the target staging size from $host."; }
stage_size=${stage_line#STAGE_SIZE=}
[[ $stage_line == STAGE_SIZE=* && $stage_size =~ ^[0-9]+$ ]] ||
  { stop_ssh; fail "Invalid target staging size: $stage_line"; }
if ((stage_size > 0)); then
  log "Target staging file $stage_file holds $(human_bytes "$stage_size") of $(human_bytes "$archive_size"); rsync resumes from there."
else
  log "Target staging file $stage_file is empty; the transfer starts at the beginning."
fi

push_archive() {
  rsync --append-verify --protect-args --times --perms --chmod=F600 --human-readable \
    --info=progress2 --stats --timeout=120 \
    -e "ssh -T -o BatchMode=yes -o ConnectTimeout=10" \
    -- "$archive" "$host:$stage_file" >&2
}
remote_partial=1
run_logged "rsync transfer to $host" push_archive || fail "The rsync transfer to $host did not complete."
log "rsync transfer finished; the target holds $(human_bytes "$archive_size")."

log "Authenticating target sudo..."
IFS= read -r -s -p "Target sudo password for $host: " target_password </dev/tty
printf '\n' >/dev/tty
printf '%s\n' "$target_password" >&"$ssh_in"
unset target_password

ready=0
while IFS= read -r -t 60 line <&"$ssh_out"; do
  if [[ $line == READY ]]; then
    ready=1
    break
  fi
done
if ((ready == 0)); then
  stop_ssh
  fail "Target sudo authentication failed or timed out."
fi
log "Target sudo authenticated; asking $host to verify and import the archive..."

receiver_command="printf %s '$receiver' | base64 -d | sudo -n bash -s --"
for arg in "$target_instance" "$store_path" "$hash_contents" "$stage_file" "$archive_size" "$archive_sha"; do
  printf -v quoted_arg '%q' "$arg"
  receiver_command+=" $quoted_arg"
done

cat <&"$ssh_out" >&2 &
ssh_reader_pid=$!
exec {ssh_out}<&-
ssh_out=""
status=0
printf '%s\n' "$receiver_command" >&"$ssh_in" || status=1
exec {ssh_in}>&-
ssh_in=""
log "Waiting for the target checksum check, import, and GC-root registration; details arrive from $host."
if wait "$ssh_pid"; then
  ssh_status=0
else
  ssh_status=$?
fi
ssh_pid=""
if wait "$ssh_reader_pid"; then
  reader_status=0
else
  reader_status=$?
fi
ssh_reader_pid=""
((status == 0)) || echo "Could not send the import command to $host" >&2
((reader_status == 0)) || status=1
((ssh_status == 0)) || status=1
((status == 0)) || fail "The target import failed."
remote_partial=0
stage_file=""
rm -f -- "$archive"
archive=""
log "Bench transfer complete; the local export archive was removed."
\n'* && $target_tmp_dir != *
  fail "Invalid --target-tmp-dir value; it must not have a trailing slash or repeated separators."
case "$target_tmp_dir/" in
  */../*|*/./*) fail "Invalid --target-tmp-dir value; dot path components are not allowed." ;;
esac
[[ -r $config ]] || fail "Cannot read $config."

log "Reading the instance configuration from $config..."
source_paths=$(lookup_instance "$source_instance") ||
  fail "Instance $source_instance is not configured exactly once in $config."
mapfile -t source_fields <<< "$source_paths"
[[ ${#source_fields[@]} == 2 && -n ${source_fields[0]} && -n ${source_fields[1]} ]] ||
  fail "Instance $source_instance has an incomplete configuration."
source_bench=${source_fields[0]}
source_hash=${source_fields[1]}
for path in "$source_bench" "$source_hash"; do
  [[ $path == /* && $path != */ && $path != *$'\t'* && $path != *$'\n'* && $path != *$'\r'* ]] ||
    fail "Invalid path in the configuration of instance $source_instance: $path"
done
log "Source instance $source_instance uses $source_bench and $source_hash."

log "Target transfer directory requested: $target_tmp_dir."

log "Authenticating source sudo..."
sudo -v || fail "Source sudo authentication failed."
log "Resolving the source bench..."
store_path=$(sudo -n readlink -e -- "$source_bench") || store_path=""
[[ $store_path == /nix/store/* && $store_path != /nix/store/*/* && -d $store_path/apps/frappe ]] ||
  fail "Instance $source_instance does not point at a built bench."
log "Source bench resolves to $store_path."
log "Reading the source hash marker $source_hash..."
hash_contents=$(sudo -n cat -- "$source_hash" | base64 -w 0) || hash_contents=""
[[ -n $hash_contents ]] || fail "Cannot read the source hash marker $source_hash."

log "Collecting the Nix store closure of $store_path..."
closure=$(run_logged "Nix store closure query" nix-store --query --requisites "$store_path") || closure=""
[[ -n $closure ]] || fail "The source bench resolves to an empty store closure."
mapfile -t paths <<< "$closure"
log "Closure contains ${#paths[@]} store paths; measuring its size..."
closure_bytes=$(run_logged "closure size measurement" nix-store --query --size "${paths[@]}" |
  awk '{ total += $1 } END { printf "%.0f", total }') || closure_bytes=""
[[ $closure_bytes =~ ^[0-9]+$ && $closure_bytes -gt 0 ]] || fail "Could not measure the Nix store closure."
log "Closure size on disk: $(human_bytes "$closure_bytes")."

source_tmp_dir=${TMPDIR:-/tmp}
[[ -d $source_tmp_dir && -w $source_tmp_dir ]] ||
  fail "The local temporary directory $source_tmp_dir does not exist or is not writable."
read -r avail_kib < <(df -Pk -- "$source_tmp_dir" | awk 'NR == 2 { print $4 }')
[[ $avail_kib =~ ^[0-9]+$ ]] || fail "Could not determine the free space of $source_tmp_dir."
((avail_kib * 1024 >= closure_bytes)) ||
  fail "The local temporary directory needs $(human_bytes "$closure_bytes") free but has $(human_bytes $((avail_kib * 1024)))."

ssh_pid="" ssh_in="" ssh_out="" ssh_reader_pid="" archive="" stage_file="" remote_partial=0
stop_ssh() {
  if [[ -n $ssh_in ]]; then
    exec {ssh_in}>&- || :
    ssh_in=""
  fi
  if [[ -n $ssh_out ]]; then
    exec {ssh_out}<&- || :
    ssh_out=""
  fi
  if [[ -n $ssh_pid ]]; then
    kill "$ssh_pid" 2>/dev/null || :
    wait "$ssh_pid" 2>/dev/null || :
    ssh_pid=""
  fi
  if [[ -n $ssh_reader_pid ]]; then
    kill "$ssh_reader_pid" 2>/dev/null || :
    wait "$ssh_reader_pid" 2>/dev/null || :
    ssh_reader_pid=""
  fi
}
cleanup() {
  local exit_status=$?
  trap - EXIT
  if [[ -n $child_pid ]]; then
    kill -TERM -- "-$child_pid" "$child_pid" 2>/dev/null || :
    wait "$child_pid" 2>/dev/null || :
    child_pid=""
  fi
  stop_ssh
  if [[ -n $archive ]]; then
    rm -f -- "$archive" || exit_status=1
    archive=""
  fi
  if ((remote_partial)) && [[ -n $stage_file ]]; then
    log "The partial archive $stage_file was kept on $host; the next run resumes from it."
  fi
  exit "$exit_status"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

log "Creating the local export archive in $source_tmp_dir..."
archive=$(mktemp -- "$source_tmp_dir/my-frappe-helper.XXXXXX") || fail "Could not create the local export archive in $source_tmp_dir."
export_archive() {
  nix-store --export "${paths[@]}" > "$archive"
}
run_growing_file "Nix export" "$archive" "$closure_bytes" export_archive || fail "Could not create the export archive."
archive_size=$(stat -c '%s' -- "$archive") || fail "Could not read the export archive size."
[[ $archive_size =~ ^[0-9]+$ && $archive_size -gt 0 ]] || fail "The export archive is empty."
log "Export archive ready: $(human_bytes "$archive_size")."

log "Computing the SHA-256 checksum of the export archive..."
checksum_archive() {
  sha256sum < "$archive"
}
archive_sha=$(run_reading_stdin "checksum computation" "$archive_size" checksum_archive | cut -d ' ' -f 1) ||
  fail "Could not compute the export archive checksum."
[[ $archive_sha =~ ^[a-f0-9]{64}$ ]] || fail "Invalid export archive checksum."
log "Export archive checksum: $archive_sha."

cache_key=$(printf '%s\n%s\n%s\n' "$host" "$target_instance" "$store_path" | sha256sum | cut -d ' ' -f 1)
target_tmp_dir_payload=$(printf '%s' "$target_tmp_dir" | base64 -w 0)
receiver=$(base64 -w 0 < "$(command -v my-frappe-helper-receive-bench)")
remote_script=$(cat <<'REMOTE'
set -euo pipefail
umask 077
cache_key=$1 expected_size=$2 target_tmp_dir_input=$3
[[ $cache_key =~ ^[[:xdigit:]]{64}$ && $expected_size =~ ^[0-9]+$ ]] || exit 1
printf 'CONNECTED\n'
case "$target_tmp_dir_input" in
  "~") target_tmp_dir=$HOME ;;
  "~/"*)
    [[ $HOME == /* ]] || { echo "Target HOME is not an absolute path." >&2; exit 1; }
    target_tmp_dir="$HOME/$(printf '%s' "$target_tmp_dir_input" | cut -c 3-)"
    ;;
  /*) target_tmp_dir=$target_tmp_dir_input ;;
  *) echo "Target temporary directory must be absolute or start with ~/." >&2; exit 1 ;;
esac
[[ $target_tmp_dir != "/" && $target_tmp_dir != *//* && $target_tmp_dir != *$'\n'* && $target_tmp_dir != *$'\r'* ]] ||
  { echo "Invalid target temporary directory." >&2; exit 1; }
case "$target_tmp_dir/" in
  */../*|*/./*) echo "Dot path components are not allowed in the target temporary directory." >&2; exit 1 ;;
esac
mkdir -p -- "$target_tmp_dir" || { echo "Could not create target temporary directory $target_tmp_dir." >&2; exit 1; }
target_tmp_dir=$(realpath -e -- "$target_tmp_dir") || exit 1
[[ -d $target_tmp_dir && ! -L $target_tmp_dir ]] || exit 1
read -r dir_owner dir_mode < <(stat -c '%u %a' -- "$target_tmp_dir") || exit 1
[[ $dir_owner == "$UID" ]] || { echo "Target temporary directory is not owned by the SSH user: $target_tmp_dir." >&2; exit 1; }
(( (8#$dir_mode & 022) == 0 )) || { echo "Target temporary directory must not be group- or world-writable: $target_tmp_dir." >&2; exit 1; }
stage_file="$target_tmp_dir/$cache_key.export"
[[ ! -L $stage_file && ( ! -e $stage_file || -f $stage_file ) ]] || exit 1
stage_size=0
if [[ -f $stage_file ]]; then
  stage_size=$(stat -c '%s' -- "$stage_file") || exit 1
  if ((stage_size > expected_size)); then
    : > "$stage_file" || exit 1
    stage_size=0
  fi
fi
printf 'STAGE_FILE=%s\n' "$stage_file"
printf 'STAGE_SIZE=%s\n' "$stage_size"
head -n 1 | sudo -S -p "" -v || exit 1
printf 'READY\n'
IFS= read -r cmd || exit 1
exec bash -c "$cmd"
REMOTE
)
remote_payload=$(printf '%s' "$remote_script" | base64 -w 0)
remote="bash -c 'eval \"\$(printf %s $remote_payload | base64 -d)\"' _ $cache_key $archive_size $target_tmp_dir_payload"

log "Connecting to $host..."
coproc TRANSFER { exec ssh -T -o BatchMode=yes -o ConnectTimeout=10 "$host" "$remote"; }
ssh_pid=$TRANSFER_PID
exec {ssh_in}>&"${TRANSFER[1]}" {ssh_out}<&"${TRANSFER[0]}"
eval "exec ${TRANSFER[1]}>&- ${TRANSFER[0]}<&-"

connected=0
while IFS= read -r -t 15 line <&"$ssh_out"; do
  if [[ $line == CONNECTED ]]; then
    connected=1
    break
  fi
done
if ((connected == 0)); then
  stop_ssh
  fail "Could not establish an SSH session with $host."
fi

IFS= read -r stage_line <&"$ssh_out" || { stop_ssh; fail "Could not read the target staging path from $host."; }
stage_file=${stage_line#STAGE_FILE=}
[[ $stage_line == STAGE_FILE=* && $stage_file == /* && $stage_file == */"$cache_key".export &&
   $stage_file != *//* && $stage_file != *$'\t'* && $stage_file != *$'\r'* ]] ||
  { stop_ssh; fail "Invalid target staging path: $stage_line"; }
log "Target staging directory ready: ${stage_file%/*}."
IFS= read -r stage_line <&"$ssh_out" || { stop_ssh; fail "Could not read the target staging size from $host."; }
stage_size=${stage_line#STAGE_SIZE=}
[[ $stage_line == STAGE_SIZE=* && $stage_size =~ ^[0-9]+$ ]] ||
  { stop_ssh; fail "Invalid target staging size: $stage_line"; }
if ((stage_size > 0)); then
  log "Target staging file $stage_file holds $(human_bytes "$stage_size") of $(human_bytes "$archive_size"); rsync resumes from there."
else
  log "Target staging file $stage_file is empty; the transfer starts at the beginning."
fi

push_archive() {
  rsync --append-verify --protect-args --times --perms --chmod=F600 --human-readable \
    --info=progress2 --stats --timeout=120 \
    -e "ssh -T -o BatchMode=yes -o ConnectTimeout=10" \
    -- "$archive" "$host:$stage_file" >&2
}
remote_partial=1
run_logged "rsync transfer to $host" push_archive || fail "The rsync transfer to $host did not complete."
log "rsync transfer finished; the target holds $(human_bytes "$archive_size")."

log "Authenticating target sudo..."
IFS= read -r -s -p "Target sudo password for $host: " target_password </dev/tty
printf '\n' >/dev/tty
printf '%s\n' "$target_password" >&"$ssh_in"
unset target_password

ready=0
while IFS= read -r -t 60 line <&"$ssh_out"; do
  if [[ $line == READY ]]; then
    ready=1
    break
  fi
done
if ((ready == 0)); then
  stop_ssh
  fail "Target sudo authentication failed or timed out."
fi
log "Target sudo authenticated; asking $host to verify and import the archive..."

receiver_command="printf %s '$receiver' | base64 -d | sudo -n bash -s --"
for arg in "$target_instance" "$store_path" "$hash_contents" "$stage_file" "$archive_size" "$archive_sha"; do
  printf -v quoted_arg '%q' "$arg"
  receiver_command+=" $quoted_arg"
done

cat <&"$ssh_out" >&2 &
ssh_reader_pid=$!
exec {ssh_out}<&-
ssh_out=""
status=0
printf '%s\n' "$receiver_command" >&"$ssh_in" || status=1
exec {ssh_in}>&-
ssh_in=""
log "Waiting for the target checksum check, import, and GC-root registration; details arrive from $host."
if wait "$ssh_pid"; then
  ssh_status=0
else
  ssh_status=$?
fi
ssh_pid=""
if wait "$ssh_reader_pid"; then
  reader_status=0
else
  reader_status=$?
fi
ssh_reader_pid=""
((status == 0)) || echo "Could not send the import command to $host" >&2
((reader_status == 0)) || status=1
((ssh_status == 0)) || status=1
((status == 0)) || fail "The target import failed."
remote_partial=0
stage_file=""
rm -f -- "$archive"
archive=""
log "Bench transfer complete; the local export archive was removed."
\r'* && $target_tmp_dir != *
  fail "Invalid --target-tmp-dir value; it must not have a trailing slash or repeated separators."
case "$target_tmp_dir/" in
  */../*|*/./*) fail "Invalid --target-tmp-dir value; dot path components are not allowed." ;;
esac
[[ -r $config ]] || fail "Cannot read $config."

log "Reading the instance configuration from $config..."
source_paths=$(lookup_instance "$source_instance") ||
  fail "Instance $source_instance is not configured exactly once in $config."
mapfile -t source_fields <<< "$source_paths"
[[ ${#source_fields[@]} == 2 && -n ${source_fields[0]} && -n ${source_fields[1]} ]] ||
  fail "Instance $source_instance has an incomplete configuration."
source_bench=${source_fields[0]}
source_hash=${source_fields[1]}
for path in "$source_bench" "$source_hash"; do
  [[ $path == /* && $path != */ && $path != *$'\t'* && $path != *$'\n'* && $path != *$'\r'* ]] ||
    fail "Invalid path in the configuration of instance $source_instance: $path"
done
log "Source instance $source_instance uses $source_bench and $source_hash."

log "Target transfer directory requested: $target_tmp_dir."

log "Authenticating source sudo..."
sudo -v || fail "Source sudo authentication failed."
log "Resolving the source bench..."
store_path=$(sudo -n readlink -e -- "$source_bench") || store_path=""
[[ $store_path == /nix/store/* && $store_path != /nix/store/*/* && -d $store_path/apps/frappe ]] ||
  fail "Instance $source_instance does not point at a built bench."
log "Source bench resolves to $store_path."
log "Reading the source hash marker $source_hash..."
hash_contents=$(sudo -n cat -- "$source_hash" | base64 -w 0) || hash_contents=""
[[ -n $hash_contents ]] || fail "Cannot read the source hash marker $source_hash."

log "Collecting the Nix store closure of $store_path..."
closure=$(run_logged "Nix store closure query" nix-store --query --requisites "$store_path") || closure=""
[[ -n $closure ]] || fail "The source bench resolves to an empty store closure."
mapfile -t paths <<< "$closure"
log "Closure contains ${#paths[@]} store paths; measuring its size..."
closure_bytes=$(run_logged "closure size measurement" nix-store --query --size "${paths[@]}" |
  awk '{ total += $1 } END { printf "%.0f", total }') || closure_bytes=""
[[ $closure_bytes =~ ^[0-9]+$ && $closure_bytes -gt 0 ]] || fail "Could not measure the Nix store closure."
log "Closure size on disk: $(human_bytes "$closure_bytes")."

source_tmp_dir=${TMPDIR:-/tmp}
[[ -d $source_tmp_dir && -w $source_tmp_dir ]] ||
  fail "The local temporary directory $source_tmp_dir does not exist or is not writable."
read -r avail_kib < <(df -Pk -- "$source_tmp_dir" | awk 'NR == 2 { print $4 }')
[[ $avail_kib =~ ^[0-9]+$ ]] || fail "Could not determine the free space of $source_tmp_dir."
((avail_kib * 1024 >= closure_bytes)) ||
  fail "The local temporary directory needs $(human_bytes "$closure_bytes") free but has $(human_bytes $((avail_kib * 1024)))."

ssh_pid="" ssh_in="" ssh_out="" ssh_reader_pid="" archive="" stage_file="" remote_partial=0
stop_ssh() {
  if [[ -n $ssh_in ]]; then
    exec {ssh_in}>&- || :
    ssh_in=""
  fi
  if [[ -n $ssh_out ]]; then
    exec {ssh_out}<&- || :
    ssh_out=""
  fi
  if [[ -n $ssh_pid ]]; then
    kill "$ssh_pid" 2>/dev/null || :
    wait "$ssh_pid" 2>/dev/null || :
    ssh_pid=""
  fi
  if [[ -n $ssh_reader_pid ]]; then
    kill "$ssh_reader_pid" 2>/dev/null || :
    wait "$ssh_reader_pid" 2>/dev/null || :
    ssh_reader_pid=""
  fi
}
cleanup() {
  local exit_status=$?
  trap - EXIT
  if [[ -n $child_pid ]]; then
    kill -TERM -- "-$child_pid" "$child_pid" 2>/dev/null || :
    wait "$child_pid" 2>/dev/null || :
    child_pid=""
  fi
  stop_ssh
  if [[ -n $archive ]]; then
    rm -f -- "$archive" || exit_status=1
    archive=""
  fi
  if ((remote_partial)) && [[ -n $stage_file ]]; then
    log "The partial archive $stage_file was kept on $host; the next run resumes from it."
  fi
  exit "$exit_status"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

log "Creating the local export archive in $source_tmp_dir..."
archive=$(mktemp -- "$source_tmp_dir/my-frappe-helper.XXXXXX") || fail "Could not create the local export archive in $source_tmp_dir."
export_archive() {
  nix-store --export "${paths[@]}" > "$archive"
}
run_growing_file "Nix export" "$archive" "$closure_bytes" export_archive || fail "Could not create the export archive."
archive_size=$(stat -c '%s' -- "$archive") || fail "Could not read the export archive size."
[[ $archive_size =~ ^[0-9]+$ && $archive_size -gt 0 ]] || fail "The export archive is empty."
log "Export archive ready: $(human_bytes "$archive_size")."

log "Computing the SHA-256 checksum of the export archive..."
checksum_archive() {
  sha256sum < "$archive"
}
archive_sha=$(run_reading_stdin "checksum computation" "$archive_size" checksum_archive | cut -d ' ' -f 1) ||
  fail "Could not compute the export archive checksum."
[[ $archive_sha =~ ^[a-f0-9]{64}$ ]] || fail "Invalid export archive checksum."
log "Export archive checksum: $archive_sha."

cache_key=$(printf '%s\n%s\n%s\n' "$host" "$target_instance" "$store_path" | sha256sum | cut -d ' ' -f 1)
target_tmp_dir_payload=$(printf '%s' "$target_tmp_dir" | base64 -w 0)
receiver=$(base64 -w 0 < "$(command -v my-frappe-helper-receive-bench)")
remote_script=$(cat <<'REMOTE'
set -euo pipefail
umask 077
cache_key=$1 expected_size=$2 target_tmp_dir_input=$3
[[ $cache_key =~ ^[[:xdigit:]]{64}$ && $expected_size =~ ^[0-9]+$ ]] || exit 1
printf 'CONNECTED\n'
case "$target_tmp_dir_input" in
  "~") target_tmp_dir=$HOME ;;
  "~/"*)
    [[ $HOME == /* ]] || { echo "Target HOME is not an absolute path." >&2; exit 1; }
    target_tmp_dir="$HOME/$(printf '%s' "$target_tmp_dir_input" | cut -c 3-)"
    ;;
  /*) target_tmp_dir=$target_tmp_dir_input ;;
  *) echo "Target temporary directory must be absolute or start with ~/." >&2; exit 1 ;;
esac
[[ $target_tmp_dir != "/" && $target_tmp_dir != *//* && $target_tmp_dir != *$'\n'* && $target_tmp_dir != *$'\r'* ]] ||
  { echo "Invalid target temporary directory." >&2; exit 1; }
case "$target_tmp_dir/" in
  */../*|*/./*) echo "Dot path components are not allowed in the target temporary directory." >&2; exit 1 ;;
esac
mkdir -p -- "$target_tmp_dir" || { echo "Could not create target temporary directory $target_tmp_dir." >&2; exit 1; }
target_tmp_dir=$(realpath -e -- "$target_tmp_dir") || exit 1
[[ -d $target_tmp_dir && ! -L $target_tmp_dir ]] || exit 1
read -r dir_owner dir_mode < <(stat -c '%u %a' -- "$target_tmp_dir") || exit 1
[[ $dir_owner == "$UID" ]] || { echo "Target temporary directory is not owned by the SSH user: $target_tmp_dir." >&2; exit 1; }
(( (8#$dir_mode & 022) == 0 )) || { echo "Target temporary directory must not be group- or world-writable: $target_tmp_dir." >&2; exit 1; }
stage_file="$target_tmp_dir/$cache_key.export"
[[ ! -L $stage_file && ( ! -e $stage_file || -f $stage_file ) ]] || exit 1
stage_size=0
if [[ -f $stage_file ]]; then
  stage_size=$(stat -c '%s' -- "$stage_file") || exit 1
  if ((stage_size > expected_size)); then
    : > "$stage_file" || exit 1
    stage_size=0
  fi
fi
printf 'STAGE_FILE=%s\n' "$stage_file"
printf 'STAGE_SIZE=%s\n' "$stage_size"
head -n 1 | sudo -S -p "" -v || exit 1
printf 'READY\n'
IFS= read -r cmd || exit 1
exec bash -c "$cmd"
REMOTE
)
remote_payload=$(printf '%s' "$remote_script" | base64 -w 0)
remote="bash -c 'eval \"\$(printf %s $remote_payload | base64 -d)\"' _ $cache_key $archive_size $target_tmp_dir_payload"

log "Connecting to $host..."
coproc TRANSFER { exec ssh -T -o BatchMode=yes -o ConnectTimeout=10 "$host" "$remote"; }
ssh_pid=$TRANSFER_PID
exec {ssh_in}>&"${TRANSFER[1]}" {ssh_out}<&"${TRANSFER[0]}"
eval "exec ${TRANSFER[1]}>&- ${TRANSFER[0]}<&-"

connected=0
while IFS= read -r -t 15 line <&"$ssh_out"; do
  if [[ $line == CONNECTED ]]; then
    connected=1
    break
  fi
done
if ((connected == 0)); then
  stop_ssh
  fail "Could not establish an SSH session with $host."
fi

IFS= read -r stage_line <&"$ssh_out" || { stop_ssh; fail "Could not read the target staging path from $host."; }
stage_file=${stage_line#STAGE_FILE=}
[[ $stage_line == STAGE_FILE=* && $stage_file == /* && $stage_file == */"$cache_key".export &&
   $stage_file != *//* && $stage_file != *$'\t'* && $stage_file != *$'\r'* ]] ||
  { stop_ssh; fail "Invalid target staging path: $stage_line"; }
log "Target staging directory ready: ${stage_file%/*}."
IFS= read -r stage_line <&"$ssh_out" || { stop_ssh; fail "Could not read the target staging size from $host."; }
stage_size=${stage_line#STAGE_SIZE=}
[[ $stage_line == STAGE_SIZE=* && $stage_size =~ ^[0-9]+$ ]] ||
  { stop_ssh; fail "Invalid target staging size: $stage_line"; }
if ((stage_size > 0)); then
  log "Target staging file $stage_file holds $(human_bytes "$stage_size") of $(human_bytes "$archive_size"); rsync resumes from there."
else
  log "Target staging file $stage_file is empty; the transfer starts at the beginning."
fi

push_archive() {
  rsync --append-verify --protect-args --times --perms --chmod=F600 --human-readable \
    --info=progress2 --stats --timeout=120 \
    -e "ssh -T -o BatchMode=yes -o ConnectTimeout=10" \
    -- "$archive" "$host:$stage_file" >&2
}
remote_partial=1
run_logged "rsync transfer to $host" push_archive || fail "The rsync transfer to $host did not complete."
log "rsync transfer finished; the target holds $(human_bytes "$archive_size")."

log "Authenticating target sudo..."
IFS= read -r -s -p "Target sudo password for $host: " target_password </dev/tty
printf '\n' >/dev/tty
printf '%s\n' "$target_password" >&"$ssh_in"
unset target_password

ready=0
while IFS= read -r -t 60 line <&"$ssh_out"; do
  if [[ $line == READY ]]; then
    ready=1
    break
  fi
done
if ((ready == 0)); then
  stop_ssh
  fail "Target sudo authentication failed or timed out."
fi
log "Target sudo authenticated; asking $host to verify and import the archive..."

receiver_command="printf %s '$receiver' | base64 -d | sudo -n bash -s --"
for arg in "$target_instance" "$store_path" "$hash_contents" "$stage_file" "$archive_size" "$archive_sha"; do
  printf -v quoted_arg '%q' "$arg"
  receiver_command+=" $quoted_arg"
done

cat <&"$ssh_out" >&2 &
ssh_reader_pid=$!
exec {ssh_out}<&-
ssh_out=""
status=0
printf '%s\n' "$receiver_command" >&"$ssh_in" || status=1
exec {ssh_in}>&-
ssh_in=""
log "Waiting for the target checksum check, import, and GC-root registration; details arrive from $host."
if wait "$ssh_pid"; then
  ssh_status=0
else
  ssh_status=$?
fi
ssh_pid=""
if wait "$ssh_reader_pid"; then
  reader_status=0
else
  reader_status=$?
fi
ssh_reader_pid=""
((status == 0)) || echo "Could not send the import command to $host" >&2
((reader_status == 0)) || status=1
((ssh_status == 0)) || status=1
((status == 0)) || fail "The target import failed."
remote_partial=0
stage_file=""
rm -f -- "$archive"
archive=""
log "Bench transfer complete; the local export archive was removed."
\t'* && $target_tmp_dir != *//* ]] ||
  fail "Invalid --target-tmp-dir value; it must not have a trailing slash or repeated separators."
case "$target_tmp_dir/" in
  */../*|*/./*) fail "Invalid --target-tmp-dir value; dot path components are not allowed." ;;
esac
[[ -r $config ]] || fail "Cannot read $config."

log "Reading the instance configuration from $config..."
source_paths=$(lookup_instance "$source_instance") ||
  fail "Instance $source_instance is not configured exactly once in $config."
mapfile -t source_fields <<< "$source_paths"
[[ ${#source_fields[@]} == 2 && -n ${source_fields[0]} && -n ${source_fields[1]} ]] ||
  fail "Instance $source_instance has an incomplete configuration."
source_bench=${source_fields[0]}
source_hash=${source_fields[1]}
for path in "$source_bench" "$source_hash"; do
  [[ $path == /* && $path != */ && $path != *$'\t'* && $path != *$'\n'* && $path != *$'\r'* ]] ||
    fail "Invalid path in the configuration of instance $source_instance: $path"
done
log "Source instance $source_instance uses $source_bench and $source_hash."

log "Target transfer directory requested: $target_tmp_dir."

log "Authenticating source sudo..."
sudo -v || fail "Source sudo authentication failed."
log "Resolving the source bench..."
store_path=$(sudo -n readlink -e -- "$source_bench") || store_path=""
[[ $store_path == /nix/store/* && $store_path != /nix/store/*/* && -d $store_path/apps/frappe ]] ||
  fail "Instance $source_instance does not point at a built bench."
log "Source bench resolves to $store_path."
log "Reading the source hash marker $source_hash..."
hash_contents=$(sudo -n cat -- "$source_hash" | base64 -w 0) || hash_contents=""
[[ -n $hash_contents ]] || fail "Cannot read the source hash marker $source_hash."

log "Collecting the Nix store closure of $store_path..."
closure=$(run_logged "Nix store closure query" nix-store --query --requisites "$store_path") || closure=""
[[ -n $closure ]] || fail "The source bench resolves to an empty store closure."
mapfile -t paths <<< "$closure"
log "Closure contains ${#paths[@]} store paths; measuring its size..."
closure_bytes=$(run_logged "closure size measurement" nix-store --query --size "${paths[@]}" |
  awk '{ total += $1 } END { printf "%.0f", total }') || closure_bytes=""
[[ $closure_bytes =~ ^[0-9]+$ && $closure_bytes -gt 0 ]] || fail "Could not measure the Nix store closure."
log "Closure size on disk: $(human_bytes "$closure_bytes")."

source_tmp_dir=${TMPDIR:-/tmp}
[[ -d $source_tmp_dir && -w $source_tmp_dir ]] ||
  fail "The local temporary directory $source_tmp_dir does not exist or is not writable."
read -r avail_kib < <(df -Pk -- "$source_tmp_dir" | awk 'NR == 2 { print $4 }')
[[ $avail_kib =~ ^[0-9]+$ ]] || fail "Could not determine the free space of $source_tmp_dir."
((avail_kib * 1024 >= closure_bytes)) ||
  fail "The local temporary directory needs $(human_bytes "$closure_bytes") free but has $(human_bytes $((avail_kib * 1024)))."

ssh_pid="" ssh_in="" ssh_out="" ssh_reader_pid="" archive="" stage_file="" remote_partial=0
stop_ssh() {
  if [[ -n $ssh_in ]]; then
    exec {ssh_in}>&- || :
    ssh_in=""
  fi
  if [[ -n $ssh_out ]]; then
    exec {ssh_out}<&- || :
    ssh_out=""
  fi
  if [[ -n $ssh_pid ]]; then
    kill "$ssh_pid" 2>/dev/null || :
    wait "$ssh_pid" 2>/dev/null || :
    ssh_pid=""
  fi
  if [[ -n $ssh_reader_pid ]]; then
    kill "$ssh_reader_pid" 2>/dev/null || :
    wait "$ssh_reader_pid" 2>/dev/null || :
    ssh_reader_pid=""
  fi
}
cleanup() {
  local exit_status=$?
  trap - EXIT
  if [[ -n $child_pid ]]; then
    kill -TERM -- "-$child_pid" "$child_pid" 2>/dev/null || :
    wait "$child_pid" 2>/dev/null || :
    child_pid=""
  fi
  stop_ssh
  if [[ -n $archive ]]; then
    rm -f -- "$archive" || exit_status=1
    archive=""
  fi
  if ((remote_partial)) && [[ -n $stage_file ]]; then
    log "The partial archive $stage_file was kept on $host; the next run resumes from it."
  fi
  exit "$exit_status"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

log "Creating the local export archive in $source_tmp_dir..."
archive=$(mktemp -- "$source_tmp_dir/my-frappe-helper.XXXXXX") || fail "Could not create the local export archive in $source_tmp_dir."
export_archive() {
  nix-store --export "${paths[@]}" > "$archive"
}
run_growing_file "Nix export" "$archive" "$closure_bytes" export_archive || fail "Could not create the export archive."
archive_size=$(stat -c '%s' -- "$archive") || fail "Could not read the export archive size."
[[ $archive_size =~ ^[0-9]+$ && $archive_size -gt 0 ]] || fail "The export archive is empty."
log "Export archive ready: $(human_bytes "$archive_size")."

log "Computing the SHA-256 checksum of the export archive..."
checksum_archive() {
  sha256sum < "$archive"
}
archive_sha=$(run_reading_stdin "checksum computation" "$archive_size" checksum_archive | cut -d ' ' -f 1) ||
  fail "Could not compute the export archive checksum."
[[ $archive_sha =~ ^[a-f0-9]{64}$ ]] || fail "Invalid export archive checksum."
log "Export archive checksum: $archive_sha."

cache_key=$(printf '%s\n%s\n%s\n' "$host" "$target_instance" "$store_path" | sha256sum | cut -d ' ' -f 1)
target_tmp_dir_payload=$(printf '%s' "$target_tmp_dir" | base64 -w 0)
receiver=$(base64 -w 0 < "$(command -v my-frappe-helper-receive-bench)")
remote_script=$(cat <<'REMOTE'
set -euo pipefail
umask 077
cache_key=$1 expected_size=$2 target_tmp_dir_input=$3
[[ $cache_key =~ ^[[:xdigit:]]{64}$ && $expected_size =~ ^[0-9]+$ ]] || exit 1
printf 'CONNECTED\n'
case "$target_tmp_dir_input" in
  "~") target_tmp_dir=$HOME ;;
  "~/"*)
    [[ $HOME == /* ]] || { echo "Target HOME is not an absolute path." >&2; exit 1; }
    target_tmp_dir="$HOME/$(printf '%s' "$target_tmp_dir_input" | cut -c 3-)"
    ;;
  /*) target_tmp_dir=$target_tmp_dir_input ;;
  *) echo "Target temporary directory must be absolute or start with ~/." >&2; exit 1 ;;
esac
[[ $target_tmp_dir != "/" && $target_tmp_dir != *//* && $target_tmp_dir != *$'\n'* && $target_tmp_dir != *$'\r'* ]] ||
  { echo "Invalid target temporary directory." >&2; exit 1; }
case "$target_tmp_dir/" in
  */../*|*/./*) echo "Dot path components are not allowed in the target temporary directory." >&2; exit 1 ;;
esac
mkdir -p -- "$target_tmp_dir" || { echo "Could not create target temporary directory $target_tmp_dir." >&2; exit 1; }
target_tmp_dir=$(realpath -e -- "$target_tmp_dir") || exit 1
[[ -d $target_tmp_dir && ! -L $target_tmp_dir ]] || exit 1
read -r dir_owner dir_mode < <(stat -c '%u %a' -- "$target_tmp_dir") || exit 1
[[ $dir_owner == "$UID" ]] || { echo "Target temporary directory is not owned by the SSH user: $target_tmp_dir." >&2; exit 1; }
(( (8#$dir_mode & 022) == 0 )) || { echo "Target temporary directory must not be group- or world-writable: $target_tmp_dir." >&2; exit 1; }
stage_file="$target_tmp_dir/$cache_key.export"
[[ ! -L $stage_file && ( ! -e $stage_file || -f $stage_file ) ]] || exit 1
stage_size=0
if [[ -f $stage_file ]]; then
  stage_size=$(stat -c '%s' -- "$stage_file") || exit 1
  if ((stage_size > expected_size)); then
    : > "$stage_file" || exit 1
    stage_size=0
  fi
fi
printf 'STAGE_FILE=%s\n' "$stage_file"
printf 'STAGE_SIZE=%s\n' "$stage_size"
head -n 1 | sudo -S -p "" -v || exit 1
printf 'READY\n'
IFS= read -r cmd || exit 1
exec bash -c "$cmd"
REMOTE
)
remote_payload=$(printf '%s' "$remote_script" | base64 -w 0)
remote="bash -c 'eval \"\$(printf %s $remote_payload | base64 -d)\"' _ $cache_key $archive_size $target_tmp_dir_payload"

log "Connecting to $host..."
coproc TRANSFER { exec ssh -T -o BatchMode=yes -o ConnectTimeout=10 "$host" "$remote"; }
ssh_pid=$TRANSFER_PID
exec {ssh_in}>&"${TRANSFER[1]}" {ssh_out}<&"${TRANSFER[0]}"
eval "exec ${TRANSFER[1]}>&- ${TRANSFER[0]}<&-"

connected=0
while IFS= read -r -t 15 line <&"$ssh_out"; do
  if [[ $line == CONNECTED ]]; then
    connected=1
    break
  fi
done
if ((connected == 0)); then
  stop_ssh
  fail "Could not establish an SSH session with $host."
fi

IFS= read -r stage_line <&"$ssh_out" || { stop_ssh; fail "Could not read the target staging path from $host."; }
stage_file=${stage_line#STAGE_FILE=}
[[ $stage_line == STAGE_FILE=* && $stage_file == /* && $stage_file == */"$cache_key".export &&
   $stage_file != *//* && $stage_file != *$'\t'* && $stage_file != *$'\r'* ]] ||
  { stop_ssh; fail "Invalid target staging path: $stage_line"; }
log "Target staging directory ready: ${stage_file%/*}."
IFS= read -r stage_line <&"$ssh_out" || { stop_ssh; fail "Could not read the target staging size from $host."; }
stage_size=${stage_line#STAGE_SIZE=}
[[ $stage_line == STAGE_SIZE=* && $stage_size =~ ^[0-9]+$ ]] ||
  { stop_ssh; fail "Invalid target staging size: $stage_line"; }
if ((stage_size > 0)); then
  log "Target staging file $stage_file holds $(human_bytes "$stage_size") of $(human_bytes "$archive_size"); rsync resumes from there."
else
  log "Target staging file $stage_file is empty; the transfer starts at the beginning."
fi

push_archive() {
  rsync --append-verify --protect-args --times --perms --chmod=F600 --human-readable \
    --info=progress2 --stats --timeout=120 \
    -e "ssh -T -o BatchMode=yes -o ConnectTimeout=10" \
    -- "$archive" "$host:$stage_file" >&2
}
remote_partial=1
run_logged "rsync transfer to $host" push_archive || fail "The rsync transfer to $host did not complete."
log "rsync transfer finished; the target holds $(human_bytes "$archive_size")."

log "Authenticating target sudo..."
IFS= read -r -s -p "Target sudo password for $host: " target_password </dev/tty
printf '\n' >/dev/tty
printf '%s\n' "$target_password" >&"$ssh_in"
unset target_password

ready=0
while IFS= read -r -t 60 line <&"$ssh_out"; do
  if [[ $line == READY ]]; then
    ready=1
    break
  fi
done
if ((ready == 0)); then
  stop_ssh
  fail "Target sudo authentication failed or timed out."
fi
log "Target sudo authenticated; asking $host to verify and import the archive..."

receiver_command="printf %s '$receiver' | base64 -d | sudo -n bash -s --"
for arg in "$target_instance" "$store_path" "$hash_contents" "$stage_file" "$archive_size" "$archive_sha"; do
  printf -v quoted_arg '%q' "$arg"
  receiver_command+=" $quoted_arg"
done

cat <&"$ssh_out" >&2 &
ssh_reader_pid=$!
exec {ssh_out}<&-
ssh_out=""
status=0
printf '%s\n' "$receiver_command" >&"$ssh_in" || status=1
exec {ssh_in}>&-
ssh_in=""
log "Waiting for the target checksum check, import, and GC-root registration; details arrive from $host."
if wait "$ssh_pid"; then
  ssh_status=0
else
  ssh_status=$?
fi
ssh_pid=""
if wait "$ssh_reader_pid"; then
  reader_status=0
else
  reader_status=$?
fi
ssh_reader_pid=""
((status == 0)) || echo "Could not send the import command to $host" >&2
((reader_status == 0)) || status=1
((ssh_status == 0)) || status=1
((status == 0)) || fail "The target import failed."
remote_partial=0
stage_file=""
rm -f -- "$archive"
archive=""
log "Bench transfer complete; the local export archive was removed."
