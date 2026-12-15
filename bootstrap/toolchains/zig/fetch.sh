# shellcheck shell=sh
# Sourced after setup and Zig pin selection.
# base comes from tools/common.sh.
# shellcheck disable=SC2154
fetch_zig() {
    need tar xz env uname
    [ "$(uname -sm)" = "Linux x86_64" ] || die "requires x86_64-linux"
    snapshot_pin archive
    fetch_archive archive.tar.xz archive
    mkdir zig zig/distribution
    env -i PATH="$PATH" tar -xJf archive.tar.xz --strip-components=1 -C zig/distribution
    rm -- archive.tar.xz
    cp "$base/toolchains/zig/run.sh" "$base/toolchains/zig/c-run.sh" zig/
}
