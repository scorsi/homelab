#!/bin/sh
# Used by zig-check.sh with an isolated checkout and an already signed fixture.
set -eu
t=$1 b=$2 pin=$3 verifier=$4 sig=$5 archive=$6
p=$b/pins/$pin
mkdir "$t/intercept"
real_mv=$(command -v mv)
export real_mv
cat > "$t/intercept/mv" <<'SH'
#!/bin/sh
set -eu
# Only the disposable command launched by killed_at uses this PATH.
if [ "$phase" = after ]; then "$real_mv" "$@"; fi
kill -KILL "$PPID"
SH
chmod +x "$t/intercept/mv"
killed_at() {
    phase=$1
    shift
    status=0
    PATH="$t/intercept:$PATH" phase="$phase" "$@" || status=$?
    [ "$status" -eq 137 ] || { echo "expected SIGKILL, got $status" >&2; exit 1; }
}

read -r digest _ < "$p/archive.sha256"
for edge in before after; do
    work=$t/cache-$edge
    cache=$work/cache/sha256/$digest
    killed_at "$edge" "$b/tools/fetch.sh" "$work" "$pin"
    if [ "$edge" = before ]; then test ! -e "$cache"; else cmp "$t/release" "$cache"; fi
    "$b/tools/fetch.sh" "$work" "$pin"
    cmp "$t/release" "$cache"
done
echo 'PASS interrupted_cache_and_retry'

# The previous pair differs in both files so a mixed generation cannot pass.
mkdir "$t/previous"
printf 'file:///previous\n' > "$t/previous/archive.url"
printf 'previous archive' | sha256sum | sed 's/  -$/  archive.tar.xz/' > "$t/previous/archive.sha256"
for state in absent existing; do
    for edge in before after; do
        rm -rf "$p"
        if [ "$state" = existing ]; then cp -R "$t/previous" "$p"; fi
        killed_at "$edge" "$b/tools/update.sh" "$t/update" "$pin" "$verifier" "$sig" "$archive"
        if [ "$edge" = after ]; then
            diff -r "$t/next" "$p"
        elif [ "$state" = existing ]; then
            diff -r "$t/previous" "$p"
        else
            test ! -e "$p"
        fi
        # Leave stale staging directories in place during the retry.
        "$b/tools/update.sh" "$t/update" "$pin" "$verifier" "$sig" "$archive"
        diff -r "$t/next" "$p"
    done
done
echo 'PASS interrupted_pin_and_retry'
