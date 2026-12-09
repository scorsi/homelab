#!/bin/sh
set -eu
tool_dir=$(CDPATH='' cd -- "${0%/*}" && pwd -P)
exec env -i PATH="$PATH" HOME="$tool_dir/home" TMPDIR="$tool_dir/tmp" LC_ALL=C \
    ZIG_LOCAL_CACHE_DIR="$tool_dir/local-cache" ZIG_GLOBAL_CACHE_DIR="$tool_dir/global-cache" \
    "$tool_dir/distribution/zig" "$@"
