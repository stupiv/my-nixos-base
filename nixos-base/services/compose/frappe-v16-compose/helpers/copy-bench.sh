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
declare -A seen=()

while (($#)); do
  case "$1" in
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

grep -qxF "$source_bench"$'\t'"$source_hash" /etc/my-frappe-helper/bench-targets.conf || { echo "Source paths do not match a configured instance" >&2; exit 1; }
sudo -v || { echo "Source sudo authentication failed" >&2; exit 1; }
store_path=$(sudo -n readlink -e -- "$source_bench") || store_path=""
[[ $store_path == /nix/store/* && $store_path != /nix/store/*/* && -d $store_path/apps/frappe ]] || { echo "Invalid source bench" >&2; exit 1; }
hash_contents=$(sudo -n cat -- "$source_hash" | base64 -w 0) || hash_contents=""
[[ -n $hash_contents ]] || { echo "Cannot read source hash marker" >&2; exit 1; }
closure=$(nix-store --query --requisites "$store_path") || closure=""
[[ -n $closure ]] || { echo "Empty store closure" >&2; exit 1; }
mapfile -t paths <<< "$closure"
receiver=$(base64 -w 0 < "$(command -v my-frappe-helper-receive-bench)")
command="sudo -n -- bash -c \"\$(printf %s '$receiver' | base64 -d)\" --"
for arg in "$target_bench" "$target_hash" "$store_path" "$hash_contents"; do
  arg=${arg//\'/\'\\\'\'}
  command+=" '$arg'"
done
remote=$(cat <<'REMOTE'
printf 'CONNECTED\\n'
head -n 1 | sudo -S -p "" -v || exit 1
printf 'READY\\n'
IFS= read -r cmd || exit 1
eval "$cmd"
result=$?
exit "$result"
REMOTE
)
coproc TRANSFER { ssh -T -o BatchMode=yes -o ConnectTimeout=10 "$host" "$remote"; }
ssh_pid=$TRANSFER_PID
exec {ssh_in}>&"${TRANSFER[1]}" {ssh_out}<&"${TRANSFER[0]}"
eval "exec ${TRANSFER[1]}>&- ${TRANSFER[0]}<&-"
connected=0
while IFS= read -r line <&"$ssh_out"; do
  if [[ $line == CONNECTED ]]; then
    connected=1
    break
  fi
done
if ((connected == 0)); then
  wait "$ssh_pid" || :
  echo "Could not establish SSH connection to $host" >&2
  exit 1
fi
terminal_settings=$(stty -g </dev/tty)
trap 'stty "$terminal_settings" </dev/tty' EXIT
stty -echo </dev/tty
printf 'Target sudo password for %s: ' "$host" >&2
head -n 1 </dev/tty >&"$ssh_in"
stty "$terminal_settings" </dev/tty
trap - EXIT
printf '\\n' >&2
ready=0
while IFS= read -r line <&"$ssh_out"; do
  if [[ $line == READY ]]; then
    ready=1
    break
  fi
done
((ready == 1)) || { wait "$ssh_pid" || :; echo "Target sudo authentication failed" >&2; exit 1; }
status=0
if printf '%s\\n' "$command" >&"$ssh_in"; then
  nix-store --export "${paths[@]}" >&"$ssh_in" || status=1
else
  status=1
fi
exec {ssh_in}>&-
cat <&"$ssh_out" || status=1
if wait "$ssh_pid"; then
  :
else
  status=1
fi
((status == 0)) || { echo "Bench transfer failed" >&2; exit 1; }
echo "Bench transfer complete" >&2
