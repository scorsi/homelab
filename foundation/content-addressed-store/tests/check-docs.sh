#!/bin/sh
# Compare the published known-answer table with the fixture and check its digests.
set -eu
[ "$#" -eq 1 ] || { echo "usage: check-docs.sh STORE_TOOL" >&2; exit 2; }
case "$1" in /*) [ -x "$1" ] || exit 2;; *) exit 2;; esac
project=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd -P)
header='| Object | Canonical hex | Id |'
expected=$(LC_ALL=C awk -F '\t' -v header="$header" '
    BEGIN { print header; print "|---|---|---|" }
    { printf "| %s | `%s` | `%s` |\n", $1, $2, $3 }
' "$project/tests/canonical.tsv")
published=$(sed -n "/^$header$/,/^$/p" "$project/docs/canonical.md")
if [ "$expected" != "$published" ]; then
    echo "docs/canonical.md: known-answer table differs from tests/canonical.tsv" >&2
    exit 1
fi

# Decode fixture bytes independently. Keep the fixture's ids as the oracle,
# including for structured objects whose canonical bytes hash like a blob.
while IFS="$(printf '\t')" read -r name hex id; do
    octal=$(LC_ALL=C awk -v hex="$hex" '
        BEGIN {
            if (hex == "-") exit
            if (hex !~ /^([0-9a-f][0-9a-f])+$/) exit 1
            digits = "0123456789abcdef"
            for (i = 1; i < length(hex); i += 2)
                printf "\\0%03o", 16 * (index(digits, substr(hex, i, 1)) - 1) \
                    + index(digits, substr(hex, i + 1, 1)) - 1
        }')
    if [ "$(printf '%b' "$octal" | "$1" hash-blob)" != "$id" ]; then
        echo "docs/canonical.md: hash disagrees with known answer for $name" >&2
        exit 1
    fi
done < "$project/tests/canonical.tsv"
echo 'PASS canonical documentation and fixture digests'
