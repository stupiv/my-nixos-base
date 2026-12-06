#!/usr/bin/env bash
set -euo pipefail
umask 077

: "${preflight_instance_script:?preflight_instance_script is required}"
: "${preflight_target_script:?preflight_target_script is required}"
: "${transfer_session_script:?transfer_session_script is required}"
: "${receive_bench_script:?receive_bench_script is required}"

usage() {
  cat <<'USAGE'
Usage:
  my-frappe-helper copy-bench \
    --host-instance NAME \
    --target-instance NAME \
    --target-host HOST

Copy a configured Frappe bench and its hash marker to another host.

Required options:
  --host-instance NAME
      Instance name configured on this host.
  --target-instance NAME
      Instance name configured on the target host.
  --target-host HOST
      SSH destination, such as user@host or an SSH config alias.

Other options:
  -h, --help
      Show this help and exit.

Run as a normal user, not root. The helper reads the source bench and hash
marker, copies the Nix store closure directly to the target with nix copy,
and asks for the target sudo password before privileged target preflight.
The SSH user must be trusted by the target Nix daemon. SSH key authentication
and a trusted host key must already be configured.
USAGE
}

fail() {
  printf 'Error: %s\n' "$1" >&2
  exit 2
}

config=/etc/my-frappe-helper/bench-targets.conf
progress_interval=15
child_pid=""
host="" source_instance="" target_instance=""
ssh_pid="" ssh_in="" ssh_out="" ssh_reader_pid=""
copy_started=0 copy_complete=0 finalization_complete=0
operation="argument validation"
interrupted_signal=""
declare -A seen=()

log() {
  printf '%s %s\n' "$(date +%H:%M:%S)" "$*" >&2
}

run_logged() {
  local label=$1 start=$SECONDS pid status=0 elapsed=0 reported=0
  shift
  operation=$label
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
  trap - EXIT HUP INT TERM
  if [[ -n $interrupted_signal ]]; then
    log "The operation was interrupted during $operation by $interrupted_signal (exit $exit_status)."
  elif ((exit_status != 0)); then
    log "Failed during $operation (exit $exit_status)."
  fi
  if [[ -n $child_pid ]]; then
    kill -TERM -- "-$child_pid" "$child_pid" 2>/dev/null || :
    wait "$child_pid" 2>/dev/null || :
    child_pid=""
  fi
  stop_ssh
  if ((exit_status != 0 && copy_started && !finalization_complete)); then
    if ((copy_complete)); then
      log "The closure is in the target store, but its GC root or hash marker may be incomplete; rerun copy-bench to finish."
    else
      log "The Nix store copy did not complete; completed paths remain on the target, and rerunning will retry missing paths."
    fi
  fi
  exit "$exit_status"
}

handle_signal() {
  interrupted_signal=$1
  exit "$2"
}

trap cleanup EXIT
trap 'handle_signal SIGHUP 129' HUP
trap 'handle_signal SIGINT 130' INT
trap 'handle_signal SIGTERM 143' TERM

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
    --target-host|--host-instance|--target-instance)
      option=$1
      (($# >= 2)) || fail "$option requires a value."
      [[ $2 != --* ]] || fail "$option requires a value; got another option instead."
      [[ -z ${seen[$option]+x} ]] || fail "$option was specified more than once."
      seen[$option]=1
      case "$option" in
        --target-host) host=$2 ;;
        --host-instance) source_instance=$2 ;;
        --target-instance) target_instance=$2 ;;
      esac
      shift 2
      ;;
    *)
      fail "Unknown option: $1 (use --help for usage)."
      ;;
  esac
done

for option in --host-instance --target-instance --target-host; do
  [[ -n ${seen[$option]+x} ]] || fail "Required option $option is missing (use --help for usage)."
done

[[ $EUID -ne 0 ]] || fail "Run this command as a normal user, not root."
[[ $host =~ ^[A-Za-z0-9_.@:-]+$ ]] || fail "Invalid --target-host value."
for value in "$source_instance" "$target_instance"; do
  [[ $value =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ ]] || fail "Invalid instance name: $value"
done
[[ -r $config ]] || fail "Cannot read $config."

log "Reading the source instance configuration from $config..."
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

target_preflight_payload=$(base64 -w 0 < "$preflight_instance_script")
target_preflight_remote="bash -c 'eval \"\$(printf %s $target_preflight_payload | base64 -d)\"' _ $target_instance"
run_logged "target instance preflight on $host" ssh -T -o BatchMode=yes -o ConnectTimeout=10 "$host" "$target_preflight_remote" ||
  fail "Target instance preflight failed on $host."

operation="source sudo authentication"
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

operation="target sudo authentication"
transfer_payload=$(base64 -w 0 < "$transfer_session_script")
remote="bash -c 'eval \"\$(printf %s $transfer_payload | base64 -d)\"' _"
log "Connecting to $host for target sudo authentication and preflight..."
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

operation="target sudo authentication"
log "Authenticating target sudo before Nix store copy..."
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

target_preflight_payload=$(base64 -w 0 < "$preflight_target_script")
preflight_command="sudo -S -p '' bash -c 'eval \"\$(printf %s $target_preflight_payload | base64 -d)\"' _"
for arg in "$target_instance" "$store_path"; do
  printf -v quoted_arg '%q' "$arg"
  preflight_command+=" $quoted_arg"
done
operation="target path and permission preflight"
log "Validating target paths and permissions before Nix store copy..."
printf '%s\n' "$preflight_command" >&"$ssh_in" ||
  { stop_ssh; fail "Could not request target preflight on $host."; }
preflight_ready=0
while IFS= read -r -t 120 line <&"$ssh_out"; do
  if [[ $line == PREFLIGHT_READY ]]; then
    preflight_ready=1
    break
  fi
done
if ((preflight_ready == 0)); then
  stop_ssh
  fail "Target path and permission preflight failed; no store paths were copied."
fi

log "The Nix store closure will be copied directly to $host with nix copy, and no local archive will be created."
copy_started=1
run_logged "Nix store copy to $host" nix copy --verbose --to "ssh://$host" "$store_path" ||
  fail "The Nix store copy to $host failed."
copy_complete=1

receiver=$(base64 -w 0 < "$receive_bench_script")
receiver_command="sudo -S -p '' bash -c 'eval \"\$(printf %s $receiver | base64 -d)\"' _"
for arg in "$target_instance" "$store_path" "$hash_contents"; do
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
operation="target bench finalization"
log "Waiting for target store verification, GC-root registration, and hash-marker installation..."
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
((status == 0)) || echo "Could not send target finalization command to $host" >&2
((reader_status == 0)) || status=1
((ssh_status == 0)) || status=1
((status == 0)) || fail "Target bench finalization failed."
finalization_complete=1
operation="completed"
log "Bench transfer complete."
