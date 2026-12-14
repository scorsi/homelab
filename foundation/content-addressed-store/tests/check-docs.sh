#!/bin/sh
# Compare the published known-answer table with the fixture without building Store.
set -eu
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
