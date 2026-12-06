#!/usr/bin/env bash
set -euo pipefail
umask 077
[[ $EUID -eq 0 && $# -eq 6 ]] || { echo "Expected root and six target preflight arguments." >&2; exit 1; }
instance=$1 store=$2 archive=$3 expected_size=$4 transfer_uid=$5 target_tmp_dir=$6
config=/etc/my-frappe-helper/bench-targets.conf
[[ $instance =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ ]] || { echo "Invalid target instance name." >&2; exit 1; }
[[ $store == /nix/store/* && $store != /nix/store/*/* ]] || { echo "Invalid target store path." >&2; exit 1; }
[[ $expected_size =~ ^[0-9]+$ && $expected_size -gt 0 && $transfer_uid =~ ^[0-9]+$ ]] ||
  { echo "Invalid target archive size or SSH user ID." >&2; exit 1; }
[[ $target_tmp_dir == /* && $target_tmp_dir != "/" && $target_tmp_dir != *//* &&
   $target_tmp_dir != *$'\n'* && $target_tmp_dir != *$'\r'* && $target_tmp_dir != *$'\t'* ]] ||
  { echo "Invalid target temporary directory." >&2; exit 1; }
case "$target_tmp_dir/" in */../*|*/./*) echo "Invalid target temporary directory." >&2; exit 1 ;; esac
archive_dir=${archive%/*}
[[ $archive_dir == "$target_tmp_dir" && ${archive##*/} =~ ^[a-f0-9]{64}\.export$ ]] ||
  { echo "Invalid target transfer archive path." >&2; exit 1; }
[[ -r $config ]] || { echo "Cannot read target configuration $config." >&2; exit 1; }
matches=0 target_bench="" target_hash="" configured_instance="" bench_field="" hash_field=""
while IFS=$'\t' read -r configured_instance bench_field hash_field; do
  [[ $configured_instance == "$instance" ]] || continue
  matches=$((matches + 1))
  target_bench=$bench_field
  target_hash=$hash_field
done < "$config"
[[ $matches == 1 && -n $target_bench && -n $target_hash ]] ||
  { echo "Target instance $instance is not configured exactly once or has incomplete paths." >&2; exit 1; }
[[ $target_bench != "$target_hash" && $target_hash != "$target_bench/"* ]] ||
  { echo "Target hash marker must be outside the bench." >&2; exit 1; }
created_dirs=()
preflight_complete=0
cleanup_preflight() {
  local status=$? i
  trap - EXIT
  if ((status != 0 && preflight_complete == 0)); then
    for ((i=${#created_dirs[@]} - 1; i >= 0; i--)); do
      rmdir -- "${created_dirs[i]}" 2>/dev/null || :
    done
  fi
  exit "$status"
}
trap cleanup_preflight EXIT
for path in "$target_bench" "$target_hash"; do
  [[ $path == /var/lib/* && $path != */ && $path != *//* &&
     $path != *$'\t'* && $path != *$'\n'* && $path != *$'\r'* ]] ||
    { echo "Invalid target path in instance configuration: $path" >&2; exit 1; }
  case "$path/" in */../*|*/./*) echo "Invalid target path in instance configuration: $path" >&2; exit 1 ;; esac
  parent=$(dirname -- "$path")
  current=""
  IFS=/ read -r -a parts <<< "${parent#/}"
  for part in "${parts[@]}"; do
    current+=/$part
    [[ ! -L $current ]] || { echo "Symlinked target parent: $current" >&2; exit 1; }
    if [[ ! -e $current ]]; then
      mkdir -m 0755 -- "$current" || { echo "Could not create target directory: $current" >&2; exit 1; }
      created_dirs+=("$current")
    fi
    [[ -d $current ]] || { echo "Target parent is not a directory: $current" >&2; exit 1; }
    dir_status=$(stat -c '%u %a' -- "$current") || { echo "Could not inspect target parent: $current" >&2; exit 1; }
    read -r owner dir_mode <<< "$dir_status"
    [[ $owner == 0 ]] && (( (8#$dir_mode & 022) == 0 && (8#$dir_mode & 0111) == 0111 )) ||
      { echo "Unsafe target parent directory: $current (owner $owner, mode $dir_mode)" >&2; exit 1; }
  done
done
[[ ! -e $target_bench || -L $target_bench ]] ||
  { echo "Target bench exists and is not a symlink: $target_bench" >&2; exit 1; }
if [[ -L $target_bench ]]; then
  bench_owner=$(stat -c '%u' -- "$target_bench") || { echo "Could not inspect target bench symlink." >&2; exit 1; }
  [[ $bench_owner == 0 ]] || { echo "Target bench symlink is not root-owned." >&2; exit 1; }
fi
if [[ -e $target_hash || -L $target_hash ]]; then
  [[ -f $target_hash && ! -L $target_hash ]] ||
    { echo "Target hash marker is not a regular file: $target_hash" >&2; exit 1; }
  hash_status=$(stat -c '%u %a %h' -- "$target_hash") || { echo "Could not inspect target hash marker." >&2; exit 1; }
  read -r hash_owner hash_mode hash_links <<< "$hash_status"
  [[ $hash_owner == 0 && $hash_links == 1 ]] && (( (8#$hash_mode & 022) == 0 && (8#$hash_mode & 0111) == 0 )) ||
    { echo "Unsafe target hash marker permissions or ownership: $target_hash" >&2; exit 1; }
fi
[[ -d $target_tmp_dir && ! -L $target_tmp_dir ]] ||
  { echo "Target temporary directory is missing or unsafe: $target_tmp_dir" >&2; exit 1; }
tmp_status=$(stat -c '%u %a' -- "$target_tmp_dir") || { echo "Could not inspect target temporary directory." >&2; exit 1; }
read -r tmp_owner tmp_mode <<< "$tmp_status"
resolved_tmp_dir=$(realpath -e -- "$target_tmp_dir") || { echo "Could not resolve target temporary directory." >&2; exit 1; }
[[ $resolved_tmp_dir == "$target_tmp_dir" ]] || { echo "Target temporary directory is not canonical." >&2; exit 1; }
[[ $tmp_owner == "$transfer_uid" ]] && (( (8#$tmp_mode & 022) == 0 && (8#$tmp_mode & 0700) == 0700 )) ||
  { echo "Unsafe target temporary directory ownership or permissions." >&2; exit 1; }
stage_size=0
if [[ -e $archive || -L $archive ]]; then
  [[ -f $archive && ! -L $archive ]] || { echo "Existing transfer archive is not a regular file." >&2; exit 1; }
  stage_status=$(stat -c '%u %a %h %s' -- "$archive") || { echo "Could not inspect existing transfer archive." >&2; exit 1; }
  read -r stage_owner stage_mode stage_links stage_size <<< "$stage_status"
  [[ $stage_owner == "$transfer_uid" && $stage_links == 1 ]] &&
    (( (8#$stage_mode & 077) == 0 && (8#$stage_mode & 0200) != 0 && (8#$stage_mode & 0400) != 0 && (8#$stage_mode & 0111) == 0 )) ||
    { echo "Unsafe existing transfer archive ownership or permissions." >&2; exit 1; }
  ((stage_size <= expected_size)) || { echo "Existing transfer archive is larger than the expected export." >&2; exit 1; }
fi
available_kib=$(df -Pk -- "$target_tmp_dir" | awk 'NR == 2 { print $4 }') ||
  { echo "Could not determine target free space." >&2; exit 1; }
[[ $available_kib =~ ^[0-9]+$ ]] || { echo "Could not determine target free space." >&2; exit 1; }
required_bytes=$((expected_size - stage_size))
((available_kib * 1024 >= required_bytes)) ||
  { echo "Target temporary directory needs $required_bytes additional bytes but has $((available_kib * 1024)) free." >&2; exit 1; }
preflight_complete=1
trap - EXIT
printf 'Target paths and permissions validated; %s additional staging bytes are available.\n' "$required_bytes" >&2
