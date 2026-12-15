#!/bin/sh
set -eu
tool_dir=$(CDPATH='' cd -- "${0%/*}" && pwd -P)
GLIBC_RUNTIME_DIR=${tool_dir%/*}/glibc-runtime
# shellcheck source=../glibc-runtime/env.sh
. "$GLIBC_RUNTIME_DIR/env.sh"
if [ "${1-}" = --hlab-cc ]; then
    shift
    exec "$tool_dir/../zig/run.sh" cc -target "$GLIBC_TARGET" "-I$tool_dir/distribution/lib" "$@"
fi
# Debian's ocamlopt invokes its configured gcc, as, ld and ar by name.
exec env -i PATH="$tool_dir/drivers" BOOTSTRAP_PATH="$PATH" \
    HOME="$tool_dir/home" TMPDIR="$tool_dir/tmp" LC_ALL=C OCAMLLIB="$tool_dir/distribution/lib" \
    "$GLIBC_LOADER" --library-path "$GLIBC_LIBDIR" "$tool_dir/distribution/ocamlopt.opt" "$@"
