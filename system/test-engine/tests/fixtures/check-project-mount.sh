#!/bin/sh
set -eu
LC_ALL=C
export LC_ALL

if [ "$#" != 2 ]; then
    echo "usage: $0 ABSOLUTE-PROJECTS-EXECUTABLE ABSOLUTE-SCRATCH-DIRECTORY" >&2
    exit 2
fi
case "$1" in /*) ;; *) echo "the projects executable path must be absolute" >&2; exit 2 ;; esac
case "$2" in /*) ;; *) echo "the scratch path must be absolute" >&2; exit 2 ;; esac
if [ ! -x "$1" ] || [ ! -d "$2" ]; then
    echo "the projects executable and scratch directory must exist" >&2
    exit 2
fi

work=$(mktemp -d "$2/project-mount.XXXXXXXX")
trap 'rm -r -- "$work"' EXIT
workspace=$work/workspace
lexicon=$workspace/foundation/lexicon
kit=$workspace/system/kit
mkdir -p "$lexicon/modules" "$kit/modules" "$work/modules"
printf '%s\n' '(ns build {:project "lexicon" :product "sexp-lang"})' > "$lexicon/build.sexp"
printf '%s\n' '(ns sexp-lang.core {:sexp-lang/core false})' > "$lexicon/modules/core.sexp"
printf '%s\n' '(ns test)' > "$kit/test.sexp"
printf '%s\n' ')' > "$kit/build.sexp"
printf '%s\n' ')' > "$kit/modules/probe.sexp"
printf '%s\n' '(ns build {:project "kit" :product "kit"})' > "$work/build.sexp"
printf '%s\n' '(ns kit.probe)' > "$work/modules/probe.sexp"

# Mount only inside this child namespace. Its exit removes both mounts.
unshare --user --map-root-user --mount --propagation private /bin/sh -eu -c '
    mount --bind "$2/build.sexp" "$2/workspace/system/kit/build.sexp" ||
        { echo "could not bind-mount the build file fixture" >&2; exit 1; }
    mount --bind "$2/modules" "$2/workspace/system/kit/modules" ||
        { echo "could not bind-mount the module directory fixture" >&2; exit 1; }
    exec "$1" --mounted-workspace "$2/workspace"
' sh "$1" "$work"
