#!/bin/sh
# Compare the package and candidate node vectors with a fresh generation.
set -eu
[ "$#" -eq 1 ] || { echo "usage: check.sh /absolute/path/to/cas-test-tool" >&2; exit 2; }
here=$(CDPATH= cd -- "$(dirname "$0")" && pwd -P)
work=$(mktemp -d "${TMPDIR:-/tmp}/package-node-vectors.XXXXXXXX")
trap 'rm -f -- "$work/accepted.tsv" "$work/refused.tsv"; rmdir -- "$work"' EXIT

perl "$here/encode.pl" "$1" "$work"
status=0
for file in accepted.tsv refused.tsv; do
    case "$file" in
        accepted.tsv) expected=15;;
        refused.tsv) expected=53;;
    esac
    actual=$(wc -l < "$work/$file")
    if [ "$actual" -ne "$expected" ]; then
        printf 'FAIL %s: expected %s vectors, got %s\n' "$file" "$expected" "$actual" >&2
        status=1
    fi
    diff -u "$here/$file" "$work/$file" || status=1
done
[ "$status" -eq 0 ] || exit "$status"
printf 'PASS package and candidate node vectors match\n'
