#!/bin/sh
# Fetch and compile a native program with no host toolchain on PATH.
set -eu
[ "$#" -eq 1 ] || { echo "usage: ocaml-replay.sh WORK" >&2; exit 2; }
base=$(CDPATH='' cd -- "$(dirname "$0")/.." && pwd -P)
[ -n "$1" ] || exit 2
work=$(realpath -m "$1")
case "$work/" in "${base%/*}/"*) exit 2;; esac
umask 077
mkdir -p "$work"
t=$(mktemp -d "$work/ocaml-replay.XXXXXXXX")
echo "Replay evidence: $t"
"$base/tests/restrict-path.sh" "$t/path"
mkdir "$t/home" "$t/tmp"
run() { env -i HOME="$t/home" TMPDIR="$t/tmp" LC_ALL=C PATH="$t/path" "$@"; }
run "$base/tools/fetch.sh" "$t/fetch" ocaml-x86_64-linux zig-x86_64-linux
set -- "$t"/fetch/run.*/ocaml/run.sh
[ "$#" -eq 1 ] && [ -x "$1" ] || exit 1
cd "$t"
printf 'let () = print_endline "Hello, OCaml!"\n' > hello.ml
run "$1" -o hello hello.ml
test "$(env -i "$t/hello")" = 'Hello, OCaml!'
for ran in "$t"/path/host-*-ran; do test ! -e "$ran"; done
test -z "$(find "$t/home" "$t/tmp" -mindepth 1 -print)"
echo 'PASS ocaml_native_hello_on_restricted_path'
