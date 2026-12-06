#!/usr/bin/env bash
set -euo pipefail
umask 077
[[ $# -eq 0 ]] || { echo "Expected no arguments." >&2; exit 1; }
printf 'CONNECTED\n'
IFS= read -r sudo_password || exit 1
sudo -S -p "" -v <<< "$sudo_password" || exit 1
printf 'READY\n'
IFS= read -r preflight_cmd || exit 1
bash -c "$preflight_cmd" <<< "$sudo_password" 1>&2 || exit 1
printf 'PREFLIGHT_READY\n'
IFS= read -r cmd || exit 1
exec bash -c "$cmd" <<< "$sudo_password"
