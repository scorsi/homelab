#!/bin/sh
set -eu
tool_dir=$(CDPATH='' cd -- "${0%/*}" && pwd -P)
# The build engine recreates the working directory for each action. Bootstrap
# and direct calls keep their caches in the caller's private working directory.
cache=$(pwd -P)/.zig-cache
exec env -i PATH="$PATH" HOME="$tool_dir/home" TMPDIR="$tool_dir/tmp" LC_ALL=C \
    ZIG_LOCAL_CACHE_DIR="$cache/local" ZIG_GLOBAL_CACHE_DIR="$cache/global" \
    "$tool_dir/distribution/zig" "$@"
