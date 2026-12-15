#!/bin/sh
# Link a C ABI test with the pinned Zig and glibc components.
set -eu
tool_dir=$(CDPATH='' cd -- "${0%/*}" && pwd -P)
GLIBC_RUNTIME_DIR=${tool_dir%/*}/glibc-runtime
# shellcheck source=../glibc-runtime/env.sh
. "$GLIBC_RUNTIME_DIR/env.sh"
exec "$tool_dir/run.sh" cc -target "$GLIBC_TARGET" \
    -Xlinker --dynamic-linker -Xlinker "$GLIBC_LOADER" \
    -Xlinker -rpath -Xlinker "$GLIBC_LIBDIR" "$@"
