# shellcheck shell=sh
# Encode an absolute fixture path as a file URL, preserving path separators.
file_url() {
    printf 'file://'
    printf '%s' "$1" | od -An -v -tu1 | LC_ALL=C awk '{
        for (i = 1; i <= NF; i++) {
            byte = sprintf("%c", $i)
            if (byte ~ /^[A-Za-z0-9._~\/-]$/) printf "%s", byte
            else printf "%%%02X", $i
        }
    } END { print "" }'
}
