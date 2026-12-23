#!/bin/sh
# Check the build engine's action bytes and keys against the known-answer vectors.
set -eu
[ "$#" -eq 2 ] && [ -n "$1" ] && [ -n "$2" ] || { echo "usage: check.sh BUILD_ENGINE WORK" >&2; exit 2; }
here=$(CDPATH= cd -- "$(dirname "$0")" && pwd -P)
engine=$1
umask 077
mkdir -p -- "$2"
work=$(mktemp -d "$(realpath -- "$2")/vectors.XXXXXXXX")
vectors=$here
. "$vectors/setup.sh"
setup_vectors
plan() {
    variant=$1; shift
    "$engine" plan --config "$work/config" --workspace "$work/workspace" \
        --scratch /homelab-action-vector-scratch --emit-actions "$work/$variant.actions" \
        --assume-output "vectors:${lib_target:-lib}" libvec_lib.rlib 0 blob,4,b3:8c9c9881805d1a847102d7a42e58b990d088dd88a84f7314d71c838107571f2b \
        --assume-output vectors:stat libvec_stat.a 0 blob,4,b3:23cb6e2cef673ae06ea53be5341a710062d1ee5382de081a7af2fdae11d69715 \
        --assume-output vectors:native libvec_z_native.a 0 blob,4,b3:1873b248cb45ebd7c86523f0fa3122c890eb983d70545778ad063d8a57ee135a \
        "$@" > "$work/$variant.plan"
}
plan base vectors:app vectors:check
sed -i 's/(library optional "Extra") (library base "Second" "First")/(library base "First" "Second") (library optional "Extra")/' \
    "$work/workspace/toolchains.sexp"
plan reordered_libraries vectors:stat
cmp "$work/base.actions/vectors/stat/compile.action" "$work/reordered_libraries.actions/vectors/stat/compile.action"
sed -i 's/"Extra"/"NewExtra"/' "$work/workspace/toolchains.sexp"
plan changed_library vectors:stat
if cmp -s "$work/base.actions/vectors/stat/compile.action" "$work/changed_library.actions/vectors/stat/compile.action"; then
    echo 'FAIL changed library inventory retained its action bytes'; exit 1
fi
sed -i 's/"NewExtra"/"Extra"/' "$work/workspace/toolchains.sexp"
echo 'PASS library inventory order does not affect identity, but changing a module does'
sed -i 's/(glob "stat\*\.rs") (glob "data\/\*\*")/(glob "data\/**") (glob "stat*.rs")/' \
    "$work/workspace/foundation/vectors/build.sexp"
sed -i '/^environment PATH/{h;d;}; /^environment LC_ALL/G' "$work/config"
plan permuted vectors:stat
printf '// changed producer\n' >> "$work/workspace/foundation/vectors/lib.rs"
plan producer vectors:stat
sed -i 's/^(deftarget lib$/(deftarget renamed-lib/; s/\([[ ]\)lib\([] ]\)/\1renamed-lib\2/g' \
    "$work/workspace/foundation/vectors/build.sexp"
lib_target=renamed-lib plan renamed vectors:stat
status=0
while IFS="$(printf '\t')" read -r variant label id hex key; do
    target=${label#*:}
    file=$work/$variant.actions/vectors/$target/$id.action
    if [ "$id" = run ]; then
        # The boundary suite checks these bytes after supplying the internal
        # executable reference. Offline plan must not guess that reference.
        if [ ! -e "$file" ] && grep -qx "pending $label $id" "$work/$variant.plan"; then
            echo "PASS $variant $label $id (pending)"
        else
            echo "FAIL $variant $label $id (expected pending)"; status=1
        fi
        continue
    fi
    if [ -f "$file" ] && [ "$(od -An -v -tx1 "$file" | tr -d ' \n')" = "$hex" ] &&
        grep -qx "action $label $id $key" "$work/$variant.plan"; then
        echo "PASS $variant $label $id"
    else
        echo "FAIL $variant $label $id"; status=1
    fi
done < "$here/expected.tsv"
cmp "$work/base.actions/vectors/stat/compile.action" "$work/permuted.actions/vectors/stat/compile.action"
cmp "$work/base.actions/vectors/stat/compile.action" "$work/producer.actions/vectors/stat/compile.action"
cmp "$work/producer.actions/vectors/stat/compile.action" "$work/renamed.actions/vectors/stat/compile.action"
cmp "$work/producer.actions/vectors/lib/compile.action" "$work/renamed.actions/vectors/renamed-lib/compile.action"
test "$(awk '$2 == "vectors:stat" { print $4 }' "$work/producer.plan")" = \
    "$(awk '$2 == "vectors:stat" { print $4 }' "$work/renamed.plan")"
test "$(awk '$2 == "vectors:lib" { print $4 }' "$work/producer.plan")" = \
    "$(awk '$2 == "vectors:renamed-lib" { print $4 }' "$work/renamed.plan")"
printf 'PASS renamed producer and consumer actions retain their bytes\n'
if cmp -s "$work/base.actions/vectors/lib/compile.action" "$work/producer.actions/vectors/lib/compile.action"; then
    echo 'FAIL changed producer retained its canonical bytes'; status=1
fi
exit "$status"
