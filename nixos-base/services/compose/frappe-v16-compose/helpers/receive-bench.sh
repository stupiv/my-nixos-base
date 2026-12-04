set -euo pipefail
umask 077
[[ $EUID -eq 0 && $# -eq 4 ]] || { echo "Expected root and four arguments" >&2; exit 1; }
bench=$1 hash=$2 store=$3 hash_contents=$4
jq -e --arg bench "$bench" --arg hash "$hash" 'any(.[]; .benchDir == $bench and .benchHashPath == $hash)' /etc/my-frappe-helper/bench-targets.json >/dev/null || { echo "Target paths do not match a configured instance" >&2; exit 1; }
[[ $store == /nix/store/* && $store != /nix/store/*/* ]] || { echo "Invalid store path" >&2; exit 1; }
[[ $bench != "$hash" && $hash != "$bench/"* ]] || { echo "Hash must be outside the bench" >&2; exit 1; }
for path in "$bench" "$hash"; do
  [[ $path == /var/lib/* && $path != */ && $path != *//* && $path != *$'\n'* && $path != *$'\r'* ]] || { echo "Invalid target path: $path" >&2; exit 1; }
  case "$path/" in */../*|*/./*) echo "Invalid target path: $path" >&2; exit 1 ;; esac
  parent=$(dirname -- "$path")
  current=""
  IFS=/ read -r -a parts <<< "${parent#/}"
  for part in "${parts[@]}"; do
    current+=/$part
    [[ ! -L $current ]] || { echo "Symlinked parent: $current" >&2; exit 1; }
    if [[ ! -e $current ]]; then mkdir -m 0755 -- "$current"; fi
    [[ -d $current ]] || { echo "Not a directory: $current" >&2; exit 1; }
    read -r owner mode < <(stat -c '%u %a' -- "$current")
    if [[ $owner != 0 ]] || (( (8#$mode & 18) != 0 )); then
      echo "Unsafe directory: $current" >&2
      exit 1
    fi
  done
done
[[ ! -e $bench || -L $bench ]] || { echo "Bench exists and is not a symlink" >&2; exit 1; }
[[ ! -L $hash && ( ! -e $hash || -f $hash ) ]] || { echo "Invalid hash file" >&2; exit 1; }
nix-store --import >/dev/null
[[ -d $store/apps/frappe ]] || { echo "Imported bench is missing apps/frappe" >&2; exit 1; }
nix-store --verify-path "$store"
nix-store --add-root "$bench" --realise "$store" >/dev/null
[[ $(readlink -e -- "$bench") == "$store" ]] || { echo "GC root does not point to the imported bench" >&2; exit 1; }
tmp=$(mktemp -- "${hash}.XXXXXX")
trap 'rm -f -- "$tmp"' EXIT
printf '%s' "$hash_contents" | base64 -d > "$tmp"
chmod 0644 "$tmp"
mv -f -- "$tmp" "$hash"
