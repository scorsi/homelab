#!/bin/sh
# Build the declared store targets, then run the independent black-box checks.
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
work=$(mktemp -d "$base/verify-store.XXXXXXXX")
printf 'Store verification evidence: %s\n' "$work"
cat > "$work/config" <<EOF
build-engine-config 3
eval-time-limit-ms 60000
eval-memory-limit-bytes 1073741824
eval-depth-limit 10000
language-library foundation/sexp-lang
toolchain-root c $run
toolchain-root rust $run
toolchain-root ocaml $run
environment PATH $PATH
environment LC_ALL C
EOF
mkdir "$work/traces"
"$engine" store-create --store "$work/store" --layout-version 1 --algorithm b3 --encoding none
"$engine" build --config "$work/config" --workspace "$repo" --store "$work/store" \
    --index "$work/index" --scratch "$work/scratch" --trace "$work/traces/build" \
    --out "$work/out" --product content-addressed-store

out=$work/out/content-addressed-store
store_tool=$work/out/content-addressed-store-testkit/tool/cas-test-tool
printf 'Store test tool: %s\n' "$store_tool"
cat "$out/test/stdout" "$out/caller/stdout" "$out/ocaml-binding-test/stdout"

"$here/check-docs.sh" "$store_tool"
"$here/process.sh" "$store_tool" "$work"
"$here/source-replay.sh" "$store_tool" "$work"

# Preserve the external integrity check on the C caller's instance as well.
mkdir "$work/caller"
cd "$work/caller"
env -i "$out/caller/test" > stdout 2> stderr
cmp "$out/caller/stdout" stdout
cmp "$out/caller/stderr" stderr
"$store_tool" verify "$PWD/c-store" check
echo 'PASS replayed C ABI caller and independently verified its store'

# The binding's test makes its own store instances under its working directory.
mkdir "$work/ocaml-binding"
cd "$work/ocaml-binding"
env -i "$out/ocaml-binding-test/test" > stdout 2> stderr
cmp "$out/ocaml-binding-test/stdout" stdout
cmp "$out/ocaml-binding-test/stderr" stderr
echo 'PASS replayed OCaml binding test'
