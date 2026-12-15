#!/bin/sh
set -eu
tool_dir=$(CDPATH='' cd -- "${0%/*}" && pwd -P)
GLIBC_RUNTIME_DIR=${tool_dir%/*}/glibc-runtime
# shellcheck source=../glibc-runtime/env.sh
. "$GLIBC_RUNTIME_DIR/env.sh"
# Debian's ocamlopt invokes its configured gcc, as, ld and ar by name.
ocamlopt() {
    work=$(pwd -P)/.ocaml-work
    mkdir -p -- "$work/home" "$work/tmp"
    exec env -i PATH="$tool_dir/drivers" BOOTSTRAP_PATH="$PATH" \
        HOME="$work/home" TMPDIR="$work/tmp" LC_ALL=C OCAMLLIB="$tool_dir/distribution/lib" \
        "$GLIBC_LOADER" --library-path "$GLIBC_LIBDIR" "$tool_dir/distribution/ocamlopt.opt" "$@"
}
case "${1-}" in
    --hlab-cc)
        shift
        exec "$tool_dir/../zig/run.sh" cc -target "$GLIBC_TARGET" "-I$tool_dir/distribution/lib" "$@"
        ;;
    --hlab-ar)
        shift
        exec "$tool_dir/../zig/run.sh" ar "$@"
        ;;
    --hlab-link-distribution)
        launcher=$2 script=$3 elf=$4 loader=$5 libc=$6 libm=$7
        shift 7
        (ocamlopt -o "$elf" "$@")
        printf '%s\n' "$script" > "$launcher"
        cp -- "$GLIBC_LOADER" "$loader"
        cp -- "$GLIBC_LIBDIR/libc.so.6" "$libc"
        cp -- "$GLIBC_LIBDIR/libm.so.6" "$libm"
        chmod 755 "$launcher" "$loader"
        chmod 644 "$elf" "$libc" "$libm"
        ;;
    *) ocamlopt "$@" ;;
esac
