#!/usr/bin/env bash
set -euo pipefail
umask 077
cache_key=$1 expected_size=$2 target_tmp_dir=$3
[[ $cache_key =~ ^[[:xdigit:]]{64}$ && $expected_size =~ ^[0-9]+$ && $target_tmp_dir == /* ]] || exit 1
printf 'CONNECTED\n'
[[ $target_tmp_dir != "/" && $target_tmp_dir != *//* && $target_tmp_dir != *$'\n'* &&
   $target_tmp_dir != *$'\r'* && $target_tmp_dir != *$'\t'* ]] ||
  { echo "Invalid target temporary directory." >&2; exit 1; }
case "$target_tmp_dir/" in
  */../*|*/./*) echo "Dot path components are not allowed in the target temporary directory." >&2; exit 1 ;;
esac
mkdir -p -- "$target_tmp_dir" || { echo "Could not create target temporary directory $target_tmp_dir." >&2; exit 1; }
resolved_target_tmp_dir=$(realpath -e -- "$target_tmp_dir") || exit 1
[[ $resolved_target_tmp_dir == "$target_tmp_dir" && -d $target_tmp_dir && ! -L $target_tmp_dir ]] || exit 1
read -r dir_owner dir_mode < <(stat -c '%u %a' -- "$target_tmp_dir") || exit 1
[[ $dir_owner == "$UID" ]] || { echo "Target temporary directory is not owned by the SSH user: $target_tmp_dir." >&2; exit 1; }
(( (8#$dir_mode & 022) == 0 && (8#$dir_mode & 0700) == 0700 )) || { echo "Target temporary directory must not be group- or world-writable: $target_tmp_dir." >&2; exit 1; }
stage_file="$target_tmp_dir/$cache_key.export"
[[ ! -L $stage_file && ( ! -e $stage_file || -f $stage_file ) ]] || exit 1
stage_size=0
if [[ -f $stage_file ]]; then
  stage_status=$(stat -c '%u %a %h %s' -- "$stage_file") || exit 1
  read -r stage_owner stage_mode stage_links stage_size <<< "$stage_status"
  [[ $stage_owner == "$UID" && $stage_links == 1 ]] &&
    (( (8#$stage_mode & 077) == 0 && (8#$stage_mode & 0200) != 0 && (8#$stage_mode & 0400) != 0 && (8#$stage_mode & 0111) == 0 )) ||
    { echo "Unsafe existing transfer archive ownership or permissions: $stage_file." >&2; exit 1; }
  if ((stage_size > expected_size)); then
    : > "$stage_file" || exit 1
    stage_size=0
  fi
fi
printf 'STAGE_FILE=%s\n' "$stage_file"
printf 'STAGE_SIZE=%s\n' "$stage_size"
printf 'TARGET_UID=%s\n' "$UID"
head -n 1 | sudo -S -p "" -v || exit 1
(
  while sleep 60; do
    sudo -n -v >/dev/null 2>&1 || exit 1
  done
) </dev/null >/dev/null 2>&1 &
sudo_keepalive_pid=$!
trap 'kill "$sudo_keepalive_pid" 2>/dev/null || :' EXIT
printf 'READY\n'
IFS= read -r preflight_cmd || exit 1
bash -c "$preflight_cmd" 1>&2 || exit 1
printf 'PREFLIGHT_READY\n'
IFS= read -r cmd || exit 1
kill "$sudo_keepalive_pid" 2>/dev/null || :
trap - EXIT
exec bash -c "$cmd"
