# shellcheck shell=sh
# Sourced by tools/fetch.sh and tools/build.sh with the Zig fetch function.
# base and run come from tools/common.sh.
# shellcheck disable=SC2154
fetch_glibc_runtime() (
    select_pin glibc-runtime-x86_64-linux
    snapshot_pin "$@"
    for package do fetch_archive "$package.deb" "$package"; done
)

fetch_zig_pin() (
    [ "$1" = zig-x86_64-linux ] || die "unsupported Zig pin: $1"
    select_pin "$1"
    fetch_zig
)

# Debian binary package format 2.0: check the members and the version with the pinned
# archiver, then copy the verified package's payload. No package script is extracted.
deb_data() (
    zig=$run/zig/run.sh
    archive=$PWD/$1 output=$PWD/$2
    scratch=$(mktemp -d "$run/.deb-data.XXXXXXXX")
    trap 'rm -rf -- "$scratch"' 0
    cd "$scratch" || exit 1
    members=$("$zig" ar t "$archive") || die "unreadable Debian package: $1"
    [ "$members" = "$(printf 'debian-binary\ncontrol.tar.xz\ndata.tar.xz')" ] ||
        die "unsupported Debian package: $1"
    [ "$("$zig" ar p "$archive" debian-binary)" = 2.0 ] || die "unsupported Debian package: $1"
    "$zig" ar p "$archive" data.tar.xz > "$output"
)

prepare_glibc_runtime() {
    libc_profile=$1
    shift
    GLIBC_RUNTIME_DIR=$run/glibc-runtime
    mkdir "$GLIBC_RUNTIME_DIR"
    cp "$base/toolchains/glibc-runtime/env.sh" "$GLIBC_RUNTIME_DIR/env.sh"
    # shellcheck source=../toolchains/glibc-runtime/env.sh
    . "$GLIBC_RUNTIME_DIR/env.sh"
    mkdir "$GLIBC_LIBDIR"
    for package do
        case "$package" in
            libc6) extract_glibc_libc "$libc_profile" ;;
            zlib1g) extract_glibc_libraries zlib1g libz.so.1 libz.so.1.3.1 ;;
            libzstd1) extract_glibc_libraries libzstd1 libzstd.so.1 libzstd.so.1.5.7 ;;
            libgcc-s1) extract_glibc_libraries libgcc-s1 libgcc_s.so.1 ;;
            *) die "unsupported glibc runtime package: $package" ;;
        esac
    done
}

extract_glibc_libc() {
    case "$1" in
        core) set -- ;;
        compat) set -- libdl.so.2 libpthread.so.0 librt.so.1 ;;
        *) die "unsupported glibc profile: $1" ;;
    esac
    extract_glibc_libraries libc6 "${GLIBC_LOADER##*/}" libc.so.6 libm.so.6 "$@"
}

extract_glibc_libraries() (
    archive=$1
    shift
    for library do
        shift
        set -- "$@" "./usr/lib/x86_64-linux-gnu/$library"
    done
    deb_data "$archive.deb" "$archive.tar.xz"
    env -i PATH="$PATH" tar -xJf "$archive.tar.xz" --strip-components=4 -C "$GLIBC_LIBDIR" "$@"
    rm -- "$archive.deb" "$archive.tar.xz"
)
