#!/bin/sh
set -eu
tool_dir=$(CDPATH='' cd -- "${0%/*}" && pwd -P)
# The build engine recreates the working directory for each action. Bootstrap
# and direct calls keep their caches in the caller's private working directory.
work=$(pwd -P)/.zig-cache
mkdir -p -- "$work/home" "$work/tmp"
exec env -i PATH="$PATH" HOME="$work/home" TMPDIR="$work/tmp" LC_ALL=C \
    ZIG_LOCAL_CACHE_DIR="$work/local" ZIG_GLOBAL_CACHE_DIR="$work/global" \
    "$tool_dir/distribution/zig" "$@"
