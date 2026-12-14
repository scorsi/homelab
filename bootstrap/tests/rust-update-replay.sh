#!/bin/sh
# Reproduce the Rust pin from the release, then check refusals with local copies of it:
# a tampered archive and a genuine archive offered under another release name.
set -eu
[ "$#" -eq 2 ] || { echo "usage: rust-update-replay.sh WORK GPGV" >&2; exit 2; }
base=$(CDPATH='' cd -- "$(dirname "$0")/.." && pwd -P)
# shellcheck source=file-url.sh
. "$base/tests/file-url.sh"
repo=${base%/*}
work=$(realpath -m "$1") gpgv=$2
case "$work/" in "$repo/"*) exit 2;; esac
umask 077
mkdir -p "$work"
t=$(mktemp -d "$work/rust-update-replay.XXXXXXXX")
echo "Replay evidence: $t"
pins=$base/pins/rust-x86_64-linux
git -C "$repo" diff --quiet HEAD -- "$pins"
rustc_url=$(cat "$pins/archive.url")
std_url=$(cat "$pins/rust-std.url")
"$base/tools/update.sh" "$t/update" rust-x86_64-linux "$gpgv" "$rustc_url" "$std_url"
git -C "$repo" diff --exit-code HEAD -- "$pins"
echo 'PASS rust_pin_reproduced'

mkdir "$t/mirror"
for url in "$rustc_url" "$std_url"; do
    curl -q --fail --silent --show-error -o "$t/mirror/${url##*/}" "$url"
    curl -q --fail --silent --show-error -o "$t/mirror/${url##*/}.asc" "$url.asc"
done
rustc_file=${rustc_url##*/}
std=$(file_url "$t/mirror/${std_url##*/}")
refused() {
    if "$base/tools/update.sh" "$t/$1" rust-x86_64-linux "$gpgv" "$2" "$std" > "$t/$1.log" 2>&1; then
        echo "FAIL $1: update accepted" >&2; exit 1
    fi
    grep -q "$3" "$t/$1.log" || { cat "$t/$1.log" >&2; exit 1; }
    git -C "$repo" diff --exit-code HEAD -- "$pins"
    echo "PASS $1"
}
cp "$t/mirror/$rustc_file" "$t/mirror/tampered-$rustc_file"
printf '\001' | dd of="$t/mirror/tampered-$rustc_file" bs=1 seek=4096 conv=notrunc 2> /dev/null
mkdir "$t/tampered"
cp "$t/mirror/tampered-$rustc_file" "$t/tampered/$rustc_file"
cp "$t/mirror/$rustc_file.asc" "$t/tampered/$rustc_file.asc"
refused tampered_archive_refused "$(file_url "$t/tampered/$rustc_file")" 'signature verification failed'
other=$(printf '%s' "$rustc_file" | sed 's/^rustc-[0-9.]*-/rustc-0.0.1-/')
cp "$t/mirror/$rustc_file" "$t/mirror/$other"
cp "$t/mirror/$rustc_file.asc" "$t/mirror/$other.asc"
refused other_release_refused "$(file_url "$t/mirror/$other")" 'archive is not'
