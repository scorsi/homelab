# shellcheck shell=sh
# Sourced by tools/update.sh; base comes from tools/common.sh.
# shellcheck disable=SC2154
update_rust() {
    [ "$#" -eq 3 ] || die "usage: update.sh WORK rust-x86_64-linux /path/to/gpgv RUSTC_URL RUST_STD_URL"
    verifier=$1
    case "$verifier" in /*) ;; *) die "gpgv must be an explicit absolute path";; esac
    [ -f "$verifier" ] && [ -x "$verifier" ] || die "missing gpgv: $verifier"
    need tar xz env
    mkdir home
    authenticate_rust archive rustc "$2"
    authenticate_rust rust-std rust-std "$3"
    publish_pin archive rust-std
}

# A detached signature does not name its file: after verifying it, check that the archive's
# top directory is the release the URL names.
authenticate_rust() {
    artifact=$1 component=$2 url=$3
    valid_url "$url" || die "invalid archive URL"
    release=${url##*/}
    release=${release%.tar.xz}
    case "$release" in "$component"-?*-x86_64-unknown-linux-gnu) ;;
        *) die "URL must name a $component x86_64-unknown-linux-gnu archive";; esac
    printf '%s\n' "$url" > "$artifact.url"
    download "$url" "$artifact.tar.xz"
    download "$url.asc" "$artifact.tar.xz.asc"
    env -i HOME="$PWD/home" LC_ALL=C "$verifier" --homedir "$PWD/home" \
        --keyring "$base/toolchains/rust/rust-key.gpg" "$artifact.tar.xz.asc" "$artifact.tar.xz" ||
        die "signature verification failed: $url"
    env -i PATH="$PATH" tar -tJf "$artifact.tar.xz" > "$artifact.list" || die "unreadable archive: $url"
    while IFS= read -r entry; do
        case "$entry" in "$release"|"$release"/*) ;; *) die "archive is not $release: $entry";; esac
    done < "$artifact.list"
    sha256sum "$artifact.tar.xz" > "$artifact.sha256"
}
