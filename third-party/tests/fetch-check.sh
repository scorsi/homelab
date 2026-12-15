#!/bin/sh
set -eu
[ "$#" -eq 1 ] && [ -n "$1" ] || { echo "usage: fetch-check.sh WORK" >&2; exit 2; }
base=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd -P)
bootstrap=${base%/*}/bootstrap
# shellcheck source=../../bootstrap/tests/file-url.sh
. "$bootstrap/tests/file-url.sh"
work=$(realpath -m -- "$1")
case "$work/" in "${base%/*}/"*) exit 2;; esac
umask 077
mkdir -p "$work"
t=$(mktemp -d "$work/check.XXXXXXXX")

# Use the bootstrap's restricted PATH plus GNU tar's gzip helper. Instrument
# tar to check that checksum failures precede listing and unsafe members
# are refused before extraction.
"$bootstrap/tests/restrict-path.sh" "$t/path"
ln -s "$(command -v gzip)" "$t/path/gzip"
mv "$t/path/tar" "$t/path/tar.real"
cat > "$t/path/tar" <<'SH'
#!/bin/sh
printf '%s\n' "$1" >> "${0%/*}/tar.calls"
exec "${0%/*}/tar.real" "$@"
SH
chmod +x "$t/path/tar"
fetch() { PATH="$t/path" "$base/fetch.sh" "$@"; }
refuses() {
    if fetch "$@" > "$t/out" 2> "$t/log"; then
        echo "unexpected success: $*" >&2
        exit 1
    fi
    [ ! -s "$t/out" ]
    grep -F -- "$reason" "$t/log" >/dev/null || { cat "$t/log" >&2; exit 1; }
}
make_pin() {
    mkdir "$1"
    digest=$(sha256sum < "$2")
    digest=${digest%% *}
    printf '%s  archive.crate\n' "$digest" > "$1/archive.sha256"
    { file_url "$t/absent"; file_url "$2"; } > "$1/archive.url"
}

mkdir "$t/crate-one" "$t/crate-two"
printf 'first archive\n' > "$t/crate-one/source"
printf 'second archive\n' > "$t/crate-two/source"
one=$t/one.crate two=$t/two.crate
tar -czf "$one" -C "$t" crate-one
tar -czf "$two" -C "$t" crate-two
make_pin "$t/one" "$one"
first_digest=$digest
make_pin "$t/two" "$two"
second_digest=$digest

TAR_OPTIONS=--strip-components=2 fetch "$t/work" "$t/one" "$t/two" > "$t/roots"
{
    IFS= read -r first
    IFS= read -r second
    if IFS= read -r extra; then exit 1; fi
} < "$t/roots"
case "$first" in "$t/work"/run.*/third-party/"$first_digest") ;; *) exit 1;; esac
[ "$second" = "${first%/*}/$second_digest" ]
cmp "$t/crate-one/source" "$first/source"
cmp "$t/crate-two/source" "$second/source"
cmp "$one" "$t/work/cache/sha256/$first_digest"
echo 'PASS fetch_unpack_and_mirror_fallback'

mv "$one" "$t/original.crate"
printf 'changed extracted tree\n' > "$first/source"
next=$(fetch "$t/work" "$t/one")
[ "$next" != "$first" ]
cmp "$t/crate-one/source" "$next/source"
[ "$(cat "$first/source")" = 'changed extracted tree' ]
echo 'PASS verified_cache_reuse_and_fresh_extraction'

cp "$two" "$one"
rm "$t/path/tar.calls"
reason='archive checksum mismatch'
refuses "$t/tampered" "$t/one"
[ ! -e "$t/path/tar.calls" ]
cache=$t/work/cache/sha256/$first_digest
cp "$two" "$cache"
refuses "$t/work" "$t/one"
[ ! -e "$t/path/tar.calls" ]
cmp "$two" "$cache"
echo 'PASS checksum_failure_before_archive_inspection'

tar -czf "$t/parent.crate" -C "$t" --transform='s|^crate-one/|crate-one/../|' crate-one/source
tar -czf "$t/absolute.crate" -C "$t" --transform='s|^crate-one/|/|' crate-one/source
ln -s ../outside "$t/crate-one/symlink"
tar -czf "$t/symlink.crate" -C "$t" crate-one/symlink
ln "$t/crate-one/source" "$t/crate-one/hardlink"
tar -P -czf "$t/hardlink.crate" -C "$t" --transform='flags=h;s|^crate-one/source$|../outside|' \
    crate-one/source crate-one/hardlink
for bad in parent absolute symlink hardlink; do
    make_pin "$t/$bad" "$t/$bad.crate"
    case "$bad" in
        parent|absolute) reason='unsafe archive path';;
        *) reason='unsupported archive member type';;
    esac
    refuses "$t/unsafe" "$t/$bad"
done
[ ! -e "$t/outside" ]
[ "$(cat "$t/path/tar.calls")" = "$(printf '%s\n' --absolute-names --absolute-names --absolute-names --absolute-names)" ]
for run in "$t/unsafe"/run.*; do [ ! -e "$run" ]; done
echo 'PASS reject_unsafe_members_before_extraction'
