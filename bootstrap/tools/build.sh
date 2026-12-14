#!/bin/sh
# shellcheck source-path=SCRIPTDIR
set -eu
usage() { echo "usage: build.sh WORK zig-x86_64-linux rust-x86_64-linux ocaml-x86_64-linux" >&2; exit 2; }
[ "$#" -eq 4 ] || usage
[ "$2" = zig-x86_64-linux ] && [ "$3" = rust-x86_64-linux ] && [ "$4" = ocaml-x86_64-linux ] || usage
. "${0%/*}/common.sh"
setup "$1"
cd "$run"
# shellcheck source=../toolchains/zig/fetch.sh
. "$base/toolchains/zig/fetch.sh"
# shellcheck source=../toolchains/glibc-runtime/fetch.sh
. "$base/toolchains/glibc-runtime/fetch.sh"
# shellcheck source=../toolchains/rust/fetch.sh
. "$base/toolchains/rust/fetch.sh"
# shellcheck source=../toolchains/ocaml/fetch.sh
. "$base/toolchains/ocaml/fetch.sh"
# Zig first: every main archive is named archive.tar.xz until it is extracted.
fetch_zig_pin "$2"
fetch_rust_archives
fetch_ocaml_archives
fetch_glibc_runtime libc6 zlib1g libzstd1 libgcc-s1
prepare_glibc_runtime compat libc6 zlib1g libzstd1 libgcc-s1
prepare_rust
prepare_ocaml
printf 'Zig: %s/zig/run.sh\nRust: %s/rust/run.sh\nOCaml: %s/ocaml/run.sh\n' "$run" "$run" "$run"
printf 'glibc runtime policy: %s/glibc-runtime/env\n' "$run"
# shellcheck source=../steps/content-addressed-store.sh
. "$base/steps/content-addressed-store.sh"
# shellcheck source=../steps/build-engine.sh
. "$base/steps/build-engine.sh"
