# shellcheck shell=sh
# Sourced by tools/fetch.sh and tools/build.sh with the shared runtime functions.
# run comes from tools/common.sh.
# shellcheck disable=SC2154
fetch_rust_archives() {
    need tar xz env uname
    [ "$(uname -sm)" = "Linux x86_64" ] || die "requires x86_64-linux"
    select_pin rust-x86_64-linux
    snapshot_pin archive rust-std
    fetch_archive archive.tar.xz archive
    fetch_archive rust-std.tar.xz rust-std
}

# The compiler and its standard library for the host target only. The compiler's shared
# libraries need the compat glibc profile, zlib and libgcc_s from the C runtime.
prepare_rust() {
    mkdir rust rust/distribution rust/home rust/tmp rust/unpack
    env -i PATH="$PATH" tar -xJf archive.tar.xz --strip-components=2 -C rust/unpack
    mv rust/unpack/bin rust/unpack/lib rust/distribution/
    sysroot_target=rust/distribution/lib/rustlib/x86_64-unknown-linux-gnu
    env -i PATH="$PATH" tar -xJf rust-std.tar.xz --strip-components=5 -C "$sysroot_target"
    rm -rf -- rust/unpack archive.tar.xz rust-std.tar.xz
    test -d "$sysroot_target/lib" || die "Rust standard library missing after extraction"
    cp "$base/toolchains/rust/run.sh" rust/run.sh
    cp "$base/toolchains/rust/driver.sh" rust/driver.sh
    chmod 700 rust/driver.sh
}
