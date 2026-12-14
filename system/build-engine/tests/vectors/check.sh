#!/bin/sh
# Check the build engine's action bytes and keys against the known-answer vectors.
set -eu
[ "$#" -eq 2 ] && [ -n "$1" ] && [ -n "$2" ] || { echo "usage: check.sh BUILD_ENGINE WORK" >&2; exit 2; }
here=$(CDPATH= cd -- "$(dirname "$0")" && pwd -P)
engine=$1
umask 077
mkdir -p -- "$2"
work=$(mktemp -d "$(realpath -- "$2")/vectors.XXXXXXXX")
cp -R "$here/workspace" "$work/workspace"
mv "$work/workspace/vectors/build.sexp.in" "$work/workspace/vectors/build.sexp"
chmod 755 "$work/workspace/vectors/tool.sh"
cp "$here/launcher.sh" "$work/launcher.sh"
sed "s|@LAUNCHER@|$work/launcher.sh|" "$here/config.in" > "$work/config"
"$engine" plan --config "$work/config" --workspace "$work/workspace" \
    --emit-actions "$work/actions" \
    --assume-output vectors:lib libvec_lib.rlib 0 blob,4,b3:8c9c9881805d1a847102d7a42e58b990d088dd88a84f7314d71c838107571f2b \
    --assume-output vectors:stat libvec_stat.a 0 blob,4,b3:23cb6e2cef673ae06ea53be5341a710062d1ee5382de081a7af2fdae11d69715 \
    vectors:app vectors:check > "$work/plan"
status=0
while IFS="$(printf '\t')" read -r label hex key; do
    target=${label#*:}
    actual=$(od -An -v -tx1 "$work/actions/vectors/$target.action" | tr -d ' \n')
    if [ "$actual" = "$hex" ] && grep -qx "action $label $key" "$work/plan"; then
        echo "PASS $label"
    else
        echo "FAIL $label"; status=1
    fi
done < "$here/expected.tsv"
exit "$status"
