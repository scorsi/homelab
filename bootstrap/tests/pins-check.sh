#!/bin/sh
# Exercise concurrent publication and cache reuse without network or toolchains.
# shellcheck source-path=SCRIPTDIR
set -eu
[ "$#" -eq 1 ] || { echo "usage: pins-check.sh WORK" >&2; exit 2; }
. "${0%/*}/../tools/common.sh"
# This script lives one level below bootstrap, just like the CLI entry points.
setup "$1"
# shellcheck source=file-url.sh
. "$base/tests/file-url.sh"
name=fixture
pin=$run/active
next=$run/next
mkdir "$pin" "$next" "$run/path" "$run/first" "$run/second"
for generation in A B; do
    case "$generation" in A) dir=$pin;; B) dir=$next;; esac
    for artifact in archive libc6 zlib1g; do
        printf '%s:%s\n' "$generation" "$artifact" > "$run/$generation-$artifact"
        line=$(sha256sum "$run/$generation-$artifact")
        expected=${line%% *}
        printf '%s  %s.blob\n' "$expected" "$artifact" > "$dir/$artifact.sha256"
        file_url "$run/$generation-$artifact" > "$dir/$artifact.url"
    done
done

# Force the exchange after snapshot_pin has entered A, before its first cp.
real_cp=$(command -v cp)
real_mv=$(command -v mv)
export real_cp real_mv pin next run
cat > "$run/path/cp" <<'SH'
#!/bin/sh
set -eu
if [ ! -e "$run/exchanged" ]; then
    "$real_mv" -T --exchange --no-copy "$next" "$pin"
    : > "$run/exchanged"
fi
exec "$real_cp" "$@"
SH
chmod +x "$run/path/cp"
old_path=$PATH
PATH="$run/path:$PATH"
snapshot_pin archive libc6 zlib1g
PATH=$old_path
test -f "$run/exchanged"

cd "$run/first"
for artifact in archive libc6 zlib1g; do
    fetch_archive "$artifact.blob" "$artifact"
    cmp "$artifact.blob" "$run/A-$artifact"
done
echo 'PASS concurrent_publication_does_not_mix_pin_generations'

cd "$run/second"
snapshot_pin archive libc6 zlib1g
for artifact in archive libc6 zlib1g; do
    fetch_archive "$artifact.blob" "$artifact"
    cmp "$artifact.blob" "$run/B-$artifact"
    read -r old_digest _ < "$next/$artifact.sha256"
    cmp "$work/cache/sha256/$old_digest" "$run/A-$artifact"
done
echo 'PASS new_pin_uses_a_new_cache_key'
