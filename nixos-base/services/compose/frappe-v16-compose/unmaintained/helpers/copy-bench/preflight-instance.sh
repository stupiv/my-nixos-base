#!/usr/bin/env bash
set -euo pipefail
umask 077
[[ $# -eq 4 ]] || { echo "Expected four target preflight arguments." >&2; exit 1; }
target_instance=$1 store_name=$2 target_tmp_dir_payload=$3 expected_bytes=$4
[[ $target_instance =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ ]] || { echo "Invalid target instance name." >&2; exit 1; }
[[ $store_name =~ ^[[:alnum:]._+?=-]+$ ]] || { echo "Invalid store path name." >&2; exit 1; }
[[ $expected_bytes =~ ^[0-9]+$ ]] || { echo "Invalid expected bench size." >&2; exit 1; }
target_tmp_dir_input=$(printf '%s' "$target_tmp_dir_payload" | base64 -d) || { echo "Could not decode the target temporary directory." >&2; exit 1; }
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
case "$target_tmp_dir_input" in
  "~")
    [[ $HOME == /* ]] || { echo "Target HOME is not an absolute path." >&2; exit 1; }
    target_tmp_dir=$HOME
    ;;
  "~/"*)
    [[ $HOME == /* ]] || { echo "Target HOME is not an absolute path." >&2; exit 1; }
    target_tmp_dir="$HOME/${target_tmp_dir_input#\~/}"
    ;;
  /*) target_tmp_dir=$target_tmp_dir_input ;;
  *) echo "Target temporary directory must be absolute or start with ~/." >&2; exit 1 ;;
esac
[[ $target_tmp_dir != "/" && $target_tmp_dir != *//* && $target_tmp_dir != *$'\n'* &&
   $target_tmp_dir != *$'\r'* && $target_tmp_dir != *$'\t'* ]] ||
  { echo "Invalid target temporary directory." >&2; exit 1; }
case "$target_tmp_dir/" in
  */../*|*/./*) echo "Dot path components are not allowed in the target temporary directory." >&2; exit 1 ;;
esac
mkdir -p -- "$target_tmp_dir" || { echo "Could not create target temporary directory $target_tmp_dir." >&2; exit 1; }
target_tmp_dir=$(realpath -e -- "$target_tmp_dir") || { echo "Could not resolve target temporary directory." >&2; exit 1; }
[[ -d $target_tmp_dir && ! -L $target_tmp_dir ]] || { echo "Target temporary path is not a directory." >&2; exit 1; }
read -r dir_owner dir_mode < <(stat -c '%u %a' -- "$target_tmp_dir") ||
  { echo "Could not inspect target temporary directory." >&2; exit 1; }
[[ $dir_owner == "$UID" ]] || { echo "Target temporary directory is not owned by the SSH user: $target_tmp_dir." >&2; exit 1; }
(( (8#$dir_mode & 022) == 0 && (8#$dir_mode & 0700) == 0700 )) ||
  { echo "Target temporary directory must not be group- or world-writable: $target_tmp_dir." >&2; exit 1; }

staged_bench=$target_tmp_dir/${target_bench##*/}
staged_hash=$target_tmp_dir/${target_hash##*/}
marker=$staged_bench.store
for path in "$staged_bench" "$staged_hash" "$marker"; do
  [[ -L $path ]] && { echo "Unsigned symlink in the target temporary directory: $path" >&2; exit 1; }
  if [[ -e $path && $(stat -c '%u' -- "$path") != "$UID" ]]; then
    echo "Unowned staging path in the target temporary directory: $path" >&2
    exit 1
  fi
done
if [[ ! -f $marker ]] || [[ $(cat -- "$marker") != "$store_name" ]]; then
  chmod -R u+w -- "$staged_bench" 2>/dev/null || :
  rm -rf -- "$staged_bench" "$staged_hash" "$marker" ||
    { echo "Could not discard the staging paths of another bench." >&2; exit 1; }
fi
printf '%s\n' "$store_name" > "$marker" || { echo "Could not record the staged bench." >&2; exit 1; }

avail_kib=$(df -Pk -- "$target_tmp_dir" | awk 'NR == 2 { print $4 }')
[[ $avail_kib =~ ^[0-9]+$ ]] || { echo "Could not determine the free space of $target_tmp_dir." >&2; exit 1; }
((avail_kib * 1024 >= expected_bytes)) ||
  { echo "Target temporary directory $target_tmp_dir needs $expected_bytes bytes but has $((avail_kib * 1024))." >&2; exit 1; }

printf 'TARGET_TMP_DIR=%s\n' "$target_tmp_dir"
printf 'STAGED_BENCH=%s\n' "$staged_bench"
printf 'STAGED_HASH=%s\n' "$staged_hash"
