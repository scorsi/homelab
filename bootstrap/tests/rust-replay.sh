#!/bin/sh
# Fetch Rust, then compile, link and run a program and a test with no host toolchain on PATH.
set -eu
[ "$#" -eq 1 ] || { echo "usage: rust-replay.sh WORK" >&2; exit 2; }
base=$(CDPATH='' cd -- "$(dirname "$0")/.." && pwd -P)
# shellcheck source=../tools/shell-quote.sh
. "$base/tools/shell-quote.sh"
[ -n "$1" ] || exit 2
work=$(realpath -m "$1")
case "$work/" in "${base%/*}/"*) exit 2;; esac
umask 077
mkdir -p "$work"
t=$(mktemp -d "$work/rust-replay.XXXXXXXX")
echo "Replay evidence: $t"
"$base/tests/restrict-path.sh" "$t/path"
mkdir "$t/home" "$t/tmp"
run() { env -i HOME="$t/home" TMPDIR="$t/tmp" LC_ALL=C PATH="$t/path" "$@"; }
run "$base/tools/fetch.sh" "$t/fetch" rust-x86_64-linux zig-x86_64-linux
set -- "$t"/fetch/run.*
[ "$#" -eq 1 ] && [ -x "$1/rust/run.sh" ] || exit 1
r=$1
GLIBC_RUNTIME_DIR=$r/glibc-runtime
# shellcheck source=../toolchains/glibc-runtime/env.sh
. "$GLIBC_RUNTIME_DIR/env.sh"
printf '#!/bin/sh\nfor a do shift; case "$a" in -lgcc_s) set -- "$@" -lunwind;; *) set -- "$@" "$a";; esac; done\nexec %s cc -target %s "$@"\n' \
    "$(shell_quote "$r/zig/run.sh")" "$(shell_quote "$GLIBC_TARGET")" > "$t/link"
chmod 700 "$t/link"
cd "$t"
cat > hello.rs <<'EOF'
fn greeting() -> &'static str { "Hello, Rust!" }
fn main() { println!("{}", greeting()); }
#[test]
fn greets() { assert_eq!(greeting(), "Hello, Rust!"); }
EOF
for mode in bin test; do
    case "$mode" in bin) kind=--crate-type=bin;; test) kind=--test;; esac
    run "$r/rust/run.sh" --edition=2024 --target=x86_64-unknown-linux-gnu "$kind" \
        -Clinker="$t/link" -Clinker-flavor=gcc \
        "-Clink-arg=-Wl,--dynamic-linker=$GLIBC_LOADER" "-Clink-arg=-Wl,-rpath,$GLIBC_LIBDIR" \
        hello.rs -o "hello-$mode"
done
test "$(env -i "$t/hello-bin")" = 'Hello, Rust!'
env -i "$t/hello-test" > test.out
grep -q '^test result: ok\. 1 passed' test.out
for ran in "$t"/path/host-*-ran; do test ! -e "$ran"; done
test -z "$(find "$t/home" "$t/tmp" -mindepth 1 -print)"
echo 'PASS rust_native_program_and_test_on_restricted_path'
