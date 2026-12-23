#!/bin/sh
# Build the declared build product targets and restore the black-box test drivers.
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
    --out "$work/out" --product build content-addressed-store:test-tool

out=$work/out
store_tool=$out/content-addressed-store/test-tool/cas-test-tool
rebuilt_engine=$out/build-cli/hlab-build/hlab-build
printf 'Rebuilt engine: %s\nStore test tool: %s\n' "$rebuilt_engine" "$store_tool"
cat "$out/build-lang/interpreter/stdout" "$out/build-engine/boundary/stdout"
if (cd "$work" && "$out/build-engine/host/test" --repository "$repo") \
    > "$work/host-repository.log" 2>&1; then
    printf 'PASS host repository inputs: snapshots match the live checkout\n'
else
    cat "$work/host-repository.log" >&2
    printf 'FAIL host repository inputs: live-checkout test failed\n' >&2
    exit 1
fi
"$repo/system/build-engine/tests/boundary-real.sh" "$out/build-engine/boundary/test" \
    "$run/rust/run.sh" "$run/ocaml/run.sh" "$store_tool" "$work"
"$here/acceptance/run.sh" "$rebuilt_engine" "$run/rust/run.sh" "$run" "$store_tool" "$work"
