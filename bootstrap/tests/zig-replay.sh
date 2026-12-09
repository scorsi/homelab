#!/bin/sh
# Replay the networked demonstration against committed pins from a clean checkout.
set -eu
[ "$#" -eq 1 ] || { echo "usage: zig-replay.sh WORK" >&2; exit 2; }
base=$(CDPATH='' cd -- "$(dirname "$0")/.." && pwd -P)
[ -n "$1" ] || exit 2
work=$(realpath -m -- "$1")
case "$work/" in "${base%/*}/"*) exit 2;; esac
umask 077
mkdir -p "$work"
t=$(mktemp -d "$work/replay.XXXXXXXX")
status() { git -C "$base" status --porcelain --untracked-files=all; }
status > "$t/before"
test ! -s "$t/before"
"$base/tests/restrict-path.sh" "$t/path"
mkdir "$t/home" "$t/tmp"
run() { env -i HOME="$t/home" TMPDIR="$t/tmp" PATH="$t/path" "$base/tools/fetch.sh" "$t/fetch" zig-x86_64-linux; }
run
set -- "$t"/fetch/run.*/zig/run.sh
[ "$#" -eq 1 ] && [ -x "$1" ] && [ -x "${1%/*}/distribution/zig" ] || exit 1
for ran in "$t"/path/host-*-ran; do test ! -e "$ran"; done
test -z "$(find "$t/home" "$t/tmp" -mindepth 1 -print)"
read -r digest _ < "$base/pins/zig-x86_64-linux/archive.sha256"
archive=$t/fetch/cache/sha256/$digest
# xz magic starts with FD. Overwrite that byte, keeping the file length.
printf '\000' | dd of="$archive" bs=1 count=1 conv=notrunc status=none
if run > "$t/rejection" 2>&1; then exit 1; fi
grep -F 'archive checksum mismatch' "$t/rejection"
test "$(find "$t/fetch" -mindepth 2 -maxdepth 2 -name zig | wc -l)" -eq 1
status > "$t/after"
cmp "$t/before" "$t/after"
echo 'PASS release_fetch_isolation_and_containment'
