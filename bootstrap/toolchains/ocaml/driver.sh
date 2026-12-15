#!/bin/sh
set -eu
tool_dir=$(CDPATH='' cd -- "${0%/*}/.." && pwd -P)
zig=$tool_dir/../zig/run.sh
GLIBC_RUNTIME_DIR=${tool_dir%/*}/glibc-runtime
# shellcheck source=../glibc-runtime/env.sh
. "$GLIBC_RUNTIME_DIR/env.sh"
# Only Zig's launcher needs the caller's PATH, to find env.
export PATH="$BOOTSTRAP_PATH"
case "${0##*/}" in
    x86_64-linux-gnu-ar)
        exec "$zig" ar "$@"
        ;;
    x86_64-linux-gnu-as)
        exec "$zig" cc -target "$GLIBC_TARGET" -c "$@"
        ;;
    x86_64-linux-gnu-ld)
        exec "$zig" cc -target "$GLIBC_TARGET" -nostdlib "$@"
        ;;
    x86_64-linux-gnu-gcc)
        for arg do
            case "$arg" in
                # The distribution launches the linked ELF with its sibling loader.
                -c|-S|-E|-Wl,--no-dynamic-linker) exec "$zig" cc -target "$GLIBC_TARGET" "$@" ;;
            esac
        done
        exec "$zig" cc -target "$GLIBC_TARGET" \
            -Xlinker --dynamic-linker -Xlinker "$GLIBC_LOADER" \
            -Xlinker -rpath -Xlinker "$GLIBC_LIBDIR" "$@"
        ;;
    *) exit 2 ;;
esac
