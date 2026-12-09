#!/bin/sh
# Populate a fresh directory with just the routine prerequisites and a tripwire per compiler.
set -eu
[ "$#" -eq 1 ] || exit 2
path=$1
mkdir "$path"
for tool in sh dirname realpath mkdir mktemp curl sha256sum mv rm cp cat chmod tar xz env uname; do
    ln -s "$(command -v "$tool")" "$path/$tool"
done
for tool in zig rustc ocamlopt cc gcc; do
    printf '#!/bin/sh\necho "host %s executed" > "${0%%/*}/host-%s-ran"\nexit 99\n' "$tool" "$tool" > "$path/$tool"
    chmod +x "$path/$tool"
done
