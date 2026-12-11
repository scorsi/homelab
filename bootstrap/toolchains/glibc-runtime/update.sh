# shellcheck shell=sh
# Sourced by tools/update.sh to authenticate and publish Debian packages.
update_glibc_runtime() {
    [ "$#" -eq 8 ] || die "usage: update.sh WORK glibc-runtime-x86_64-linux GPGV KEYRING INRELEASE_URL PACKAGES_URL LIBC6_URL ZLIB1G_URL ZSTD_URL LIBGCC_S1_URL"
    authenticate_index "$1" "$2" "$3" "$4" trixie
    authenticate_package libc6 libc6 2.41-12+deb13u5 pool/main/g/glibc "$5"
    authenticate_package zlib1g zlib1g 1:1.3.dfsg+really1.3.1-1+deb13u1 pool/main/z/zlib "$6"
    authenticate_package libzstd1 libzstd1 1.5.7+dfsg-1 pool/main/libz/libzstd "$7"
    authenticate_package libgcc-s1 libgcc-s1 14.2.0-19 pool/main/g/gcc-14 "$8"
    publish_pin libc6 zlib1g libzstd1 libgcc-s1
}

authenticate_index() {
    verifier=$1 keyring=$2 release_url=$3 index_url=$4 codename=$5
    for path in "$verifier" "$keyring"; do
        case "$path" in /*) ;; *) die "gpgv and keyring must be explicit absolute paths";; esac
    done
    [ -f "$verifier" ] && [ -x "$verifier" ] || die "missing gpgv: $verifier"
    [ -f "$keyring" ] && [ -r "$keyring" ] || die "missing keyring: $keyring"
    need awk xz env wc

    mkdir home
    download "$release_url" InRelease || die "cannot download Debian InRelease"
    env -i HOME="$PWD/home" LC_ALL=C "$verifier" --homedir "$PWD/home" \
        --keyring "$keyring" --output Release InRelease || die "Debian signature verification failed"
    index=main/binary-amd64/Packages.xz
    # Read only the SHA256 section of the authenticated cleartext.
    awk -v path="$index" -v codename="$codename" '
        $0 == "Codename: " codename { matches++ }
        /^SHA256:$/ { section = 1; next }
        /^[^ ]/ { section = 0 }
        section && NF == 3 && $3 == path { count++; digest = $1; size = $2 }
        END {
            if (matches != 1 || count != 1 || size !~ /^[0-9]+$/) exit 1
            print digest, size
        }
    ' Release > index-record || die "missing or ambiguous signed $codename index"
    IFS=' ' read -r index_digest index_size < index-record
    download "$index_url" Packages.xz || die "cannot download Debian index"
    check_digest "$index_digest" Packages.xz > index.sha256
    [ "$(wc -c < Packages.xz)" -eq "$index_size" ] || die "Debian index size mismatch"
    env -i PATH="$PATH" xz -dc Packages.xz > Packages
}

authenticate_package() {
    artifact=$1 package=$2 version=$3 pool=$4 url=$5
    case "$version" in
        *:*)
            case "${version%%:*}" in ''|*[!0-9]*) die "invalid Debian package epoch";; esac
            ;;
    esac
    case "${version#*:}" in ''|*[!0-9A-Za-z.+~-]*) die "invalid Debian package version";; esac
    filename=$pool/${package}_${version#*:}_amd64.deb
    digest=$(awk -v package="$package" -v version="$version" -v path="$filename" '
        BEGIN { RS = ""; FS = "\n" }
        {
            p = v = a = f = h = 0; sha = ""
            for (i = 1; i <= NF; i++) {
                if ($i ~ /^Package: /) p += ($i == "Package: " package ? 1 : 2)
                if ($i ~ /^Version: /) v += ($i == "Version: " version ? 1 : 2)
                if ($i ~ /^Architecture: /) a += ($i == "Architecture: amd64" ? 1 : 2)
                if ($i ~ /^Filename: /) f += ($i == "Filename: " path ? 1 : 2)
                if ($i ~ /^SHA256: /) { h++; sha = substr($i, 9) }
            }
            if (p == 1 && v == 1 && a == 1 && f == 1 && h == 1) { count++; digest = sha }
        }
        END {
            if (count != 1) exit 1
            print digest
        }
    ' Packages) || die "missing or ambiguous authenticated package: $filename"
    download "$url" "$artifact.deb" || die "cannot download $filename"
    check_digest "$digest" "$artifact.deb" > "$artifact.sha256"
    printf '%s\n' "$url" > "$artifact.url"
}
