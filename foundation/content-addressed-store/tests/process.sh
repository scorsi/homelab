#!/bin/sh
# Check that import ignores the owner and group of a file.
# This stays in shell because a scenario cannot change the file's owner and group.
# The other checks are scenarios in test.sexp.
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
create() { "$k" create "$1" 1 b3 none; }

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
