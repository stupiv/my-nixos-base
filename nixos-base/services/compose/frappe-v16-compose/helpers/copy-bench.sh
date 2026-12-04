umask 077
host="" source_bench="" source_hash="" target_bench="" target_hash=""
while (($#)); do
  [[ $# -ge 2 ]] || { echo "Missing option value" >&2; exit 1; }
  case "$1" in
    --target-host) host=$2 ;;
    --host-bench-dir) source_bench=$2 ;;
    --host-bench-hash-path) source_hash=$2 ;;
    --target-bench-dir) target_bench=$2 ;;
    --target-bench-hash-path) target_hash=$2 ;;
    *) echo "Unknown option: $1" >&2; exit 1 ;;
  esac
  shift 2
done
[[ $EUID -ne 0 && -n $host && $host != -* && $host != *[[:space:]]* && $host != *://* && -n $source_bench && -n $source_hash && -n $target_bench && -n $target_hash ]] || { echo "Run as a normal user with all five options." >&2; exit 1; }
[[ $target_bench != *$'\n'* && $target_hash != *$'\n'* && $target_bench != *$'\r'* && $target_hash != *$'\r'* ]] || { echo "Invalid target path" >&2; exit 1; }
jq -e --arg bench "$source_bench" --arg hash "$source_hash" 'any(.[]; .benchDir == $bench and .benchHashPath == $hash)' /etc/my-frappe-helper/bench-targets.json >/dev/null || { echo "Source paths do not match a configured instance" >&2; exit 1; }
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
head -n 1 | sudo -S -p "" -v || exit 1
printf 'READY\n'
IFS= read -r cmd || exit 1
eval "$cmd"
result=$?
exit "$result"
REMOTE
)
coproc TRANSFER { ssh -T -o BatchMode=yes "$host" "$remote"; }
ssh_pid=$TRANSFER_PID
exec 8>&"${TRANSFER[1]}" 9<&"${TRANSFER[0]}"
eval "exec ${TRANSFER[1]}>&- ${TRANSFER[0]}<&-"
terminal_settings=$(stty -g </dev/tty)
trap 'stty "$terminal_settings" </dev/tty' EXIT
stty -echo </dev/tty
printf 'Target sudo password for %s: ' "$host" >&2
head -n 1 </dev/tty >&8
stty "$terminal_settings" </dev/tty
trap - EXIT
printf '\n' >&2
ready=0
while IFS= read -r line <&9; do
  if [[ $line == READY ]]; then
    ready=1
    break
  fi
done
((ready == 1)) || { echo "Target sudo authentication failed" >&2; exit 1; }
status=0
printf '%s\n' "$command" >&8 || status=1
nix-store --export "${paths[@]}" >&8 || status=1
exec 8>&-
cat <&9 || status=1
if ! wait "$ssh_pid"; then
  ssh_status=$?
  ((ssh_status == 127)) || status=1
fi
((status == 0)) || { echo "Bench transfer failed" >&2; exit 1; }
echo "Bench transfer complete" >&2
