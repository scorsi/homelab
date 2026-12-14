#!/bin/sh
set -eu
tool_dir=$(CDPATH='' cd -- "${0%/*}" && pwd -P)
GLIBC_RUNTIME_DIR=${tool_dir%/*}/glibc-runtime
# shellcheck source=../glibc-runtime/env.sh
. "$GLIBC_RUNTIME_DIR/env.sh"
# Rust's GNU target requests GCC's unwinder. Use Zig's bundled LLVM unwinder.
for arg do
    shift
    case "$arg" in -lgcc_s) set -- "$@" -lunwind;; *) set -- "$@" "$arg";; esac
done
exec "${tool_dir%/*}/zig/run.sh" cc -target "$GLIBC_TARGET" \
    -Xlinker --dynamic-linker -Xlinker "$GLIBC_LOADER" \
    -Xlinker -rpath -Xlinker "$GLIBC_LIBDIR" "$@"
