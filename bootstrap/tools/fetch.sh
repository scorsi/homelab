#!/bin/sh
# shellcheck source-path=SCRIPTDIR
set -eu
[ "$#" -ge 2 ] || { echo "usage: fetch.sh WORK PIN [toolchain arguments...]" >&2; exit 2; }
. "${0%/*}/common.sh"
setup "$1"
select_pin "$2"
shift 2
cd "$run"
# shellcheck source=../toolchains/zig/fetch.sh
. "$base/toolchains/zig/fetch.sh"
case "$name" in
    zig-x86_64-linux)
        [ "$#" -eq 0 ] || die "usage: fetch.sh WORK zig-x86_64-linux"
        fetch_zig
        printf 'Zig: %s/zig/run.sh\n' "$run"
        ;;
    rust-x86_64-linux)
        [ "$#" -eq 1 ] || die "usage: fetch.sh WORK rust-x86_64-linux zig-x86_64-linux"
        # shellcheck source=../toolchains/glibc-runtime/fetch.sh
        . "$base/toolchains/glibc-runtime/fetch.sh"
        # shellcheck source=../toolchains/rust/fetch.sh
        . "$base/toolchains/rust/fetch.sh"
        # Zig first: every main archive is named archive.tar.xz until it is extracted.
        fetch_zig_pin "$1"
        fetch_rust_archives
        fetch_glibc_runtime libc6 zlib1g libgcc-s1
        prepare_glibc_runtime compat libc6 zlib1g libgcc-s1
        prepare_rust
        printf 'Zig: %s/zig/run.sh\nRust: %s/rust/run.sh\n' "$run" "$run"
        printf 'glibc runtime policy: %s/glibc-runtime/env.sh\n' "$run"
        ;;
    ocaml-x86_64-linux)
        [ "$#" -eq 1 ] || die "usage: fetch.sh WORK ocaml-x86_64-linux zig-x86_64-linux"
        # shellcheck source=../toolchains/glibc-runtime/fetch.sh
        . "$base/toolchains/glibc-runtime/fetch.sh"
        # shellcheck source=../toolchains/ocaml/fetch.sh
        . "$base/toolchains/ocaml/fetch.sh"
        fetch_zig_pin "$1"
        fetch_ocaml_archives
        fetch_glibc_runtime libc6 libzstd1
        prepare_glibc_runtime core libc6 libzstd1
        prepare_ocaml
        printf 'Zig: %s/zig/run.sh\nOCaml: %s/ocaml/run.sh\n' "$run" "$run"
        printf 'glibc runtime policy: %s/glibc-runtime/env.sh\n' "$run"
        ;;
    *) die "not a standalone toolchain pin: $name" ;;
esac
