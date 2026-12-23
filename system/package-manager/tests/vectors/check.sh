#!/bin/sh
set -eu
[ "$#" -eq 1 ] || { echo "usage: check.sh /absolute/path/to/cas-test-tool" >&2; exit 2; }
here=$(CDPATH= cd -- "$(dirname "$0")" && pwd -P)
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT

perl "$here/encode.pl" "$1" "$work"
status=0
for file in accepted.tsv refused.tsv; do
    diff -u "$here/$file" "$work/$file" || status=1
done
exit "$status"
