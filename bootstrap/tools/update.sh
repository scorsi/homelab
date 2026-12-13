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
    rust-x86_64-linux)
        # shellcheck source=../toolchains/rust/update.sh
        . "$base/toolchains/rust/update.sh"
        update_rust "$@"
        ;;
    glibc-runtime-x86_64-linux)
        # shellcheck source=../toolchains/glibc-runtime/update.sh
        . "$base/toolchains/glibc-runtime/update.sh"
        update_glibc_runtime "$@"
        ;;
    ocaml-x86_64-linux)
        # shellcheck source=../toolchains/glibc-runtime/update.sh
        . "$base/toolchains/glibc-runtime/update.sh"
        # shellcheck source=../toolchains/ocaml/update.sh
        . "$base/toolchains/ocaml/update.sh"
        update_ocaml "$@"
        ;;
esac
