#!/usr/bin/env bash
set -euo pipefail
umask 077

usage() {
  cat <<'USAGE'
Usage:
  my-frappe-helper copy-bench \
    --host-bench-dir PATH \
    --host-bench-hash-path PATH \
    --target-bench-dir PATH \
    --target-bench-hash-path PATH \
    --target-host HOST

Copy a configured Frappe bench and its hash marker to another host.

Required options:
  --host-bench-dir PATH
      Source bench directory on this host.
  --host-bench-hash-path PATH
      Source bench hash marker on this host.
  --target-bench-dir PATH
      Destination bench directory on the target host.
  --target-bench-hash-path PATH
      Destination hash marker on the target host.
  --target-host HOST
      SSH destination, such as user@host or an SSH config alias.

Other options:
  -q, --quiet
      Suppress progress messages; errors and password prompts remain visible.
  -h, --help
      Show this help and exit.

Run as a normal user, not root. The helper authenticates source sudo,
then prompts for the target sudo password before transferring anything.
SSH key authentication and a trusted host key must already be configured.
USAGE
}

fail() {
  printf 'Error: %s\n' "$1" >&2
  exit 2
}

host="" source_bench="" source_hash="" target_bench="" target_hash=""
quiet=0
declare -A seen=()

log() {
  if ((quiet == 0)); then
    printf '%s\n' "$*" >&2
  fi
}

while (($#)); do
  case "$1" in
    -q|--quiet)
      quiet=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    --target-host|--host-bench-dir|--host-bench-hash-path|--target-bench-dir|--target-bench-hash-path)
      option=$1
      (($# >= 2)) || fail "$option requires a value."
      [[ $2 != --* ]] || fail "$option requires a value; got another option instead."
      [[ -z ${seen[$option]+x} ]] || fail "$option was specified more than once."
      seen[$option]=1
      case "$option" in
        --target-host) host=$2 ;;
        --host-bench-dir) source_bench=$2 ;;
        --host-bench-hash-path) source_hash=$2 ;;
        --target-bench-dir) target_bench=$2 ;;
        --target-bench-hash-path) target_hash=$2 ;;
      esac
      shift 2
      ;;
    *)
      fail "Unknown option: $1 (use --help for usage)."
      ;;
  esac
done

for option in \
  --target-host \
  --host-bench-dir \
  --host-bench-hash-path \
  --target-bench-dir \
  --target-bench-hash-path
do
  [[ -n ${seen[$option]+x} ]] || fail "Required option $option is missing (use --help for usage)."
done

[[ $EUID -ne 0 ]] || fail "Run this command as a normal user, not root."
[[ -n $host && $host != -* && $host != *[[:space:]]* && $host != *://* ]] || fail "Invalid --target-host value."
[[ $target_bench != *$'\n'* && $target_hash != *$'\n'* && $target_bench != *$'\r'* && $target_hash != *$'\r'* ]] || fail "Target paths must not contain newline characters."

log "Validating source bench configuration..."
grep -qxF "$source_bench"$'\t'"$source_hash" /etc/my-frappe-helper/bench-targets.conf || { echo "Source paths do not match a configured instance" >&2; exit 1; }
log "Authenticating source sudo..."
sudo -v || { echo "Source sudo authentication failed" >&2; exit 1; }
log "Resolving source bench..."
store_path=$(sudo -n readlink -e -- "$source_bench") || store_path=""
[[ $store_path == /nix/store/* && $store_path != /nix/store/*/* && -d $store_path/apps/frappe ]] || { echo "Invalid source bench" >&2; exit 1; }
log "Reading source hash marker..."
hash_contents=$(sudo -n cat -- "$source_hash" | base64 -w 0) || hash_contents=""
[[ -n $hash_contents ]] || { echo "Cannot read source hash marker" >&2; exit 1; }
log "Collecting Nix store closure..."
closure=$(nix-store --query --requisites "$store_path") || closure=""
[[ -n $closure ]] || { echo "Empty store closure" >&2; exit 1; }
mapfile -t paths <<< "$closure"
log "Found ${#paths[@]} store paths in the closure."
log "Measuring the closure size..."
closure_bytes=$(nix-store --query --size "${paths[@]}" | awk '{ total += $1 } END { printf "%.0f", total }') || closure_bytes=""
[[ $closure_bytes =~ ^[0-9]+$ ]] || fail "Could not measure the Nix store closure."
log "Closure size on disk: $(numfmt --to=iec-i --suffix=B "$closure_bytes")."
ssh_pid="" ssh_in="" ssh_out="" ssh_reader_pid="" archive_tmp=""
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
    wait "$ssh_reader_pid" 2>/dev/null || :
    ssh_reader_pid=""
  fi
}
cleanup() {
  local exit_status=$?
  trap - EXIT
  if [[ -n $archive_tmp ]]; then
    rm -f -- "$archive_tmp" || :
  fi
  stop_ssh
  exit "$exit_status"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

cache_dir="${XDG_CACHE_HOME:-$HOME/.cache}/my-frappe-helper/closures"
[[ $cache_dir == /* ]] || fail "The local cache directory must be absolute."
mkdir -p -m 0700 -- "$cache_dir"
[[ -d $cache_dir && ! -L $cache_dir ]] || fail "Unsafe local transfer cache directory."
chmod 0700 -- "$cache_dir"
cache_key=$(printf '%s\n%s\n%s\n%s' "$host" "$target_bench" "$target_hash" "$store_path" | sha256sum | cut -d ' ' -f 1)
archive="$cache_dir/$cache_key.export"
if [[ -e $archive || -L $archive ]]; then
  [[ -f $archive && ! -L $archive ]] || fail "Invalid cached transfer archive."
  log "Reusing the cached Nix export archive."
else
  log "Creating a resumable Nix export archive..."
  archive_tmp=$(mktemp -- "$cache_dir/$cache_key.XXXXXX")
  if ((quiet)); then
    nix-store --export "${paths[@]}" > "$archive_tmp" || fail "Could not create the Nix export archive."
  else
    nix-store --export "${paths[@]}" | dd bs=1M status=progress > "$archive_tmp" || fail "Could not create the Nix export archive."
  fi
  chmod 0600 -- "$archive_tmp"
  mv -f -- "$archive_tmp" "$archive"
  archive_tmp=""
fi
archive_size=$(stat -c '%s' -- "$archive") || fail "Could not read the cached archive size."
[[ $archive_size =~ ^[0-9]+$ && $archive_size -gt 0 ]] || fail "The cached Nix export archive is empty."
log "Nix export archive size: $(numfmt --to=iec-i --suffix=B "$archive_size")."

receiver=$(base64 -w 0 < "$(command -v my-frappe-helper-receive-bench)")
remote_script=$(cat <<'REMOTE'
set -euo pipefail
umask 077
cache_key=$1
quiet=$2
[[ $cache_key =~ ^[[:xdigit:]]{64}$ && ( $quiet == 0 || $quiet == 1 ) ]] || exit 1
printf 'CONNECTED\n'
head -n 1 | sudo -S -p "" -v || exit 1
stage_dir="/var/tmp/my-frappe-helper-$UID"
if [[ ! -e $stage_dir && ! -L $stage_dir ]]; then
  mkdir -m 0700 -- "$stage_dir" || exit 1
fi
[[ -d $stage_dir && ! -L $stage_dir ]] || exit 1
stage_owner=$(stat -c '%u' -- "$stage_dir") || exit 1
[[ $stage_owner == "$UID" ]] || exit 1
chmod 0700 -- "$stage_dir" || exit 1
stage_file="$stage_dir/$cache_key.export"
[[ ! -L $stage_file && ( ! -e $stage_file || -f $stage_file ) ]] || exit 1
printf 'READY\n'
stage_size=0
stage_hash=-
if [[ -f $stage_file ]]; then
  stage_size=$(stat -c '%s' -- "$stage_file") || exit 1
  if ((quiet)); then
    stage_hash=$(sha256sum -- "$stage_file" | cut -d ' ' -f 1) || exit 1
  else
    stage_hash=$(dd if="$stage_file" bs=1M status=progress | sha256sum | cut -d ' ' -f 1) || exit 1
  fi
fi
printf 'STAGE_FILE=%s\n' "$stage_file"
printf 'STAGE_SIZE=%s\n' "$stage_size"
printf 'STAGE_SHA256=%s\n' "$stage_hash"
IFS= read -r cmd || exit 1
if eval "$cmd"; then
  exit 0
else
  result=$?
  exit "$result"
fi
REMOTE
)
remote_payload=$(printf '%s' "$remote_script" | base64 -w 0)
remote="bash -c 'eval \"\$(printf %s $remote_payload | base64 -d)\"' _ $cache_key $quiet"
log "Establishing SSH session with $host..."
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
  echo "Could not establish SSH session with $host" >&2
  exit 1
fi

log "SSH session established; authenticating target sudo..."
IFS= read -r -s -p "Target sudo password for $host: " target_password </dev/tty
printf '\n' >/dev/tty
printf '%s\n' "$target_password" >&"$ssh_in"
unset target_password

log "Waiting for target sudo authentication..."
ready=0
while IFS= read -r -t 30 line <&"$ssh_out"; do
  if [[ $line == READY ]]; then
    ready=1
    break
  fi
done
if ((ready == 0)); then
  stop_ssh
  echo "Target sudo authentication failed or timed out" >&2
  exit 1
fi

log "Target sudo authenticated; inspecting any previous partial transfer..."
IFS= read -r -t 300 stage_line <&"$ssh_out" || fail "Could not read the target staging path."
stage_file=${stage_line#STAGE_FILE=}
[[ $stage_line == STAGE_FILE=* && $stage_file == /var/tmp/my-frappe-helper-[0-9]*/$cache_key.export ]] || fail "Invalid target staging path."
IFS= read -r -t 300 stage_line <&"$ssh_out" || fail "Could not read the target staging size."
stage_size=${stage_line#STAGE_SIZE=}
[[ $stage_line == STAGE_SIZE=* && $stage_size =~ ^[0-9]+$ ]] || fail "Invalid target staging size."
IFS= read -r -t 300 stage_line <&"$ssh_out" || fail "Could not read the target staging checksum."
stage_hash=${stage_line#STAGE_SHA256=}
[[ $stage_line == STAGE_SHA256=* && ( $stage_hash == - || $stage_hash =~ ^[[:xdigit:]]{64}$ ) ]] || fail "Invalid target staging checksum."

stage_offset=0
reset_stage=0
if ((stage_size <= archive_size)); then
  if ((stage_size == 0)); then
    stage_offset=0
  else
    log "Verifying the existing target-side partial archive..."
    if ((quiet)); then
      prefix_hash=$(head -c "$stage_size" -- "$archive" | sha256sum)
    else
      prefix_hash=$(head -c "$stage_size" -- "$archive" | dd bs=1M status=progress | sha256sum)
    fi
    prefix_hash=${prefix_hash%% *}
    if [[ $prefix_hash == "$stage_hash" ]]; then
      stage_offset=$stage_size
    else
      reset_stage=1
      log "The target partial archive does not match; restarting this transfer."
    fi
  fi
else
  reset_stage=1
  log "The target partial archive is larger than the source archive; restarting this transfer."
fi

remaining_bytes=$((archive_size - stage_offset))
log "Transferring $(numfmt --to=iec-i --suffix=B "$remaining_bytes") of $(numfmt --to=iec-i --suffix=B "$archive_size") to $host."
receiver_command="printf %s '$receiver' | base64 -d | sudo -n bash -s --"
for arg in "$target_bench" "$target_hash" "$store_path" "$hash_contents" "$quiet" "$stage_file"; do
  printf -v quoted_arg '%q' "$arg"
  receiver_command+=" $quoted_arg"
done
if ((reset_stage)); then
  transfer_command=": > '$stage_file' && cat >> '$stage_file' && $receiver_command"
else
  transfer_command="cat >> '$stage_file' && $receiver_command"
fi

cat <&"$ssh_out" >&2 &
ssh_reader_pid=$!
exec {ssh_out}<&-
ssh_out=""
status=0
if printf '%s\n' "$transfer_command" >&"$ssh_in"; then
  if ((quiet)); then
    tail -c "+$((stage_offset + 1))" -- "$archive" >&"$ssh_in" || status=1
  else
    tail -c "+$((stage_offset + 1))" -- "$archive" | dd bs=1M status=progress >&"$ssh_in" || status=1
  fi
else
  status=1
fi
log "Source transfer stream finished; waiting for target import and GC-root registration..."
exec {ssh_in}>&-
ssh_in=""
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
((reader_status == 0)) || status=1
((ssh_status == 0)) || status=1
if ((status == 0)); then
  rm -f -- "$archive"
  log "Bench transfer complete."
else
  log "Transfer did not complete; the source archive and target partial file were retained. Rerun the same command to resume."
  echo "Bench transfer failed" >&2
  exit 1
fi
