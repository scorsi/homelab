#!/bin/sh
# Exercise disposable copies of the scripts, never the tracked pins or trust root.
set -eu
[ "$#" -eq 2 ] || { echo "usage: zig-check.sh WORK /path/to/minisign" >&2; exit 2; }
base=$(CDPATH='' cd -- "$(dirname "$0")/.." && pwd -P)
# shellcheck source=file-url.sh
. "$base/tests/file-url.sh"
[ -n "$1" ] || exit 2
work=$(realpath -m -- "$1")
case "$work/" in "${base%/*}/"*) exit 2;; esac
umask 077
mkdir -p "$work"
t=$(mktemp -d "$work/check.XXXXXXXX")
verifier=$2
b=$t/repo/bootstrap
mkdir -p "$b/toolchains/zig" "$t/tool"
cp -R "$base/tools" "$b/"
cp "$base/toolchains/zig/fetch.sh" "$base/toolchains/zig/run.sh" "$base/toolchains/zig/update.sh" "$b/toolchains/zig/"
"$base/tests/restrict-path.sh" "$t/path"
pin=zig-x86_64-linux
filename=$pin-0.17.1.tar.xz
mkdir "$t/upstream"
archive=$(file_url "$t/upstream/$filename")
absent=$(file_url "$t/absent/$filename")
sig=$(file_url "$t/release.minisig")
trap 'rm -f "$t/secret"' 0
trap 'exit 1' HUP INT TERM
cat > "$t/tool/zig" <<'SH'
#!/bin/sh
echo 'fetch unexpectedly ran the fixture compiler' >&2
exit 99
SH
chmod +x "$t/tool/zig"
tar -cJf "$t/release" -C "$t" tool
ln "$t/release" "$t/upstream/$filename"
sign() {
    "$verifier" -G -W -p "$1" -s "$t/secret" >/dev/null
    "$verifier" -S -s "$t/secret" -m "$t/upstream/$filename" -x "$t/release.minisig"
    for bad in wrong-version wrong-platform missing-file; do
        case "$bad" in
            wrong-version) field="file:$pin-0.17.0.tar.xz";;
            wrong-platform) field="file:zig-aarch64-linux-0.17.1.tar.xz";;
            missing-file) field="";;
        esac
        "$verifier" -S -s "$t/secret" -m "$t/release" -x "$t/$bad.sig" \
            -t "$(printf 'timestamp:1\t%s\thashed' "$field")"
    done
    rm "$t/secret"
}
sign "$b/toolchains/zig/zig.pub"
update() { "$b/tools/update.sh" "$t/update" "$pin" "$verifier" "$sig" "$@"; }
fetch() { PATH="$t/path" "$b/tools/fetch.sh" "$1" "$pin"; }
refuses() {
    if "$@" > "$t/log" 2>&1; then echo "unexpected success: $*" >&2; exit 1; fi
    grep -F -- "$reason" "$t/log" >/dev/null || { cat "$t/log" >&2; exit 1; }
}
reason='usage: fetch.sh'; refuses "$b/tools/fetch.sh"
refuses "$b/tools/fetch.sh" "$t/missing-pin"
reason='unsupported pin'; refuses "$b/tools/fetch.sh" "$t/unknown" ../zig
refuses "$b/tools/update.sh" "$t/unknown" ../zig
reason='usage: update.sh'; refuses "$b/tools/update.sh" "$t/update" "$pin" "$sig" "$archive"
reason='absolute path'; refuses "$b/tools/update.sh" "$t/update" "$pin" minisign "$sig" "$archive"
reason='usage: update.sh'; refuses "$b/tools/update.sh" "$t/update" "$pin" "$verifier" "$sig"
rm "$t/path/xz"
reason='missing prerequisite: xz'; refuses fetch "$t/missing"
ln -s "$(command -v xz)" "$t/path/xz"
echo 'PASS explicit_inputs_and_prerequisites'

update "$absent" "$archive"
p=$b/pins/$pin
cp -r "$p" "$t/original"
for bad in wrong-version wrong-platform missing-file; do
    reason='invalid Zig trusted comment'
    refuses "$b/tools/update.sh" "$t/update" "$pin" "$verifier" "$(file_url "$t/$bad.sig")" "$archive"
    diff -r "$t/original" "$p"
done
echo 'PASS authenticated_release_identity'
fetch "$t/fetch"
set -- "$t"/fetch/run.*/zig/run.sh
[ "$#" -eq 1 ] && [ -x "$1" ] && [ -x "${1%/*}/distribution/zig" ] || exit 1
for ran in "$t"/path/host-*-ran; do test ! -e "$ran"; done
echo 'PASS fallback_and_isolation'
file_url "$t/absent" > "$p/archive.url"
fetch "$t/fetch"
echo 'PASS verified_cache_reuse'
reason='all archive URLs failed'; refuses fetch "$t/all-fail"
cp "$t/original/archive.url" "$p/archive.url"
cp "$t/release" "$t/good"
printf '!' >> "$t/release"
no_extraction() {
    reason='archive checksum mismatch'; refuses fetch "$1"
    test -z "$(find "$1" -name zig -print)"
}
no_extraction "$t/tampered"
mkdir "$t/cached"
read -r digest _ < "$p/archive.sha256"
mkdir -p "$t/cached/cache/sha256"
cp "$t/release" "$t/cached/cache/sha256/$digest"
no_extraction "$t/cached"
reason='signature verification failed'; refuses update "$archive"
diff -r "$t/original" "$p"
cp "$t/good" "$t/release"
printf '%064d  archive.tar.xz\n' 0 > "$p/archive.sha256"
no_extraction "$t/wrong-hash"
cp "$t/original/archive.sha256" "$p/archive.sha256"
echo 'PASS reject_before_extraction'
update "$archive"
cp -R "$p" "$t/next"
sh "$base/tests/zig-interrupt.sh" "$t" "$b" "$pin" "$verifier" "$sig" "$archive"
sign "$t/wrong.pub"
reason='signature verification failed'; refuses update "$archive"
diff -r "$t/next" "$p"
echo 'PASS signature_failure_preserves_pins'
