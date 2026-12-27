#!/bin/sh
# RUN must be dedicated to this check: it temporarily renames every top-level entry
# other than build-engine. No other job may use RUN until the entries are restored.
set -eu
usage() { echo "usage: hidden-runs.sh RUN WORK" >&2; exit 2; }
refuse() { echo "$*" >&2; exit 2; }
[ "$#" -eq 2 ] || usage
for arg do case "$arg" in /*) ;; *) usage;; esac; done
here=$(CDPATH= cd -- "$(dirname "$0")" && pwd -P)
repo=$(CDPATH= cd -- "$here/../../.." && pwd -P)
run_dir=$(realpath -e -- "$1")
root=$(realpath -e -- "$2")
[ "$run_dir" != / ] || refuse "RUN must not contain the checkout"
case "$run_dir/" in "$repo/"*) refuse "RUN must be outside the checkout";; esac
case "$repo/" in "$run_dir/"*) refuse "RUN must not contain the checkout";; esac
case "$root/" in "$repo/"*|"$run_dir/"*) refuse "WORK must be outside the checkout and RUN";; esac
distribution=$run_dir/build-engine
engine=$distribution/hlab-build
[ ! -L "$distribution" ] && [ -f "$engine" ] && [ -x "$engine" ] ||
    refuse "RUN must contain the engine distribution"

vectors=$repo/system/build-engine/tests/vectors
umask 077
work=$(mktemp -d "$root/hidden-runs.XXXXXXXX")
setup_vectors() {
    cp -R "$vectors/workspace" "$work/workspace"
    mv "$work/workspace/foundation/vectors/build.sexp.in" "$work/workspace/foundation/vectors/build.sexp"
    chmod 755 "$work/workspace/foundation/vectors/tool.sh"
    mkdir "$work/toolchain"
    cp "$vectors/launcher.sh" "$vectors/driver.sh" "$work/toolchain/"
    cp "$work/workspace/bootstrap/pins/vector/payload.sha256" "$work/toolchain/snapshot.sha256"
    chmod 755 "$work/toolchain/launcher.sh" "$work/toolchain/driver.sh"
    cat "$vectors/config.in" > "$work/config"
    # The fixture workspace holds neither the language library nor the build vocabulary: both
    # are read from the checkout that holds these vectors.
    vectors_repository=$(CDPATH= cd -- "$vectors/../../../.." && pwd -P)
    printf 'language-library %s/foundation/sexp-lang\n' "$vectors_repository" >> "$work/config"
    for vectors_project in build-engine build-rules-c build-rules-ocaml build-rules-rust; do
        printf 'namespace-project %s/system/%s\n' "$vectors_repository" "$vectors_project" >> "$work/config"
    done
    printf 'toolchain-root rust %s/toolchain\n' "$work" >> "$work/config"
}
setup_vectors

run() {
    env -i "$engine" evaluate --config "$work/config" --workspace "$work/workspace" --emit "$work/$1.bundle"
    env -i "$engine" plan --config "$work/config" --workspace "$work/workspace" \
        --scratch "$work/scratch" --emit-actions "$work/$1.actions" vectors:lib > "$work/$1.plan"
}
run before

# Stage the hidden entries on the run's filesystem so renames do not copy them.
hidden=$(mktemp -d "$distribution/.hidden.XXXXXXXX")
restore() {
    status=$?
    trap '' HUP INT TERM
    for path in "$hidden"/* "$hidden"/.[!.]* "$hidden"/..?*; do
        [ -e "$path" ] || [ -L "$path" ] || continue
        target=$run_dir/${path##*/}
        if [ -e "$target" ] || [ -L "$target" ] || ! mv -- "$path" "$run_dir/"; then
            echo "could not restore $target from $hidden" >&2
            status=1
        fi
    done
    rmdir -- "$hidden" || status=1
    exit "$status"
}
trap restore 0
trap 'exit 1' HUP INT TERM
count=0
for path in "$run_dir"/* "$run_dir"/.[!.]* "$run_dir"/..?*; do
    [ "$path" != "$distribution" ] || continue
    [ -e "$path" ] || [ -L "$path" ] || continue
    mv -- "$path" "$hidden/"
    count=$((count + 1))
done
test "$count" -gt 0
printf 'Hidden bootstrap run entries: %s\n' "$count"
run hidden
env -i "$engine" plan --config "$work/config" --workspace "$work/workspace" \
    --scratch "$work/scratch" --declarations "$work/hidden.bundle" \
    --emit-actions "$work/bundle.actions" vectors:lib > "$work/bundle.plan"
cmp "$work/hidden.bundle" "$work/before.bundle"
for variant in before bundle; do
    cmp "$work/hidden.plan" "$work/$variant.plan"
    diff -r "$work/hidden.actions" "$work/$variant.actions"
done
printf 'PASS hidden runs: declaration bundle, plans and action bytes match the baseline\n'
cat "$work/hidden.plan"
printf 'Evidence: %s\n' "$work"
