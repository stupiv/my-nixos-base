#!/usr/bin/env bash
set -euo pipefail
[[ $# -eq 1 ]] || { echo "Expected one target instance name." >&2; exit 1; }
target_instance=$1
[[ $target_instance =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ ]] || { echo "Invalid target instance name." >&2; exit 1; }
target_config=/etc/my-frappe-helper/bench-targets.conf
[[ -r $target_config ]] || { echo "Cannot read target instance configuration $target_config." >&2; exit 1; }
matches=0 target_bench="" target_hash="" instance="" bench_field="" hash_field=""
while IFS=$'\t' read -r instance bench_field hash_field; do
  [[ $instance == "$target_instance" ]] || continue
  matches=$((matches + 1))
  target_bench=$bench_field
  target_hash=$hash_field
done < "$target_config"
[[ $matches == 1 && -n $target_bench && -n $target_hash ]] ||
  { echo "Target instance $target_instance is not configured exactly once or has incomplete paths." >&2; exit 1; }
for path in "$target_bench" "$target_hash"; do
  [[ $path == /var/lib/* && $path != */ && $path != *//* && $path != *$'\t'* && $path != *$'\n'* && $path != *$'\r'* ]] ||
    { echo "Invalid target path in the configuration of instance $target_instance: $path" >&2; exit 1; }
  case "$path/" in
    */../*|*/./*) echo "Invalid target path in the configuration of instance $target_instance: $path" >&2; exit 1 ;;
  esac
done
printf 'Target instance %s configuration is valid.\n' "$target_instance" >&2
