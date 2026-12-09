#!/usr/bin/env bash
set -euo pipefail
umask 077
[[ $EUID -eq 0 && $# -eq 3 ]] || { echo "Expected root and three target preflight arguments." >&2; exit 1; }
instance=$1 store=$2 store_name=$3
config=/etc/my-frappe-helper/bench-targets.conf
[[ $instance =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ ]] || { echo "Invalid target instance name." >&2; exit 1; }
[[ $store == /nix/store/* && $store != /nix/store/*/* ]] || { echo "Invalid target store path." >&2; exit 1; }
[[ $store_name =~ ^[[:alnum:]._+?=-]+$ ]] || { echo "Invalid target store name." >&2; exit 1; }
[[ ${store##*/} == *-"$store_name" ]] || { echo "Target store path and name do not match." >&2; exit 1; }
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
    [[ -e $current ]] || { echo "Target parent directory does not exist: $current" >&2; exit 1; }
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
printf 'Target paths and permissions validated.\n' >&2
