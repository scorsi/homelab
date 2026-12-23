#!/bin/sh
# Usage: inject-install.sh PACKAGE CAS STORE CANDIDATE TREE ROOT SYSCALL ERRNO WHEN EVIDENCE [tree-read]
# Run from host acceptance (Linux strace with syscall injection on PATH).
# ROOT's parent must be an empty dedicated directory. EVIDENCE is new and
# outside that directory.
set -eu
[ "$#" -eq 10 ] || [ "$#" -eq 11 ] || { sed -n '2p' "$0" >&2; exit 2; }
package=$1 cas=$2 store=$3 candidate=$4 tree=$5 root=$6 syscall=$7 errno=$8 when=$9
shift 9
evidence=$1
site=${2-}
parent=${root%/*}
command -v strace > /dev/null || { echo 'strace is needed for syscall injection' >&2; exit 2; }
if [ ! -d "$parent" ] || [ -n "$(ls -A -- "$parent")" ]; then
    echo 'the destination parent must be an empty directory' >&2
    exit 2
fi
case "$evidence/" in "$parent/"*) echo 'EVIDENCE must be outside the destination parent' >&2; exit 2;; esac
mkdir -- "$evidence"

status=0
trace_calls=$syscall
if [ "$site" = tree-read ]; then trace_calls=$syscall,mkdir,mkdirat; fi
strace -f -qq -o "$evidence/injected.trace" -e "trace=$trace_calls" \
    -e "inject=$syscall:error=$errno:when=$when" \
    env -i "$package" install --store "$store" --candidate "$candidate" --root "$root" \
    > "$evidence/install.out" 2> "$evidence/install.err" || status=$?
printf '%s\n' "$status" > "$evidence/install.status"
grep -qF '(INJECTED)' "$evidence/injected.trace" || { echo "fault did not fire in $syscall" >&2; exit 1; }
if [ "$site" = tree-read ] && {
    [ "$status" -ne 1 ] || [ -s "$evidence/install.out" ] ||
        ! grep -Eq '^error store .*Input/output error' "$evidence/install.err" ||
        grep -Eq '^([0-9]+ +)?mkdir(at)?\(' "$evidence/injected.trace" ||
        [ -n "$(ls -A "$parent")" ]
}; then
    echo 'an injected preflight tree read error must be reported before any staging is created' >&2
    exit 1
fi
if [ "$status" -eq 0 ] || {
    # Failure to report a completed installation is the documented sole
    # exception to the no-root-on-error rule.
    [ "$status" -eq 1 ] && [ -d "$root" ] &&
        grep -Eq '^([0-9]+ +)?write(v)?\(1,.*\(INJECTED\)$' "$evidence/injected.trace" &&
        grep -qxF 'error system Input/output error' "$evidence/install.err"
}; then
    "$cas" create "$evidence/import" 1 b3 none
    actual=$("$cas" import "$evidence/import" "$root")
    if [ "$actual" != "$tree" ]; then
        printf 'published root import is %s, expected %s\n' "$actual" "$tree" >&2
        exit 1
    fi
    "$cas" materialize "$store" "$tree" "$evidence/expected-root" readonly
    find "$evidence/expected-root" -printf '%P\t%m\n' | LC_ALL=C sort > "$evidence/expected.modes"
    find "$root" -printf '%P\t%m\n' | LC_ALL=C sort > "$evidence/installed.modes"
    diff -u "$evidence/expected.modes" "$evidence/installed.modes"
    test "$(ls -A "$parent")" = "${root##*/}"
else
    test "$status" -eq 1 || { echo "unexpected exit status: $status" >&2; exit 1; }
    test ! -e "$root" && test ! -L "$root" || { echo 'failed installation left a root' >&2; exit 1; }
    for path in "$parent"/.[!.]* "$parent"/..?* "$parent"/*; do
        [ -e "$path" ] || [ -L "$path" ] || continue
        grep -qF "error install cannot remove $path: " "$evidence/install.err" ||
            { echo "failed installation left unreported staging: $path" >&2; exit 1; }
    done
fi
if [ "$syscall" = getdents64 ] && {
    [ "$status" -ne 1 ] || ! grep -Eq '^error install .*: Input/output error$' "$evidence/install.err"
}; then
    echo 'an injected directory read error must fail installation with an I/O diagnostic' >&2
    exit 1
fi
