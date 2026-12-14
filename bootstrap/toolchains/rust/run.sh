#!/bin/sh
set -eu
tool_dir=$(CDPATH='' cd -- "${0%/*}" && pwd -P)
GLIBC_RUNTIME_DIR=${tool_dir%/*}/glibc-runtime
# shellcheck source=../glibc-runtime/env.sh
. "$GLIBC_RUNTIME_DIR/env.sh"
# The pinned loader runs rustc, so the sysroot is given rather than derived from the executable.
# rustc invokes the linker the caller selects; it finds it on the caller's PATH.
exec env -i PATH="$PATH" HOME="$tool_dir/home" TMPDIR="$tool_dir/tmp" LC_ALL=C \
    "$GLIBC_LOADER" --library-path "$GLIBC_LIBDIR" \
    "$tool_dir/distribution/bin/rustc" --sysroot "$tool_dir/distribution" "$@"
