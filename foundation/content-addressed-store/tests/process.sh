#!/bin/sh
# Black-box tests. Each CLI invocation reopens the store.
set -eu
[ "$#" -eq 2 ] || { echo "usage: process.sh STORE_TOOL WORK" >&2; exit 2; }
k=$(realpath "$1")
repo=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd -P)
work=$(realpath -m "$2")
case "$work/" in "$repo/"*) exit 2;; esac
umask 077
export LC_ALL=C
mkdir -p "$work"
t=$(mktemp -d "$work/process.XXXXXXXX")
cd "$t"
echo "Process test evidence: $t"
[ "$("$k" hash-blob < /dev/null)" = b3:af1349b9f5f9a1a6a0404dea36dcc9499bcb25c9adc112b7cc9a93cae41f3262 ]
fail() { echo "$*" >&2; exit 1; }
mentions() {
    while IFS= read -r line || [ -n "$line" ]; do
        case "$line" in *"$1"*) return 0;; esac
    done < "$2"
    fail "missing diagnostic for $1 in $t/$2"
}
reject() {
    expected=$1
    shift
    if "$@" > diagnostic 2>&1; then fail "unexpected success: $*"; fi
    mentions "$expected" diagnostic
}
create() { "$k" create "$1" 1 b3 none; }
checksum() { sum=$(sha256sum < "$1"); printf '%s\n' "${sum%% *}"; }
object() {
    kind=${1%%,*}
    id=${1##*,}
    hex=${id#b3:}
    shard=${hex%"${hex#??}"}
    printf '%s/objects/%s/%s/%s\n' "$2" "$kind" "$shard" "$id"
}
flip() {
    off=$(( $(stat -c %s "$1") - 1 ))
    byte=$(od -An -tu1 -j "$off" -N1 "$1")
    chmod u+w "$1"
    printf "\\$(printf '%03o' "$((byte ^ 1))")" |
        dd of="$1" bs=1 count=1 seek="$off" conv=notrunc status=none
}
quarantined() {
    for candidate in "$1"/quarantine/*; do
        [ -f "$candidate" ] && [ "$(checksum "$candidate")" = "$2" ] && return 0
    done
    fail "quarantine did not preserve the damaged bytes"
}

mkdir fixture
printf 'original blob\n' > fixture/file
create damaged
blob=$("$k" put-blob damaged fixture/file)
tree=$("$k" import damaged fixture)
for ref in "$blob" "$tree"; do
    file=$(object "$ref" damaged)
    flip "$file"
    bad=$(checksum "$file")
    id=${ref##*,}
    reject "$id" "$k" read damaged "$ref"
    reject "$id" "$k" verify damaged check
    [ "$(checksum "$file")" = "$bad" ]
    case "$ref" in
        blob,*) repaired=$("$k" put-blob damaged fixture/file);;
        tree,*) repaired=$("$k" import damaged fixture);;
        *) fail "bad reference: $ref";;
    esac
    [ "$repaired" = "$ref" ]
    quarantined damaged "$bad"
    "$k" verify damaged check
done
echo 'PASS flipped_blob_tree_and_dedup_repair'

create old
[ "$("$k" put-blob old fixture/file)" = "$blob" ]
file=$(object "$blob" old)
flip "$file"
bad=$(checksum "$file")
# No store read or verify on the damaged store before the dedup hit.
[ "$("$k" put-blob old fixture/file)" = "$blob" ]
quarantined old "$bad"
"$k" verify old check
echo 'PASS dedup_rechecks_old_corrupt_copy'

create race
[ "$("$k" put-blob race fixture/file)" = "$blob" ]
file=$(object "$blob" race)
flip "$file"
bad=$(checksum "$file")
pids=
for n in 1 2 3 4 5 6 7 8; do
    (while [ ! -f repair-start ]; do sleep .001; done
     exec "$k" put-blob race fixture/file) > "repair-$n.ref" 2> "repair-$n.log" &
    pids="$pids $!"
done
: > repair-start
for pid in $pids; do wait "$pid"; done
notices=0
for n in 1 2 3 4 5 6 7 8; do
    IFS= read -r got < "repair-$n.ref"
    [ "$got" = "$blob" ]
    if [ -s "repair-$n.log" ]; then
        mentions "${blob##*,}" "repair-$n.log"
        notices=$((notices + 1))
    fi
done
[ "$notices" -eq 1 ]
set -- race/quarantine/*
[ "$#" -eq 1 ] && [ "$(checksum "$1")" = "$bad" ]
"$k" verify race check
echo 'PASS competing_repairs_preserve_one_damaged_copy'

create scrub
[ "$("$k" import scrub fixture)" = "$tree" ]
file=$(object "$blob" scrub)
flip "$file"
bad=$(checksum "$file")
reject "${blob##*,}" "$k" verify scrub quarantine
[ ! -e "$file" ]
quarantined scrub "$bad"
reject "${blob##*,}" "$k" verify scrub check
[ "$("$k" put-blob scrub fixture/file)" = "$blob" ]
"$k" verify scrub check
: > scrub/tmp/leftover
reject leftover "$k" verify scrub check
[ -f scrub/tmp/leftover ]
rm scrub/tmp/leftover
"$k" verify scrub check
echo 'PASS explicit_quarantine_and_missing_reference'

create shared
mkdir a b
cp fixture/file a/common
cp fixture/file b/common
echo A > a/unique
echo B > b/unique
# Keep the overlapping part substantial even on a memory-backed filesystem.
i=0
while [ "$i" -lt 32 ]; do
    echo "shared object $i" > "a/shared$i"
    cp "a/shared$i" "b/shared$i"
    i=$((i + 1))
done
pids=
i=0
for src in a b a b a b a b; do
    (while [ ! -f start ]; do sleep .001; done
     exec "$k" import shared "$src") > "$src.$i" &
    pids="$pids $!"
    i=$((i + 1))
done
: > start
for pid in $pids; do wait "$pid"; done
"$k" verify shared check
for src in a b; do
    set -- "$src".*
    IFS= read -r expected < "$1"
    for out in "$src".*; do IFS= read -r got < "$out"; [ "$got" = "$expected" ]; done
    "$k" materialize shared "$expected" "out-$src" writable
    [ "$(checksum "out-$src/unique")" = "$(checksum "$src/unique")" ]
    [ "$(checksum "out-$src/common")" = "$(checksum "$src/common")" ]
done
"$k" verify shared check
echo 'PASS overlapping_process_writers'

# Use subordinate ids to vary uid and gid independently without host
# privileges. Probe the mapping and filesystem before running assertions.
if unshare --user --map-auto --map-root-user sh -ec '
    touch owner-probe
    chown 1:0 owner-probe
    chown 0:1 owner-probe
    chown 0:0 owner-probe
' > owner-namespace.log 2>&1; then
    create ownership
    mkdir owner-source
    printf 'unchanged\n' > owner-source/file
    chmod 644 owner-source/file
    owner_ref=$("$k" import ownership owner-source)
    unshare --user --map-auto --map-root-user sh -ec '
        [ "$(stat -c %u:%g:%a owner-source/file)" = 0:0:644 ]
        for owner in 1:0 0:1; do
            chown "$owner" owner-source/file
            [ "$(stat -c %u:%g:%a owner-source/file)" = "$owner:644" ]
            [ "$("$1" import ownership owner-source)" = "$2" ]
        done
        chown 0:0 owner-source/file
    ' sh "$k" "$owner_ref"
    echo 'PASS import_ignores_owner_and_group'
else
    echo "SKIP owner/group change without host privileges (see $t/owner-namespace.log)"
fi

# CAP_MKNOD in a user namespace does not create device inodes. Bind an
# existing character device within a private mount namespace instead.
create devices
mkdir -p device-source/nested
touch device-source/nested/device
if unshare --user --map-root-user --mount --propagation private sh -ec '
    mount --bind /dev/null device-source/nested/device
    : > device-mounted
    [ -c device-source/nested/device ]
    if "$1" import devices device-source > device-import.log 2>&1; then exit 1; fi
    grep -F "special files cannot be imported:" device-import.log
    grep -F "device-source/nested/device" device-import.log
' sh "$k" > device-namespace.log 2>&1; then
    echo 'PASS import_rejects_character_device'
elif [ -f device-mounted ]; then
    fail "character device import did not reject with its path (see $t/device-namespace.log and device-import.log)"
else
    echo "SKIP device bind mount without host privileges (see $t/device-namespace.log)"
fi

# The first visible subtree proves import has entered publication. Distinct
# subtrees keep the writer publishing during the seeded scheduling jitter.
mkdir forest
i=0
while [ "$i" -lt 192 ]; do
    mkdir "forest/d$i"
    echo "$i" > "forest/d$i/data"
    i=$((i + 1))
done
seed=1709
i=0
while [ "$i" -lt 32 ]; do
    seed=$(( (seed * 25173 + 13849) % 65536 ))
    delay=$(printf '0.%06d' "$((seed % 8000))")
    root=crash-$seed
    create "$root"
    ack=$("$k" put-blob "$root" fixture/file)
    printf 'seed=%s delay_s=%s\n' "$seed" "$delay" >> crash-seeds
    "$k" import "$root" forest > "$root.ack" &
    pid=$!
    n=0
    while :; do
        set -- "$root"/objects/tree/*/b3:*
        [ ! -f "$1" ] || break
        if ! kill -0 "$pid" 2>/dev/null || [ "$n" -ge 5000 ]; then
            kill -KILL "$pid" 2>/dev/null || :
            wait "$pid" 2>/dev/null || :
            fail "subtree publication not observed (seed $seed)"
        fi
        sleep .001
        n=$((n + 1))
    done
    sleep "$delay"
    kill -KILL "$pid" || fail "missed publication (seed $seed)"
    rc=0
    wait "$pid" 2>/dev/null || rc=$?
    [ "$rc" -eq 137 ] && [ ! -s "$root.ack" ] || fail "missed kill (seed $seed)"
    "$k" read "$root" "$ack" > recovered
    [ "$(checksum recovered)" = "$(checksum fixture/file)" ]
    # Check before removing leftovers. Then check again: corruption/missing
    # references must never be masked by a legitimate temporary-file error.
    set -- "$root"/tmp/* "$root"/tmp/.[!.]* "$root"/tmp/..?*
    leftovers=0
    for f do [ ! -e "$f" ] || leftovers=1; done
    if [ "$leftovers" = 1 ]; then
        if "$k" verify "$root" check > "$root.log" 2>&1; then fail "unreported temporary"; fi
        for f do
            [ -e "$f" ] || continue
            mentions "${f##*/}" "$root.log"
            rm "$f"
        done
    fi
    "$k" verify "$root" check
    i=$((i + 1))
done
echo 'PASS seeded_sigkill_during_publication (32 seeds in crash-seeds)'
