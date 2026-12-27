#!/bin/sh
# Build the declared build product targets and run the acceptance suite on the restored engine.
set -eu
usage() { echo "usage: verify.sh ENGINE RUN WORK" >&2; exit 2; }
[ "$#" -eq 3 ] || usage
for arg do case "$arg" in /*) ;; *) usage;; esac; done
here=$(CDPATH= cd -- "$(dirname "$0")" && pwd -P)
repo=$(CDPATH= cd -- "$here/../../.." && pwd -P)
engine=$(realpath -e -- "$1")
run=$(realpath -e -- "$2")
base=$(realpath -m -- "$3")
case "$base/" in "$repo/"*|"$run/"*) echo "WORK must be outside the checkout and RUN" >&2; exit 2;; esac

umask 077
mkdir -p "$base"
work=$(mktemp -d "$base/verify-build.XXXXXXXX")
printf 'Build verification evidence: %s\n' "$work"
cat > "$work/config" <<EOF
build-engine-config 3
eval-time-limit-ms 60000
eval-memory-limit-bytes 1073741824
eval-depth-limit 10000
language-library foundation/sexp-lang
toolchain-root ocaml $run
toolchain-root rust $run
environment PATH $PATH
environment LC_ALL C
EOF
mkdir "$work/traces"
"$engine" store-create --store "$work/store" --layout-version 1 --algorithm b3 --encoding none
"$engine" build --config "$work/config" --workspace "$repo" --store "$work/store" \
    --index "$work/index" --scratch "$work/scratch" --trace "$work/traces/build" \
    --out "$work/out" --product build content-addressed-store-testkit:tool

out=$work/out
store_tool=$out/content-addressed-store-testkit/tool/cas-test-tool
rebuilt_engine=$out/build-cli/hlab-build/hlab-build
printf 'Rebuilt engine: %s\nStore test tool: %s\n' "$rebuilt_engine" "$store_tool"
"$here/acceptance/run.sh" "$rebuilt_engine" "$run/rust/run.sh" "$run" "$store_tool" "$work"
