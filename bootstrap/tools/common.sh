# shellcheck shell=sh
# Shared by the bootstrap commands. Run from a trusted checkout on Linux.
die() { echo "$*" >&2; exit 1; }
need() {
    for tool do
        command -v "$tool" >/dev/null || die "missing prerequisite: $tool"
    done
}

setup_run() {
    need sh dirname realpath mkdir mktemp curl sha256sum mv rm cp cat chmod
    [ -n "$1" ] || die "work directory is required"
    work=$(realpath -m -- "$1")
    case "$work/" in "$2/"*) die "work directory must be outside the checkout";; esac
    umask 077
    mkdir -p -- "$work"
    # Used by the entry points after sourcing this file.
    # shellcheck disable=SC2034
    run=$(mktemp -d -- "$work/run.XXXXXXXX")
    export LC_ALL=C
}

setup() {
    need dirname
    base=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd -P)
    setup_run "$1" "${base%/*}"
}

select_pin() {
    name=$1
    case "$name" in
        zig-x86_64-linux|rust-x86_64-linux|ocaml-x86_64-linux|glibc-runtime-x86_64-linux) ;;
        *) die "unsupported pin: $name" ;;
    esac
    pin=$base/pins/$name
}

valid_url() {
    case "$1" in *[[:space:]]*) return 1;; https://?*|file:///?*) return 0;; *) return 1;; esac
}

# Resolve the active directory once, then use only this run's private copy.
# If an exchange removes the old files during the copy, fail before fetching.
snapshot_pin() {
    pin_snapshot=$run/pins/$name
    mkdir -p -- "$pin_snapshot"
    (
        cd -P -- "$pin" || exit 1
        for artifact do
            cp -- "$artifact.sha256" "$artifact.url" "$pin_snapshot/" || exit 1
        done
    ) || die "cannot snapshot pin $name; check the pin files or retry after the update"
}

# Verify a private copy, including when reusing an archive from the cache.
fetch_archive() {
    archive=$1 artifact=$2
    exec 3< "$pin_snapshot/$artifact.sha256"
    IFS= read -r line <&3 || die "invalid checksum manifest"
    if IFS= read -r extra <&3 || [ -n "$extra" ]; then die "extra checksum data"; fi
    exec 3<&-
    digest=${line%% *}
    case "$digest" in *[!0-9a-f]*) die "invalid digest";; esac
    [ "${#digest}" = 64 ] && [ "$line" = "$digest  $archive" ] || die "invalid checksum manifest"
    cache_dir=$work/cache/sha256
    cache=$cache_dir/$digest
    if [ -f "$cache" ]; then
        cp -- "$cache" "$archive"
    else
        mirrors "$pin_snapshot/$artifact.url" "$archive"
    fi
    printf '%s\n' "$line" | sha256sum -c - || die "archive checksum mismatch: $archive"
    if [ ! -f "$cache" ]; then
        mkdir -p -- "$cache_dir"
        cp "$archive" cache.new
        mv -T cache.new "$cache"
    fi
}

# Called only after the strategy has authenticated the archive.
publish_pin() {
    pins=$base/pins
    mkdir -p "$pins"
    stage=$(mktemp -d "$pins/.pin.XXXXXXXX")
    trap 'rm -rf -- "$stage"' 0
    trap 'exit 1' HUP INT TERM
    for artifact do
        cp "$artifact.url" "$artifact.sha256" "$stage/"
    done
    if [ -d "$pin" ]; then
        mv -T --exchange --no-copy "$stage" "$pin"
    else
        mv -T "$stage" "$pin"
    fi
}

download() {
    valid_url "$1" || die "invalid archive or signature URL"
    curl -q --fail --silent --show-error --proto '=https,file' --output "$2" -- "$1"
}

mirrors() {
    while IFS= read -r url || [ -n "$url" ]; do
        if download "$url" "$2"; then return 0; fi
    done < "$1"
    die "all archive URLs failed"
}

check_digest() {
    case "$1" in *[!0-9a-f]*) die "invalid SHA-256 for $2";; esac
    [ "${#1}" = 64 ] || die "invalid SHA-256 for $2"
    printf '%s  %s\n' "$1" "$2" | sha256sum -c - >&2 || die "checksum mismatch: $2"
    printf '%s  %s\n' "$1" "$2"
}
