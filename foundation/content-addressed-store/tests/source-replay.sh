#!/bin/sh
# Exercise the compiled CLI against the source tree. Run in private scratch.
set -eu
[ "$#" -eq 2 ] || { echo "usage: source-replay.sh STORE_TOOL WORK" >&2; exit 2; }
k=$(realpath "$1")
project=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd -P)
src=$project/src
repo=$(CDPATH= cd -- "$project/../.." && pwd -P)
work=$(realpath -m "$2")
case "$work/" in "$repo/"*) exit 2;; esac
umask 077
export LC_ALL=C
mkdir -p "$work"
t=$(mktemp -d "$work/source.XXXXXXXX")
cd "$t"
tool() { "$k" "$@"; }
tool create "$t/store" 1 b3 none
ref=$(tool import "$t/store" "$src")
echo "Source tree: $ref"
for mode in writable readonly; do
    dest=$t/$mode
    tool materialize "$t/store" "$ref" "$dest" "$mode"
    diff -r --no-dereference "$src" "$dest"
    # diff checks bytes and links, not mode bits. Only the source file's
    # owner-execute bit matters; directories always get the executable mode.
    # Inspect actual bits even when run as root, including the root directory.
    (cd "$src" && find . \( -type f -o -type d \) -exec sh -ec '
        dest=$1 mode=$2; shift 2
        for p do
            src_bits=$((0$(stat -c %a "$p")))
            dst_bits=$((0$(stat -c %a "$dest/$p")))
            expected=$((0444))
            if [ -d "$p" ] || [ "$((src_bits & 0100))" -ne 0 ]; then
                expected=$((expected | 0111))
            fi
            if [ "$mode" = writable ]; then expected=$((expected | 0200)); fi
            if [ "$dst_bits" -ne "$expected" ]; then
                printf "%s: %s replay mode %o, expected %o\n" "$p" "$mode" "$dst_bits" "$expected" >&2
                exit 1
            fi
        done
    ' sh "$dest" "$mode" {} +)
done
find writable -type f -exec touch -d @123456789 {} +
[ "$(tool import "$t/store" "$t/writable")" = "$ref" ]
echo 'PASS source_round_trip_modes_and_mtime'

original=$src/lib.rs
blob=$(tool put-blob "$t/store" "$original")
id=${blob##*,}
hex=${id#b3:}
obj=$t/store/objects/blob/${hex%"${hex#??}"}/$id
off=$(( $(stat -c %s "$obj") - 1 ))
byte=$(od -An -tu1 -j "$off" -N1 "$obj")
chmod u+w "$obj"
printf "\\$(printf '%03o' "$((byte ^ 1))")" |
    dd of="$obj" bs=1 count=1 seek="$off" conv=notrunc status=none
if tool read "$t/store" "$blob" > rejected.bytes 2> read.error; then exit 1; fi
grep -F -- "$id" read.error
if tool verify "$t/store" check > verify.error 2>&1; then exit 1; fi
grep -F -- "$id" verify.error
[ "$(tool put-blob "$t/store" "$original")" = "$blob" ]
tool verify "$t/store" check
tool read "$t/store" "$blob" > recovered
cmp "$original" recovered
echo 'PASS source_blob_corruption_and_repair'
