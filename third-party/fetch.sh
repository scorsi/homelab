#!/bin/sh
set -eu
[ "$#" -ge 2 ] || { echo "usage: fetch.sh WORK PIN_DIR..." >&2; exit 2; }

# shellcheck source=../bootstrap/tools/common.sh
. "${0%/*}/../bootstrap/tools/common.sh"
need dirname env tar gzip
checkout=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd -P)
setup_run "$1" "$checkout"
shift
trap 'rm -rf -- "$run"' 0
trap 'exit 1' HUP INT TERM

archive_tar() { env -i PATH="$PATH" LC_ALL=C tar "$@"; }

check_members() {
    # Show even absolute names unchanged; enable C quoting so one member is
    # always one line. Reject links and special files rather than resolve them.
    archive_tar --absolute-names --numeric-owner --quoting-style=c -tzvf archive.crate > members
    top= has_file=
    while IFS=' ' read -r mode _ _ _ _ quoted; do
        case "$mode" in -*|d*) ;; *) die "unsupported archive member type: $quoted";; esac
        case "$quoted" in
            \"*\") member=${quoted#\"}; member=${member%\"};;
            *) die "invalid archive listing: $quoted";;
        esac
        case "$member" in
            ''|/*|*[!A-Za-z0-9._+/-]*) die "unsafe archive path: $quoted";;
            */) member=${member%/};;
        esac
        case "/$member/" in *//*|*/./*|*/../*) die "unsafe archive path: $quoted";; esac
        [ -n "$top" ] || top=${member%%/*}
        [ "${member%%/*}" = "$top" ] || die "archive must have one top-level directory"
        case "$mode:$member" in
            -*:*/*) has_file=yes;;
            -*) die "archive file outside the top-level directory: $quoted";;
        esac
    done < members
    [ -n "$has_file" ] || die "archive has no files below its top-level directory"
}

mkdir "$run/third-party"
slot=0
for pin do
    [ -n "$pin" ] || die "pin directory is required"
    slot=$((slot + 1))
    name=$slot
    snapshot_pin archive
    private=$run/archive.$slot
    mkdir "$private"
    (
        cd "$private"
        fetch_archive archive.crate archive >&2
        dest=$run/third-party/$digest
        [ ! -e "$dest" ] || die "archive already requested: $digest"
        check_members
        stage=$(mktemp -d "$run/third-party/.unpack.XXXXXXXX")
        archive_tar --extract --gzip --file=archive.crate --strip-components=1 \
            --no-same-owner --no-same-permissions -C "$stage"
        mv -T -n -- "$stage" "$dest"
        [ ! -e "$stage" ] || die "refusing to replace existing tree: $dest"
        printf '%s\n' "$dest"
    )
    rm -rf -- "$private"
done > "$run/roots"
cat "$run/roots"
trap - 0 HUP INT TERM
