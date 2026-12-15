#!/bin/sh
# Replay the manifest-built boundary executable with real, pinned toolchains.
set -eu
usage() { echo "usage: boundary-real.sh BOUNDARY RUSTC OCAMLOPT STORE_TOOL WORK" >&2; exit 2; }
[ "$#" -eq 5 ] || usage
for arg do case "$arg" in /*) ;; *) usage;; esac; done
for tool in "$1" "$2" "$3" "$4"; do
    [ -x "$tool" ] || { echo "not executable: $tool" >&2; exit 2; }
done
boundary=$1 rustc=$2 ocamlopt=$3 store_tool=$4
here=$(CDPATH= cd -- "$(dirname "$0")" && pwd -P)
repo=$(CDPATH= cd -- "$here/../../.." && pwd -P)
base=$(realpath -m -- "$5")
case "$base/" in "$repo/"*) echo "WORK must be outside the checkout" >&2; exit 2;; esac
umask 077
mkdir -p "$base"
work=$(mktemp -d "$base/boundary-real.XXXXXXXX")
printf 'Real-toolchain boundary evidence: %s\n' "$work"
cd "$work"
"$store_tool" create "$work/store" 1 b3 none
vectors=$here/vectors
. "$vectors/setup.sh"
setup_vectors
fixture=$repo/system/build-cli/tests/acceptance/fixtures/ocaml-discovery/system/ocaml-witness
cp -R "$fixture" "$work/work"
report=$work/ocaml-report edited=$work/edited-ocaml-report
"$ocamlopt" -depend -modules work/a.ml work/a.mli work/b.ml work/c.ml work/internal/types.ml > "$report"
sed -i 's/let x = 1/let x = 17/' work/a.ml
"$ocamlopt" -depend -modules work/a.ml work/a.mli work/b.ml work/c.ml work/internal/types.ml > "$edited"
env -i "$boundary" "$work" "$rustc" "$PATH" "$vectors/expected.tsv" \
    "$here/fixtures/ocaml-discovery.sexp.in" "$report" "$edited"
