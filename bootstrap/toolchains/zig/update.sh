# shellcheck shell=sh
# Sourced by tools/update.sh; base and name come from tools/common.sh.
# shellcheck disable=SC2154
update_zig() {
    [ "$#" -ge 3 ] || die "usage: update.sh WORK zig-x86_64-linux /path/to/minisign SIGNATURE_URL ARCHIVE_URL..."
    release_archive=archive.tar.xz
    verifier=$1 signature=$2
    shift 2
    case "$verifier" in /*) ;; *) die "minisign must be an explicit absolute path";; esac
    [ -f "$verifier" ] && [ -x "$verifier" ] || die "missing minisign: $verifier"
    for url do valid_url "$url" || die "invalid archive URL"; done
    expected=${1##*/}
    case "$expected" in "$name"-?*.tar.xz) ;; *) die "first URL must name a $name release archive";; esac
    printf '%s\n' "$@" > archive.url
    mirrors archive.url "$release_archive"
    download "$signature" archive.minisig
    # -Q emits only the authenticated trusted comment on successful verification.
    "$verifier" -QVm "$release_archive" -x archive.minisig -p "$base/toolchains/zig/zig.pub" > trusted-comment ||
        die "signature verification failed"
    tab=$(printf '\t')
    suffix="${tab}file:$expected${tab}hashed"
    IFS= read -r comment < trusted-comment || die "invalid Zig trusted comment"
    timestamp=${comment%"$suffix"}
    timestamp=${timestamp#timestamp:}
    case "$timestamp" in ''|*[!0-9]*) die "invalid Zig trusted comment";; esac
    need cmp
    printf 'timestamp:%s%s\n' "$timestamp" "$suffix" | cmp -s - trusted-comment ||
        die "invalid Zig trusted comment"
    sha256sum "$release_archive" > archive.sha256
    publish_pin archive
}
