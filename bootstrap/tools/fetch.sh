#!/bin/sh
# shellcheck source-path=SCRIPTDIR
set -eu
[ "$#" -ge 2 ] || { echo "usage: fetch.sh WORK PIN [toolchain arguments...]" >&2; exit 2; }
. "${0%/*}/common.sh"
setup "$1"
select_pin "$2"
shift 2
cd "$run"
# shellcheck source=../toolchains/zig/fetch.sh
. "$base/toolchains/zig/fetch.sh"
case "$name" in
    zig-x86_64-linux)
        [ "$#" -eq 0 ] || die "usage: fetch.sh WORK zig-x86_64-linux"
        fetch_zig
        printf 'Zig: %s/zig/run.sh\n' "$run"
        ;;
    *) die "not a standalone toolchain pin: $name" ;;
esac
