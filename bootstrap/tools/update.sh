#!/bin/sh
# shellcheck source-path=SCRIPTDIR
set -eu
[ "$#" -ge 2 ] || { echo "usage: update.sh WORK PIN [toolchain arguments...]" >&2; exit 2; }
. "${0%/*}/common.sh"
setup "$1"
select_pin "$2"
shift 2
cd "$run"
case "$name" in
    zig-x86_64-linux)
        # shellcheck source=../toolchains/zig/update.sh
        . "$base/toolchains/zig/update.sh"
        update_zig "$@"
        ;;
esac
