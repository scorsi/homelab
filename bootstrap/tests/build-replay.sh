#!/bin/sh
# Replay the bootstrap chain in isolation: the store's library, then the build engine.
set -eu
[ "$#" -eq 1 ] || { echo "usage: build-replay.sh WORK" >&2; exit 2; }
base=$(CDPATH='' cd -- "$(dirname "$0")/.." && pwd -P)
repo=${base%/*}
[ -n "$1" ] || exit 2
work=$(realpath -m "$1")
case "$work/" in "$repo/"*) exit 2;; esac
umask 077
mkdir -p "$work"
t=$(mktemp -d "$work/build-replay.XXXXXXXX")
echo "Replay evidence: $t"
status() { git -C "$repo" status --porcelain --untracked-files=all; }
status > "$t/before"
test ! -s "$t/before"
"$base/tests/restrict-path.sh" "$t/path"
mkdir "$t/home" "$t/tmp"
if ! env -i HOME="$t/home" TMPDIR="$t/tmp" LC_ALL=C PATH="$t/path" \
    "$base/tools/build.sh" "$t/build" zig-x86_64-linux rust-x86_64-linux ocaml-x86_64-linux \
    > "$t/build.log" 2>&1; then
    cat "$t/build.log" >&2
    exit 1
fi
cat "$t/build.log"
set -- "$t"/build/run.*
[ "$#" -eq 1 ] && [ -d "$1" ] || exit 1
lib=$(sed -n 's/^Content-addressed store library: //p' "$t/build.log")
[ "$lib" = "$1/libcontent_addressed_store.a" ] && [ -s "$lib" ] || exit 1
engine=$(sed -n 's/^Build engine: //p' "$t/build.log")
[ "$engine" = "$1/build-engine/hlab-build" ] && [ -x "$engine" ] || exit 1
for launcher in zig rust ocaml; do
    test -x "$1/$launcher/run.sh"
done
test -x "$1/zig/c-run.sh"
policy=$(sed -n 's/^glibc runtime policy: //p' "$t/build.log")
[ "$policy" = "$1/glibc-runtime/env.sh" ] && [ -s "$policy" ] || exit 1
# The store test tool belongs to the engine build, not the seed.
test ! -e "$1/cas-test-tool"
test ! -e "$1/zig/global-cache"
test ! -e "$1/zig/local-cache"
test ! -e "$1/zig/.zig-cache"
test ! -e "$1/.zig-cache"
test ! -e "$1/.rust-work"
for launcher in zig rust ocaml; do
    test ! -e "$1/$launcher/home"
    test ! -e "$1/$launcher/tmp"
done
for ran in "$t"/path/host-*-ran; do test ! -e "$ran"; done
test -z "$(find "$t/home" "$t/tmp" -mindepth 1 -print)"

# The engine runs without the bootstrap's PATH and evaluates the checkout's build.sexp files.
mkdir "$t/workspace"
git -C "$repo" archive --format=tar HEAD | tar -xf - -C "$t/workspace"
printf '%s\n' 'build-engine-config 3' 'eval-time-limit-ms 60000' 'eval-memory-limit-bytes 1073741824' \
    'eval-depth-limit 10000' 'language-library foundation/sexp-lang' > "$t/config"
env -i "$engine" evaluate --config "$t/config" --workspace "$t/workspace" --emit "$t/bundle"
test -s "$t/bundle"

status > "$t/after"
cmp "$t/before" "$t/after"
echo 'PASS bootstrap_isolation_and_containment'
printf 'Bootstrap run: %s\n' "$1"
