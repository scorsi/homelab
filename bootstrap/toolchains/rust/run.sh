#!/bin/sh
set -eu
tool_dir=$(CDPATH='' cd -- "${0%/*}" && pwd -P)
GLIBC_RUNTIME_DIR=${tool_dir%/*}/glibc-runtime
# shellcheck source=../glibc-runtime/env.sh
. "$GLIBC_RUNTIME_DIR/env.sh"
work=$(pwd -P)/.rust-work
mkdir -p -- "$work/home" "$work/tmp"
# The pinned loader runs rustc, so the sysroot is given rather than derived from the executable.
exec env -i PATH="$PATH" HOME="$work/home" TMPDIR="$work/tmp" LC_ALL=C \
    "$GLIBC_LOADER" --library-path "$GLIBC_LIBDIR" \
    "$tool_dir/distribution/bin/rustc" --sysroot "$tool_dir/distribution" \
    "-Clinker=$tool_dir/driver.sh" -Clinker-flavor=gcc "$@"
