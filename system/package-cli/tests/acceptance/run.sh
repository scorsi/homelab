#!/bin/sh
# Usage: run.sh BUILD_ENGINE HLAB_PACKAGE RUN CAS_TEST_TOOL WORK [--skip-injections]
# All arguments are absolute. BUILD_ENGINE and HLAB_PACKAGE are restored launchers,
# each with its four runtime siblings. RUN is the pinned bootstrap toolchain run
# directory; CAS_TEST_TOOL is the restored store tool. WORK is outside both the
# checkout and RUN; a new evidence directory is created under it. The isolated
# evaluation requires Linux user and mount namespaces and the base mount utilities.
# The syscall fault matrix requires strace; omit it only with --skip-injections.
set -eu
inject=yes
case "$#:${6-}" in
    5:) ;;
    6:--skip-injections) inject=no;;
    *) sed -n '2p' "$0" >&2; exit 2;;
esac
for arg in "$1" "$2" "$3" "$4" "$5"; do
    case "$arg" in /*) ;; *) echo "absolute path required: $arg" >&2; exit 2;; esac
done
if [ "$inject" = yes ] && ! command -v strace > /dev/null; then
    echo 'FAIL injection matrix: strace is required (or explicitly pass --skip-injections)' >&2
    exit 1
fi
engine=$(realpath -e -- "$1")
package=$(realpath -e -- "$2")
run=$(realpath -e -- "$3")
cas=$(realpath -e -- "$4")
here=$(CDPATH= cd -- "$(dirname "$0")" && pwd -P)
repo=$(CDPATH= cd -- "$here/../../../.." && pwd -P)
work=$(realpath -m -- "$5")
case "$work/" in "$repo/"*|"$run/"*) echo 'WORK must be outside the checkout and RUN' >&2; exit 2;; esac
for executable in "$engine" "$package" "$cas"; do test -x "$executable"; done
export LC_ALL=C
umask 077
mkdir -p "$work"
t=$(mktemp -d "$work/package-acceptance.XXXXXXXX")
printf 'Evidence: %s\n' "$t"

die() { printf 'FAIL %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS %s\n' "$*"; }
record() (
    tag=$1; shift
    status=0
    "$@" > "$t/$tag.out" 2> "$t/$tag.err" < /dev/null || status=$?
    printf '%s\n' "$status" > "$t/$tag.status"
)
status() {
    [ "$(cat "$t/$1.status")" = "$2" ] || { cat "$t/$1.out" "$t/$1.err" >&2; die "$1: expected status $2"; }
}
exact_error() {
    printf '%s\n' "$2" > "$t/$1.expected-error"
    diff -u "$t/$1.expected-error" "$t/$1.err" || die "$1: diagnostic differs"
}
suffix_error() {
    [ "$(wc -l < "$t/$1.err")" -eq 1 ] || die "$1: expected one diagnostic"
    case "$(cat "$t/$1.err")" in "$2 "*"$3") ;; *) cat "$t/$1.err" >&2; die "$1: expected $2 and suffix $3";; esac
}
no_work() { test -z "$(ls -A "$t/private")" || die "left a candidate work directory"; }
no_actions() {
    ! grep -Eq '^(request|result) ' "$t/traces/$1" || die "$1: trace has execution"
    ! grep -Eq '^(executed|failed|skipped|rejected) ' "$t/$1.out" || die "$1: reported execution"
}
object() {
    kind=${2%%,*}; id=${2##*,}; hex=${id#b3:}
    printf '%s/objects/%s/%.2s/%s\n' "$1" "$kind" "$hex" "$id"
}
create_store() { "$cas" create "$1" 1 b3 none; }
object_list() (cd "$1/objects" && find . -type f -print | sort)
store_snapshot() (
    cd "$1"
    find . -printf '%y %m %P\n' | sort
    find . -type f -print0 | sort -z | xargs -0 sha256sum
)
record_candidate() (
    case_tag=$1; shift
    object_list "$store" > "$t/$case_tag.objects.before"
    record "$case_tag" "$@"
    object_list "$store" > "$t/$case_tag.objects.after"
    if [ "$(cat "$t/$case_tag.status")" -ne 0 ]; then
        # Refusal fixtures either never run the engine or use a warm build.
        diff -u "$t/$case_tag.objects.before" "$t/$case_tag.objects.after" ||
            die "$case_tag: refused candidate changed the store's object set"
    fi
    no_work
)

ws=$t/workspace
store=$t/building-store
index=$t/index
scratch=$t/scratch
platform=x86_64-unknown-linux-gnu
revision='snapshot!m0006'
label=build-cli:hlab-build
mkdir "$ws" "$t/private" "$t/scratch" "$t/traces"
git -C "$repo" archive --format=tar HEAD > "$t/checkout.tar"
tar -xf "$t/checkout.tar" -C "$ws"
create_store "$store"
cat > "$t/build-config" <<EOF
build-engine-config 3
eval-time-limit-ms 60000
eval-memory-limit-bytes 1073741824
eval-depth-limit 10000
language-library foundation/sexp-lang
toolchain-root c $run
toolchain-root ocaml $run
toolchain-root rust $run
environment PATH $PATH
environment LC_ALL C
EOF
cat > "$t/package-config" <<'EOF'
package-manager-config 1
eval-time-limit-ms 60000
eval-memory-limit-bytes 1073741824
eval-depth-limit 10000
language-library foundation/sexp-lang
EOF

candidate() {
    candidate_tag=$1 config=$2; shift 2
    candidate_with_engine "$candidate_tag" "$config" "$engine" "$@"
}
candidate_with_engine() (
    candidate_tag=$1 config=$2 builder=$3; shift 3
    : > "$t/traces/$candidate_tag"
    record_candidate "$candidate_tag" env -i "$package" candidate --config "$config" --workspace "$ws" \
        --revision "$revision" --platform "$platform" --hlab-build "$builder" --build-config "$t/build-config" \
        --store "$store" --index "$index" --scratch "$scratch" --trace "$t/traces/$candidate_tag" \
        --work "$t/private" "$@"
)
stand_in() {
    wrapper=$t/stand-in-$1
    {
        printf '#!%s\n' "$(command -v perl)"
        printf "unshift @ARGV, '%s';\n" "$1"
        cat "$here/stand-in-engine.pl"
    } > "$wrapper"
    chmod u+x "$wrapper"
    printf '%s\n' "$wrapper"
}
decode_node() { perl "$here/decode-node.pl" "$cas" "$store" "$1"; }
build() {
    build_tag=$1; shift
    : > "$t/traces/$build_tag"
    record "$build_tag" env -i "$engine" build --config "$t/build-config" --workspace "$ws" \
        --store "$store" --index "$index" --scratch "$scratch" --trace "$t/traces/$build_tag" \
        --out "$t/$build_tag.restored" "$@"
    status "$build_tag" 0
}
candidate_ref() { awk '$1 == "candidate" && NF == 2 {print $2}' "$t/$1.out"; }
package_ref() { awk -v label="$2" '$1 == "package" && $2 == label && NF == 3 {print $3}' "$t/$1.out"; }

# Exercise the declarations from the archive before replacing either of them.
test -f "$ws/system/build-cli/package.sexp"
test -f "$ws/system/package-cli/package.sexp"
candidate first "$t/package-config" "$label"
status first 0
grep -q '^request ' "$t/traces/first" || die 'cold candidate did not build anything'
ref=$(candidate_ref first)
pkgref=$(awk '$1 == "package" && $2 == "build-cli:hlab-build" && NF == 3 {print $3}' "$t/first.out")
printf 'package %s %s\ncandidate %s\n' "$label" "$pkgref" "$ref" > "$t/first.expected"
tail -n 2 "$t/first.out" | diff -u "$t/first.expected" -
test "$(grep -Ec '^(package|candidate) ' "$t/first.out")" -eq 2
"$cas" closure "$store" "$ref" > "$t/closure"
test "$(wc -l < "$t/closure")" -eq 8 || die 'closure is not exactly two nodes, one tree and five blobs'
test "$(sed -n '1p' "$t/closure")" = "$ref"
test "$(sed -n '2p' "$t/closure")" = "$pkgref"
tree=$(sed -n '3p' "$t/closure")
case "$tree" in tree,*,b3:*) ;; *) die "not a tree reference: $tree";; esac
build warm-build "$label"
no_actions warm-build
distribution="$t/warm-build.restored/build-cli/hlab-build"
for file in hlab-build hlab-build-real ld-linux-x86-64.so.2 libc.so.6 libm.so.6; do
    printf 'blob,%s,%s\n' "$(wc -c < "$distribution/$file")" "$("$cas" hash-blob < "$distribution/$file")"
done > "$t/distribution-refs"
tail -n +4 "$t/closure" | diff -u "$t/distribution-refs" -
pass 'candidate closure is exactly the two nodes, tree and five independently hashed restored files'

: > "$t/traces/distribution-report"
record distribution-report env -i "$engine" artifacts --config "$t/build-config" --workspace "$ws" \
    --store "$store" --index "$index" --scratch "$scratch" --trace "$t/traces/distribution-report" \
    --consumer build-cli --emit "$t/distribution.report" "$label"
status distribution-report 0
no_actions distribution-report
perl "$repo/system/build-cli/tests/acceptance/decode-artifacts.pl" "$t/distribution.report" > "$t/distribution.report.txt"
awk -F '\t' 'BEGIN {OFS=FS} $1=="artifact" {print $3,$4,$5,$6,$7}' "$t/distribution.report.txt" \
    > "$t/distribution.metadata"
{
    printf '"hlab-build"\texecutable\t"hlab-build"\t-\t1\n'
    printf '"hlab-build-real"\tspecific "ocaml" "distribution-elf"\t"hlab-build"\t-\t0\n'
    printf '"ld-linux-x86-64.so.2"\tspecific "ocaml" "distribution-runtime"\t"ld-linux-x86-64.so.2"\t-\t1\n'
    printf '"libc.so.6"\tspecific "ocaml" "distribution-runtime"\t"libc.so.6"\t-\t0\n'
    printf '"libm.so.6"\tspecific "ocaml" "distribution-runtime"\t"libm.so.6"\t-\t0\n'
} > "$t/distribution.metadata.expected"
diff -u "$t/distribution.metadata.expected" "$t/distribution.metadata"
pass 'the real report used by candidate has the specified kinds, roles, absent ABIs and flags'

decode_node "$ref" > "$t/first.candidate-node"
printf 'candidate\tx86_64-unknown-linux-gnu\tsnapshot!m0006\nnamed\tbuild-cli:hlab-build\t%s\n' "$pkgref" \
    > "$t/first.candidate-node.expected"
diff -u "$t/first.candidate-node.expected" "$t/first.candidate-node" || die 'published candidate revision or named node differs'
pass 'the published candidate node records the explicit revision and named package reference'

decode_node "$pkgref" > "$t/first.package-node"
{
    printf 'package\tbuild-cli:hlab-build\tbuilt\tx86_64-unknown-linux-gnu\n'
    printf 'command\thlab-build\n'
    printf 'artifact\thlab-build\n'
    printf 'beside\t%s\n' hlab-build-real ld-linux-x86-64.so.2 libc.so.6 libm.so.6
    printf 'capability\tposix-shell\t/bin/sh\n'
    printf 'tree\t%s\n' "$tree"
} > "$t/first.package-node.expected"
diff -u "$t/first.package-node.expected" "$t/first.package-node" || die 'published package commands or requirements differ'
pass 'the published package node records the command and its requirements; the tree holds all five files'

real_label=package-cli:hlab-package
candidate real-package "$t/package-config" "$real_label"
status real-package 0
real_ref=$(candidate_ref real-package)
real_pkgref=$(package_ref real-package "$real_label")
{
    printf 'package %s %s\n' "$label" "$pkgref" "$real_label" "$real_pkgref"
    printf 'candidate %s\n' "$real_ref"
} > "$t/real-package.expected"
grep -E '^(package|candidate) ' "$t/real-package.out" | diff -u "$t/real-package.expected" -
tail -n 3 "$t/real-package.out" | diff -u "$t/real-package.expected" -
decode_node "$real_ref" > "$t/real-package.candidate-node"
printf 'candidate\t%s\t%s\nnamed\t%s\t%s\n' "$platform" "$revision" "$real_label" "$real_pkgref" |
    diff -u - "$t/real-package.candidate-node"

build restore-package "$real_label"
no_actions restore-package
package_distribution=$t/restore-package.restored/package-cli/hlab-package
shared_runtime='ld-linux-x86-64.so.2 libc.so.6 libm.so.6'
expected_union=$t/expected-union
mkdir -p "$expected_union/hlab-package"
create_store "$t/expected-union-store"
for file in hlab-package hlab-package-real $shared_runtime; do
    cp -p "$package_distribution/$file" "$expected_union/hlab-package/"
done
real_tree=$("$cas" import "$t/expected-union-store" "$expected_union")
decode_node "$real_pkgref" > "$t/real-package.package-node"
{
    printf 'package\t%s\tbuilt\t%s\n' "$real_label" "$platform"
    printf 'command\thlab-package/hlab-package\n'
    printf 'artifact\thlab-package/hlab-package\n'
    printf 'beside\t%s\n' hlab-package-real $shared_runtime
    printf 'capability\tposix-shell\t/bin/sh\n'
    printf 'tree\t%s\nrequires\t%s\t%s\n' "$real_tree" "$label" "$pkgref"
} > "$t/real-package.package-node.expected"
diff -u "$t/real-package.package-node.expected" "$t/real-package.package-node"

# Each distribution contributes a launcher and an ELF; their three runtime
# blobs are shared. The build tree is flat and the package tree has one child.
for file in $shared_runtime; do
    cmp "$distribution/$file" "$package_distribution/$file"
done
"$cas" closure "$t/expected-union-store" "$real_tree" > "$t/expected-package.closure"
{
    printf '%s\n' "$real_ref" "$real_pkgref" "$pkgref" "$tree"
    cat "$t/expected-package.closure" "$t/distribution-refs"
} | sort -u > "$t/real-package.closure.expected"
"$cas" closure "$store" "$real_ref" > "$t/real-package.closure"
sort "$t/real-package.closure" | diff -u "$t/real-package.closure.expected" -
test "$(grep -c '^node,' "$t/real-package.closure")" -eq 3
test "$(grep -c '^tree,' "$t/real-package.closure")" -eq 3
test "$(grep -c '^blob,' "$t/real-package.closure")" -eq 7
pass 'the real hlab-package candidate names only hlab-package and holds three nodes, three trees and seven blobs from the restored distributions'

candidate real-package-warm "$t/package-config" "$real_label"
status real-package-warm 0
no_actions real-package-warm
grep -E '^(package|candidate) ' "$t/real-package-warm.out" | diff -u "$t/real-package.expected" -
pass 'the real hlab-package candidate repeats without executing an action or changing any reference'

(
    ws=$t/flat-workspace
    mkdir "$ws"
    tar -xf "$t/checkout.tar" -C "$ws"
    # Keep the requirement and command; change only the placement.
    sed -e 's/:refer \[defpackage\]/:refer [defpackage flat]/' \
        -e 's/{:target "hlab-package" :outputs :all :directory "hlab-package"}/(flat "hlab-package")/' \
        "$ws/system/package-cli/package.sexp" > "$t/flat-package.sexp"
    cp "$t/flat-package.sexp" "$ws/system/package-cli/package.sexp"
    store_snapshot "$store" > "$t/flat.store.before"
    candidate flat-package "$t/package-config" "$real_label"
    status flat-package 1
    exact_error flat-package \
        'error package packages build-cli:hlab-build and package-cli:hlab-package both provide ld-linux-x86-64.so.2'
    ! grep -Eq '^(package|candidate) ' "$t/flat-package.out" || die 'refused flat candidate printed a reference'
    no_actions flat-package
    store_snapshot "$store" | diff -u "$t/flat.store.before" -
)
pass 'flattening hlab-package refuses the first shared runtime path and leaves the warm store unchanged'

cat > "$ws/system/package-cli/package.sexp" <<'EOF'
(ns package (:require [package.core :refer [defpackage]]))
(defpackage hlab-package
  {:build [{:target "hlab-package" :directory "bin" :outputs :all}]
   :commands ["hlab-package"] :requires []})
EOF
candidate two-artifact-packages "$t/package-config" package-cli:hlab-package "$label"
status two-artifact-packages 0
build_node=$(package_ref two-artifact-packages "$label")
package_node=$(package_ref two-artifact-packages package-cli:hlab-package)
decode_node "$(candidate_ref two-artifact-packages)" > "$t/two-artifact-packages.candidate-node"
{
    printf 'candidate\t%s\t%s\n' "$platform" "$revision"
    printf 'named\t%s\t%s\n' "$label" "$build_node" package-cli:hlab-package "$package_node"
} > "$t/two-artifact-packages.candidate-node.expected"
diff -u "$t/two-artifact-packages.candidate-node.expected" "$t/two-artifact-packages.candidate-node" ||
    die 'candidate does not reference both packages'
decode_node "$build_node" > "$t/two-artifact-packages.build-node"
diff -u "$t/first.package-node.expected" "$t/two-artifact-packages.build-node" ||
    die 'build-cli:hlab-build node differs in the two-package candidate'
decode_node "$package_node" > "$t/two-artifact-packages.package-node"
{
    printf 'package\tpackage-cli:hlab-package\tbuilt\t%s\n' "$platform"
    printf 'command\tbin/hlab-package\n'
    printf 'artifact\tbin/hlab-package\n'
    printf 'beside\t%s\n' hlab-package-real ld-linux-x86-64.so.2 libc.so.6 libm.so.6
    printf 'capability\tposix-shell\t/bin/sh\n'
} > "$t/two-artifact-packages.package-node.expected"
sed '/^tree[[:space:]]/d' "$t/two-artifact-packages.package-node" |
    diff -u "$t/two-artifact-packages.package-node.expected" - ||
    die 'package-cli:hlab-package node differs in the two-package candidate'
pass 'both published package nodes retain their distinct artifact requirements'

(
    # Use a fresh instance so even a write that repeats on every invocation is visible.
    store=$t/refused-plan-store
    create_store "$store"
    candidate_with_engine refused-plan "$t/package-config" "$(stand_in empty-outputs)" "$label"
    status refused-plan 1
    exact_error refused-plan 'error package build-cli:hlab-build: command hlab-build is no executable file of the package tree'
    test ! -s "$t/refused-plan.out" || die 'refused plan printed a candidate'
    no_actions refused-plan
)
pass 'a report that passes handoff but fails layout planning publishes no objects'

candidate warm "$t/package-config" "$label" "$label"
status warm 0
no_actions warm
tail -n 2 "$t/warm.out" | diff -u "$t/first.expected" -
pass 'repeated candidate deduplicates labels, makes no request and prints the same references'

extra_namespace="$t/external space/system/extra-vocabulary"
mkdir -p "$extra_namespace"
printf '(ns build {:project "extra-vocabulary" :product "extra"})\n' > "$extra_namespace/build.sexp"
{
    printf 'namespace-project %s\n' "$extra_namespace"
    sort -r "$t/package-config"
} > "$t/reordered-config"
candidate reordered "$t/reordered-config" "$label"
status reordered 0
no_actions reordered
tail -n 2 "$t/reordered.out" | diff -u "$t/first.expected" -
pass 'configuration lines may be reordered and an external namespace path may contain spaces'

copy_closure() {
    create_store "$1"
    while IFS= read -r item; do
        source=$(object "$store" "$item")
        destination=$(object "$1" "$item")
        mkdir -p "${destination%/*}"
        cp -p "$source" "$destination"
    done < "$2"
}

closure=$t/closure-store
copy_closure "$closure" "$t/closure"
"$cas" verify "$closure" check
"$cas" closure "$closure" "$ref" | diff -u "$t/closure" -
object_list "$closure" > "$t/closure.before"
test "$(wc -l < "$t/closure.before")" -eq 8
installed=$t/installed
mkdir "$t/destination"
record install env -i "$package" install --store "$closure" --candidate "$ref" --root "$installed"
status install 0
printf 'package %s %s\ninstalled %s\n' "$label" "$pkgref" "$ref" | diff -u - "$t/install.out"
create_store "$t/import"
test "$("$cas" import "$t/import" "$installed")" = "$tree" || die 'installed root has the wrong reference'
object_list "$closure" | diff -u "$t/closure.before" -
test "$(stat -c '%a' "$installed")" = 555
for file in hlab-build ld-linux-x86-64.so.2; do test "$(stat -c '%a' "$installed/$file")" = 555; done
for file in hlab-build-real libc.so.6 libm.so.6; do test "$(stat -c '%a' "$installed/$file")" = 444; done
pass 'installation from only the closure reproduces the tree and its modes'

real_closure_store=$t/real-closure-store
copy_closure "$real_closure_store" "$t/real-package.closure"
"$cas" verify "$real_closure_store" check
"$cas" closure "$real_closure_store" "$real_ref" | diff -u "$t/real-package.closure" -
object_list "$real_closure_store" > "$t/real-closure.before"
test "$(wc -l < "$t/real-closure.before")" -eq 13
real_installed=$t/real-installed
record real-install env -i "$package" install --store "$real_closure_store" --candidate "$real_ref" --root "$real_installed"
status real-install 0
sed 's/^candidate /installed /' "$t/real-package.expected" | diff -u - "$t/real-install.out"
object_list "$real_closure_store" | diff -u "$t/real-closure.before" -

# Complete the expected union with the independently restored build files.
# Tree equality checks paths, types, executable flags and file contents.
for file in hlab-build hlab-build-real $shared_runtime; do
    cp -p "$distribution/$file" "$expected_union/"
done
union_tree=$("$cas" import "$t/expected-union-store" "$expected_union")
test "$("$cas" import "$t/import" "$real_installed")" = "$union_tree" ||
    die 'installed root does not match the union of the two restored distributions'
for path in . hlab-build ld-linux-x86-64.so.2 hlab-package \
    hlab-package/hlab-package hlab-package/ld-linux-x86-64.so.2; do
    test "$(stat -c '%a' "$real_installed/$path")" = 555
done
for path in hlab-build-real libc.so.6 libm.so.6 \
    hlab-package/hlab-package-real hlab-package/libc.so.6 hlab-package/libm.so.6; do
    test "$(stat -c '%a' "$real_installed/$path")" = 444
done
pass 'installing only the real candidate closure yields the union of both restored distributions with the documented modes'

# The evaluated fixture and all its language modules are outside every path
# we mask. Evaluation requires no toolchain files, store or action index.
fixture=$t/fixture
mkdir -p "$fixture/foundation/sexp-lang/modules" "$fixture/system/build-engine/modules" \
    "$fixture/system/example/headers" "$t/empty"
cp "$ws/foundation/sexp-lang/modules/"*.sexp "$fixture/foundation/sexp-lang/modules/"
printf '(ns build {:project "build-engine" :product "build"})\n' > "$fixture/system/build-engine/build.sexp"
cp "$ws/system/build-engine/modules/"*.sexp "$fixture/system/build-engine/modules/"
cat > "$fixture/system/example/build.sexp" <<'EOF'
(ns build {:project "example" :product "example"}
  (:require [build.core :refer [deftarget]] [build.files :refer [files]]))
(deftarget headers (files {:kind :c-header :role "example" :srcs ["headers/x.h"]}))
EOF
printf '#define X 1\n' > "$fixture/system/example/headers/x.h"
# The language library project is only a provider of namespaces in this fixture.
printf '(ns build {:project "sexp-lang" :product "sexp-lang"})\n' > "$fixture/foundation/sexp-lang/build.sexp"
sed '/^toolchain-root /d' "$t/build-config" > "$t/fixture-config"
record building-evaluate env -i "$engine" evaluate --config "$t/fixture-config" --workspace "$fixture" \
    --emit "$t/building.bundle"
status building-evaluate 0
masked() {
    unshare -Urm --propagation private sh -eu -c '
        empty=$1
        cd /
        for path in "$2" "$3" "$4" "$5"; do
            mount --bind "$empty" "$path"
            test -z "$(ls -A -- "$path")"
        done
        shift 5
        exec "$@"
    ' sh "$t/empty" "$repo" "$ws" "$run" "$store" "$@"
}
record installed-evaluate masked env -i "$installed/hlab-build" evaluate \
    --config "$t/fixture-config" --workspace "$fixture" --emit "$t/installed.bundle"
status installed-evaluate 0
cmp "$t/building.bundle" "$t/installed.bundle"
pass 'installed engine evaluates byte-identically with checkout, workspace, bootstrap run and building store masked'

installed_package=$real_installed/hlab-package/hlab-package
record installed-package-usage masked env -i "$installed_package"
status installed-package-usage 2
exact_error installed-package-usage 'error usage expected candidate or install'

# Give the fixture a build action without relying on the masked toolchains.
# Its deterministic runner supplies the executable output requested by -o.
mkdir -p "$fixture/system/build-rules-rust/modules" "$fixture/system/package-manager/modules" "$t/fixture-toolchain"
for project in build-rules-rust package-manager; do
    cp "$ws/system/$project/modules/"*.sexp "$fixture/system/$project/modules/"
done
printf '(ns build {:project "build-rules-rust" :product "build"})\n' > "$fixture/system/build-rules-rust/build.sexp"
printf '(ns build {:project "package-manager" :product "package"})\n' > "$fixture/system/package-manager/build.sexp"
cat > "$fixture/system/example/build.sexp" <<'EOF'
(ns build {:project "example" :product "example"}
  (:require [build.core :refer [deftarget]] [build.rust :refer [rust-binary]]))
(deftarget witness
  (rust-binary {:edition "2024" :optimize "0" :crate "witness" :flags [] :features [] :cfgs []
                :root "main.rs" :srcs ["main.rs"] :links [] :output "hlab-witness"}))
EOF
printf 'fn main() {}\n' > "$fixture/system/example/main.rs"
cat > "$fixture/system/example/package.sexp" <<'EOF'
(ns package (:require [package.core :refer [defpackage flat]]))
(defpackage witness {:build [(flat "witness")] :commands ["hlab-witness"] :requires []})
EOF
cat > "$fixture/toolchains.sexp" <<'EOF'
(toolchain-catalog 2)
(toolchain rust (host "x86_64-linux") (target "x86_64-unknown-linux-gnu")
  (location bound) (launcher "launcher") (uses)
  (members (file "launcher")) (pins) (libraries))
EOF
cat > "$t/fixture-toolchain/launcher" <<'EOF'
#!/bin/sh
set -eu
while [ "$1" != -o ]; do shift; done
printf '#!/bin/sh\nexit 0\n' > "$2"
chmod 755 "$2"
EOF
chmod 755 "$t/fixture-toolchain/launcher"
printf 'toolchain-root rust %s\n' "$t/fixture-toolchain" >> "$t/fixture-config"

fixture_candidate() (
    tag=$1 packager=$2 builder=$3; shift 3
    mkdir "$t/$tag.scratch"
    create_store "$t/$tag.store"
    record "$tag" "$@" env -i "$packager" candidate --config "$t/package-config" --workspace "$fixture" \
        --revision "$revision" --platform "$platform" --hlab-build "$builder" --build-config "$t/fixture-config" \
        --store "$t/$tag.store" --index "$t/$tag.index" --scratch "$t/$tag.scratch" --trace "$t/traces/$tag" \
        --work "$t/private" example:witness
    status "$tag" 0
    grep -q '^request ' "$t/traces/$tag" || die "$tag did not execute the fixture action"
    no_work
)
fixture_candidate building-fixture "$package" "$engine"
fixture_candidate installed-fixture "$installed_package" "$real_installed/hlab-build" masked
fixture_ref=$(candidate_ref building-fixture)
test -n "$fixture_ref" && test "$(candidate_ref installed-fixture)" = "$fixture_ref"
pass 'the installed packager reports its usage error and the installed pair builds the same fixture candidate with the original inputs masked'

# A preflight refusal precedes even a transient staging directory. With
# tracing enabled, reject mutating path calls and opens for writing, whatever
# their result and whatever process of the tree makes them.
#
# One open is exempt. The shell that runs the relocatable launcher script
# opens its controlling terminal when it starts (it fails with ENXIO without a
# terminal and succeeds with one). Only that literal path with exactly these
# flags is exempt: a terminal is a character device, so opening it creates,
# renames, removes and changes nothing, and neither a flag that creates or
# truncates nor any other path or call is covered.
write_calls() {
    awk '
        { sub(/^[0-9]+ +/, "") }
        /^openat\(AT_FDCWD, "\/dev\/tty", O_RDWR\|O_NONBLOCK(\)| <unfinished)/ { next }
        /^(creat|mkdir(at)?|mknod(at)?|link(at)?|symlink(at)?|rename(at2?)?|unlink(at)?|rmdir|truncate|[fl]?chmod(at2?)?)\(/ ||
        (/^open(at2?)?\(/ && /(, |flags=)(O_[A-Z0-9_]+\|)*O_(WRONLY|RDWR|CREAT|TRUNC|APPEND|TMPFILE)[|,})]/)
    ' "$1"
}
preflight() (
    tag=$1; shift
    if [ "$inject" = yes ]; then
        record "$tag" strace -f -qq -o "$t/$tag.file-calls" -e trace=%file,fchmod "$@"
        write_calls "$t/$tag.file-calls" > "$t/$tag.creates"
        test ! -s "$t/$tag.creates" || die "$tag attempted a filesystem write before refusing"
    else
        record "$tag" "$@"
    fi
)
if [ "$inject" = yes ]; then
    # The judge sees each kind of write of a shell that also probes its terminal.
    strace -f -qq -o "$t/control.file-calls" -e trace=%file,fchmod sh -c '
        : > "$1"; mkdir "$1.d"; mv "$1" "$1.d/f"; chmod 700 "$1.d/f"; rm "$1.d/f"; rmdir "$1.d"
        : >> /dev/null' sh "$t/control"
    write_calls "$t/control.file-calls" > "$t/control.creates"
    for seen in '^open.*/control", O_[A-Z_|]*O_CREAT' '^mkdir.*/control\.d"' '^rename.*/control\.d/f"' \
        'chmod.*/control\.d/f"' '^unlink.*/control\.d/f"' '^(rmdir\(|unlinkat\().*/control\.d"' \
        '^open.*"/dev/null"'; do
        grep -Eq -- "$seen" "$t/control.creates" || die "the write judge misses $seen"
    done
    ! grep -q '"/dev/tty"' "$t/control.creates" || die 'the write judge counts the terminal probe'
    # Opens for writing that create nothing, and anything but the exact probe.
    cat > "$t/control.lines" <<'EOF'
7 openat(AT_FDCWD, "/x", O_WRONLY) = 3
7 open("/x", O_RDWR) = 3
7 openat(AT_FDCWD, "/dev/tty", O_WRONLY) = 3
7 openat(AT_FDCWD, "/dev/tty", O_RDWR|O_CREAT|O_NONBLOCK, 0600) = 3
7 openat(AT_FDCWD, "/dev/tty2", O_RDWR|O_NONBLOCK) = -1 ENXIO (No such device or address)
7 unlinkat(AT_FDCWD, "/dev/tty", 0) = -1 EACCES (Permission denied)
EOF
    test "$(write_calls "$t/control.lines" | wc -l)" -eq 6 || die 'the write judge misses a sample write'
    test -z "$(printf '%s\n' '7 openat(AT_FDCWD, "/dev/tty", O_RDWR|O_NONBLOCK) = 3' \
        '7 openat(AT_FDCWD, "/x", O_RDONLY|O_CLOEXEC) = 3' | write_calls /dev/stdin)" ||
        die 'the write judge counts a sample that writes nothing'
fi
install_fails() (
    recorder=$1 tag=$2 source=$3 candidate=$4
    store_snapshot "$source" > "$t/$tag.store.before"
    "$recorder" "$tag" env -i "$package" install --store "$source" --candidate "$candidate" --root "$t/destination/root"
    status "$tag" 1
    test ! -s "$t/$tag.out" || die "$tag: unexpected output"
    test -z "$(ls -A "$t/destination")" || die "$tag: leftover root or staging"
    store_snapshot "$source" | diff -u "$t/$tag.store.before" - || die "$tag: installation changed the store"
)
for problem in blob tree node corrupt corrupt-tree; do
    broken=$t/missing-or-corrupt-$problem
    copy_closure "$broken" "$t/closure"
    case "$problem" in
        blob)
            object_ref=$(sed -n '4p' "$t/closure")
            suffix="missing $object_ref at \"hlab-build\" of package $label" ;;
        tree) object_ref=$tree; suffix="missing $object_ref at \".\" of package $label" ;;
        node) object_ref=$pkgref; suffix="missing $object_ref as package $label of the candidate" ;;
        corrupt) object_ref=$pkgref; suffix="corrupt $object_ref as package $label of the candidate" ;;
        corrupt-tree) object_ref=$tree; suffix="corrupt $object_ref at \".\" of package $label" ;;
    esac
    path=$(object "$broken" "$object_ref")
    case "$problem" in
        corrupt|corrupt-tree)
            chmod u+w "$path"
            printf X | dd of="$path" bs=1 seek=5 conv=notrunc status=none
            code=store-corrupt ;;
        *) rm -- "$path"; code=store ;;
    esac
    if [ "$problem" = blob ]; then recorder=record; else recorder=preflight; fi
    install_fails "$recorder" "$problem" "$broken" "$ref"
    suffix_error "$problem" "error $code" "$suffix"
    pass "$problem installation refusal names the object and context and removes staging"
done

for problem in version prefix beside collision; do
    broken=$t/invalid-$problem
    copy_closure "$broken" "$t/closure"
    fixture_tree=$tree
    if [ "$problem" = beside ]; then
        mkdir -p "$t/beside-tree/bin"
        cp -p "$installed/hlab-build" "$t/beside-tree/bin/"
        fixture_tree=$("$cas" import "$broken" "$t/beside-tree")
    fi
    perl "$here/make-invalid-candidate.pl" "$broken" "$cas" "$fixture_tree" "$problem" > "$t/$problem.refs"
    # Verify the canonical store envelope independently of the payload validity.
    "$cas" verify "$broken" check
    new_ref=$(sed -n '1p' "$t/$problem.refs")
    node=$(sed -n '2p' "$t/$problem.refs")
    case "$problem" in
        version) diagnostic="error node $node: unknown package format version 2" ;;
        prefix) diagnostic="error node $node: command build of a built package does not start with hlab-" ;;
        beside) diagnostic="error node $node: bin/hlab-build requires beside \"runtime\", and bin/runtime is not a file of the package" ;;
        collision) diagnostic='error node packages build-cli:hlab-build and build-cli:other both provide hlab-build' ;;
    esac
    install_fails preflight "$problem" "$broken" "$new_ref"
    exact_error "$problem" "$diagnostic"
    pass "$problem node refusal leaves neither root nor staging"
done

(
    tag=tree-entry-bound
    source=$t/$tag-store
    create_store "$source"
    printf 'shared file\n' > "$t/$tag-source"
    blob=$("$cas" put-blob "$source" "$t/$tag-source")
    perl "$here/make-invalid-candidate.pl" "$source" "$cas" "$blob" "$tag" > "$t/$tag.refs"
    "$cas" verify "$source" check
    new_ref=$(sed -n '1p' "$t/$tag.refs")
    node=$(sed -n '2p' "$t/$tag.refs")
    # Detect even transient staging when strace is disabled.
    touch -t 200001010000 "$t/destination"
    parent_mtime=$(stat -c '%y' "$t/destination")
    install_fails preflight "$tag" "$source" "$new_ref"
    exact_error "$tag" "error node $node: the tree holds more than 1048576 entries"
    test "$(stat -c '%y' "$t/destination")" = "$parent_mtime" || die "$tag wrote in the destination parent"
)
pass 'over-limit shared package tree is refused before writing and leaves the store unchanged'

record exists env -i "$package" install --store "$closure" --candidate "$ref" --root "$installed"
status exists 1
exact_error exists "error install $installed exists"
test "$("$cas" import "$t/import" "$installed")" = "$tree"
pass 'an existing installation is not replaced'

full_root=$t/destination/full-stdout-root
record stdout-failure sh -c 'exec "$@" > /dev/full' sh \
    env -i "$package" install --store "$closure" --candidate "$ref" --root "$full_root"
status stdout-failure 1
suffix_error stdout-failure 'error system' 'No space left on device'
test "$("$cas" import "$t/import" "$full_root")" = "$tree"
test "$(ls -A "$t/destination")" = full-stdout-root
pass 'failure writing standard output follows publication and leaves the complete root'

pipe_root=$t/pipe-root
record broken-pipe perl -e '
    pipe(my $reader, my $writer) or die $!;
    close $reader or die $!;
    open STDOUT, ">&", $writer or die $!;
    close $writer or die $!;
    exec @ARGV or die $!;
' env -i "$package" install --store "$closure" --candidate "$ref" --root "$pipe_root"
status broken-pipe 1
exact_error broken-pipe 'error system Broken pipe'
test "$("$cas" import "$t/import" "$pipe_root")" = "$tree"
test "$(stat -c '%a' "$pipe_root")" = 555
pass 'a pipe closed before install starts gives Broken pipe and leaves a complete root'

ln -s "$closure/objects" "$t/destination-alias"
ln -s "$closure" "$t/store-alias"
find "$closure" -printf '%y %p\n' | sort > "$t/store-paths.before"
for problem in direct destination-alias store-alias; do
    input_store=$closure
    case "$problem" in
        direct) destination=$closure/root;;
        destination-alias) destination=$t/destination-alias/root;;
        store-alias) input_store=$t/store-alias; destination=$closure/objects/root;;
    esac
    preflight "store-$problem" env -i "$package" install --store "$input_store" --candidate "$ref" --root "$destination"
    status "store-$problem" 1
    exact_error "store-$problem" "error install $destination is inside the store $input_store"
    test ! -e "$destination" && test ! -L "$destination"
done
find "$closure" -printf '%y %p\n' | sort | diff -u "$t/store-paths.before" -
pass 'install rejects a destination in the store, including either path supplied through a symlink'

# The leaf is four bytes; the work suffix contributes 27 including the slash
# and leading dot. Use as many short components as necessary, not one long name.
directory_at_length() {
    perl -e '
      my ($path, $want) = @ARGV;
      while ($want - length($path) > 201) { $path .= "/" . ("d" x 199); }
      my $last = $want - length($path) - 1;
      die "bad path length\n" unless $last >= 1 && $last <= 200;
      print $path, "/", "p" x $last;
    ' "$1" "$2"
}
long_parent=$(directory_at_length "$t/long-allowed" 4053)
mkdir -p "$long_parent"
record long-parent env -i "$package" install --store "$closure" --candidate "$ref" --root "$long_parent/root"
status long-parent 0
test "$("$cas" import "$t/import" "$long_parent/root")" = "$tree"
test "$(stat -c '%a' "$long_parent/root/hlab-build")" = 555
test "$(stat -c '%a' "$long_parent/root/libc.so.6")" = 444
pass 'a resolved parent that gives the exact 4084-byte staging path installs the complete tree'

leaf_229=$(perl -e 'print "l" x 229')
record max-leaf env -i "$package" install --store "$closure" --candidate "$ref" --root "$t/$leaf_229"
status max-leaf 0
test "$("$cas" import "$t/import" "$t/$leaf_229")" = "$tree"
long_refused=$(directory_at_length "$t/long-refused" 4054)
mkdir -p "$long_refused" "$t/leaf-refused"
for bound in leaf staging-path; do
    case "$bound" in
        leaf) refused_root=$t/leaf-refused/${leaf_229}l;;
        staging-path) refused_root=$long_refused/root;;
    esac
    preflight "too-long-$bound" env -i "$package" install --store "$closure" --candidate "$ref" --root "$refused_root"
    status "too-long-$bound" 1
    exact_error "too-long-$bound" "error install $refused_root: File name too long"
    test -z "$(ls -A "${refused_root%/*}")"
done
pass 'the 229-byte leaf is usable, and both excessive staging bounds refuse before writing'

ln -s "$long_refused" "$t/long-link"
preflight too-long-resolved env -i "$package" install --store "$closure" --candidate "$ref" --root "$t/long-link/root"
status too-long-resolved 1
exact_error too-long-resolved "error install $t/long-link/root: File name too long"
test -z "$(ls -A "$long_refused")"
pass 'the staging bound applies to the parent once its symbolic links are followed'

# The last blob of the tree is absent, so the files before it are written under
# a parent whose staging paths exceed the system's bound, and must be removed.
broken=$t/long-failure-store
copy_closure "$broken" "$t/closure"
last_ref=blob,$(wc -c < "$installed/libm.so.6"),$("$cas" hash-blob < "$installed/libm.so.6")
rm -- "$(object "$broken" "$last_ref")"
long_failed=$(directory_at_length "$t/long-failed" 4053)
mkdir -p "$long_failed"
record long-failure env -i "$package" install --store "$broken" --candidate "$ref" --root "$long_failed/root"
status long-failure 1
test ! -s "$t/long-failure.out"
suffix_error long-failure 'error store' "missing $last_ref at \"libm.so.6\" of package $label"
test -z "$(ls -A "$long_failed")"
pass 'a failed installation under a long parent removes everything that it wrote'

other_package=$ws/system/build-engine/package.sexp
cat > "$other_package" <<'EOF'
(ns package (:require [package.core :refer [defpackage flat]]))
(defpackage witness {:build [(flat "package-manager:node-formats")] :commands [] :requires []})
EOF
candidate private-target "$t/package-config" build-engine:witness
status private-target 1
printf '%s\n' 'error graph consumer build-engine: dependency package-manager:node-formats is not exported' \
    'error build hlab-build artifacts for project build-engine exited with status 1' > "$t/private-target.expected"
diff -u "$t/private-target.expected" "$t/private-target.err"
test ! -s "$t/private-target.out"
no_actions private-target
pass 'candidate refuses a target of another project that is not exported'

cat > "$other_package" <<'EOF'
(ns package (:require [package.core :refer [defpackage flat]]))
(defpackage witness {:build [(flat "package-cli:hlab-package")] :commands [] :requires []})
EOF
candidate product-target "$t/package-config" build-engine:witness
status product-target 1
printf '%s\n' 'error graph consumer build-engine: dependency package-cli:hlab-package has product visibility (package, not build)' \
    'error build hlab-build artifacts for project build-engine exited with status 1' > "$t/product-target.expected"
diff -u "$t/product-target.expected" "$t/product-target.err"
test ! -s "$t/product-target.out"
no_actions product-target
pass 'candidate refuses a target exported only to another product'

cat > "$other_package" <<'EOF'
(ns package (:require [package.core :refer [defpackage]]))
(defpackage witness
  {:build [] :commands ["witness"] :requires []})
EOF
candidate macro-error "$t/package-config" build-engine:witness
status macro-error 1
no_actions macro-error
expected="error evaluation-invalid $other_package:2:1: witness: field :commands: command witness of a built package does not start with hlab-"
printf '%s\n' "$expected" \
    "  in package ($other_package:2:1)" \
    "  expanding defpackage ($other_package:2:1)" \
    "  evaluating $other_package" > "$t/macro-error.expected"
diff -u "$t/macro-error.expected" "$t/macro-error.err"
pass 'defpackage reports a native field failure at the macro call'

cat > "$other_package" <<'EOF'
(ns package (:require [package.core :refer [defpackage]]))
(defpackage ^{:package/package false} witness {:build [] :commands [] :requires []})
EOF
candidate unrelated-before "$t/package-config" build-engine:witness
status unrelated-before 0
no_actions unrelated-before
pass 'defpackage sets its own mark after the written metadata'

record_candidate work-failure env -i "$package" candidate --config "$t/package-config" --workspace "$ws" \
    --revision "$revision" --platform "$platform" --hlab-build "$engine" --build-config "$t/build-config" \
    --store "$store" --index "$index" --scratch "$scratch" --trace "$t/traces/work-failure" \
    --work "$t/absent-work" build-engine:witness
status work-failure 1
suffix_error work-failure 'error system' 'No such file or directory'
test ! -s "$t/work-failure.out"
test ! -e "$t/traces/work-failure"
pass 'a private directory is required even with no engine runs, and failure publishes nothing'

# Observe the process protocol using a separate executable. Use a nonempty
# input and environment on the caller's side so inheriting either is detectable.
probe="$t/engine-probe"
printf '#!%s\n' "$(command -v perl)" > "$probe"
cat >> "$probe" <<'EOF'
use strict;
use warnings;
use File::Basename qw(dirname basename);
my $work = dirname($0);
die "engine inherited environment\n" if %ENV;
my $read = read(STDIN, my $byte, 1);
die "engine inherited input\n" unless defined($read) && $read == 0;
my @expected = ('artifacts', '--config', "$work/build-config", '--workspace', "$work/workspace",
    '--store', "$work/building-store", '--index', "$work/index", '--scratch', "$work/scratch",
    '--trace', "$work/traces/probe", '--consumer', 'build-cli', '--emit');
for my $word (@expected) {
    die "expected engine argument $word\n" unless @ARGV && shift(@ARGV) eq $word;
}
my $report = shift @ARGV;
die "wrong report path\n" unless defined($report) &&
    $report =~ m{\A\Q$work\E/private/hlab-package\.[^/]{6}/build-cli\.report\z};
my @stat = stat dirname($report);
die "report directory is not private\n" unless @stat && ($stat[2] & 0777) == 0700;
die "wrong engine labels\n" unless "@ARGV" eq 'build-cli:hlab-build build-cli:second';
print "engine probe stdout\n";
print STDERR "engine probe stderr\n";
exit 9;
EOF
chmod +x "$probe"
package_file=$ws/system/build-cli/package.sexp
cat > "$package_file" <<'EOF'
(ns package (:require [package.core :refer [defpackage flat]]))
(defpackage ^{:export :public} hlab-build
  {:build [(flat "second") (flat "hlab-build")] :commands [] :requires []})
EOF
printf 'caller input\n' > "$t/probe-input"
record_candidate probe sh -c 'input=$1; shift; exec "$@" < "$input"' sh "$t/probe-input" \
    env -i M0006_PROBE=caller "$package" candidate --config "$t/package-config" --workspace "$ws" \
    --revision "$revision" --platform "$platform" --hlab-build "$probe" --build-config "$t/build-config" \
    --store "$store" --index "$index" --scratch "$scratch" --trace "$t/traces/probe" \
    --work "$t/private" "$label" "$label"
status probe 1
printf 'engine probe stdout\n' | diff -u - "$t/probe.out"
printf '%s\n' 'engine probe stderr' \
    'error build hlab-build artifacts for project build-cli exited with status 9' > "$t/probe.expected"
diff -u "$t/probe.expected" "$t/probe.err"
pass 'engine receives the exact process arguments, empty environment and input, with streams inherited'

# The mode of the private directory does not come from the caller's umask: the
# probe checks it again under one that removes every permission.
record_candidate probe-umask sh -c 'input=$1; shift; umask 0777; exec "$@" < "$input"' sh "$t/probe-input" \
    env -i M0006_PROBE=caller "$package" candidate --config "$t/package-config" --workspace "$ws" \
    --revision "$revision" --platform "$platform" --hlab-build "$probe" --build-config "$t/build-config" \
    --store "$store" --index "$index" --scratch "$scratch" --trace "$t/traces/probe" \
    --work "$t/private" "$label" "$label"
status probe-umask 1
diff -u "$t/probe.expected" "$t/probe-umask.err"
pass 'the private directory has mode 0700 under a umask that removes every permission'

# Another writer takes the name of the private directory while the engine runs.
# The command empties the directory that it created, leaves the other one and
# names it: alone when all else succeeded, after the other failure otherwise.
for outcome in succeeds fails; do
    replacer=$t/engine-replaces-and-$outcome
    printf '#!%s\n' "$(command -v perl)" > "$replacer"
    cat >> "$replacer" <<'EOF'
use strict;
use warnings;
use File::Basename qw(dirname);
my $t = dirname($0);
my ($outcome) = $0 =~ /-(\w+)\z/;
shift @ARGV;
my %flags;
while (@ARGV && $ARGV[0] =~ /\A--/) {
    my $name = shift @ARGV;
    $flags{$name} = shift @ARGV;
}
my $report = $flags{'--emit'};
my $private = dirname($report);
sub put { open my $out, '>:raw', $_[0] or die "$_[0]: $!\n"; print {$out} $_[1]; close $out or die; }
sub str { return pack('V/a*', $_[0]); }
put("$private/owned", 'created in the private directory');
rename $private, "$t/aside-$outcome" or die "rename: $!\n";
mkdir $private, 0700 or die "mkdir: $!\n";
put("$private/sentinel", 'foreign');
put($report, "HBLD\007\001" . str($flags{'--consumer'}) . pack('V', scalar @ARGV) .
    join('', map { str($_) . "\001" . str('ocaml') . str('x86_64-unknown-linux-gnu') . pack('V', 0) }
        sort @ARGV));
exit($outcome eq 'fails' ? 9 : 0);
EOF
    chmod u+x "$replacer"
    mkdir "$t/private-$outcome"
    object_list "$store" > "$t/replaced-$outcome.objects.before"
    record "replaced-$outcome" env -i "$package" candidate --config "$t/package-config" --workspace "$ws" \
        --revision "replaced-$outcome" --platform "$platform" --hlab-build "$replacer" \
        --build-config "$t/build-config" --store "$store" --index "$index" --scratch "$scratch" \
        --trace "$t/traces/replaced-$outcome" --work "$t/private-$outcome" "$label"
    object_list "$store" > "$t/replaced-$outcome.objects.after"
    status "replaced-$outcome" 1
    test ! -s "$t/replaced-$outcome.out"
    set -- "$t/private-$outcome"/hlab-package.*
    test "$#" -eq 1
    test "$(cat "$1/sentinel")" = foreign
    test -f "$1/build-cli.report"
    test -z "$(ls -A "$t/aside-$outcome")" || die "replaced-$outcome: the created directory was not emptied"
    {
        [ "$outcome" = succeeds ] ||
            printf '%s\n' 'error build hlab-build artifacts for project build-cli exited with status 9'
        printf 'error system cannot remove %s: it is no longer the directory that was created\n' "$1"
    } > "$t/replaced-$outcome.expected"
    diff -u "$t/replaced-$outcome.expected" "$t/replaced-$outcome.err"
done
! cmp -s "$t/replaced-succeeds.objects.before" "$t/replaced-succeeds.objects.after" ||
    die 'the candidate is not in the store'
diff -u "$t/replaced-fails.objects.before" "$t/replaced-fails.objects.after"
# Preparing the same candidate again finds everything there.
revision_before=$revision
revision=replaced-succeeds
candidate_with_engine replaced-again "$t/package-config" "$(stand_in empty-outputs)" "$label"
revision=$revision_before
status replaced-again 0
diff -u "$t/replaced-again.objects.before" "$t/replaced-again.objects.after"
pass 'a replaced private directory is left and named, and the candidate stays in the store'

handoff_failures=0
for problem in consumer different-labels more-labels no-target signal; do
    case "$problem" in
        consumer) diagnostic='error build artifact report for project build-cli: consumer is other';;
        different-labels|more-labels)
            diagnostic='error build artifact report for project build-cli: targets differ from those asked';;
        no-target) diagnostic='error build artifact report for project build-cli: no target';;
        signal) diagnostic='error build hlab-build artifacts for project build-cli was killed by signal 15';;
    esac
    tag=stand-in-$problem
    if (
        candidate_with_engine "$tag" "$t/package-config" "$(stand_in "$problem")" "$label" || exit 1
        status "$tag" 1
        exact_error "$tag" "$diagnostic"
        test ! -s "$t/$tag.out" || die "$tag: refused candidate printed output"
        no_actions "$tag"
    ); then
        pass "engine handoff rejects $problem without publishing any object"
    else
        handoff_failures=$((handoff_failures + 1))
    fi
done
test "$handoff_failures" -eq 0 || die "$handoff_failures engine handoff refusals differed"

cat >> "$other_package" <<'EOF'
(defpackage zeta-runtime {:build [] :commands [] :requires []})
(defpackage alpha-runtime {:build [] :commands [] :requires []})
(defpackage ref-order {:build [] :commands [] :requires [zeta-runtime alpha-runtime]})
EOF
candidate ref-order "$t/package-config" build-engine:ref-order
status ref-order 0
no_actions ref-order
alpha=$(package_ref ref-order build-engine:alpha-runtime)
zeta=$(package_ref ref-order build-engine:zeta-runtime)
holder=$(package_ref ref-order build-engine:ref-order)
test -n "$alpha" && test -n "$zeta" && test "$alpha" != "$zeta"
decode_node "$alpha" | grep -Fx "$(printf 'package\tbuild-engine:alpha-runtime\tbuilt\tx86_64-unknown-linux-gnu')"
decode_node "$zeta" | grep -Fx "$(printf 'package\tbuild-engine:zeta-runtime\tbuilt\tx86_64-unknown-linux-gnu')"
decode_node "$holder" | grep '^requires' > "$t/ref-order.references"
printf 'requires\tbuild-engine:alpha-runtime\t%s\nrequires\tbuild-engine:zeta-runtime\t%s\n' "$alpha" "$zeta" \
    > "$t/ref-order.references.expected"
diff -u "$t/ref-order.references.expected" "$t/ref-order.references" || die 'published package references do not follow the required labels'
pass 'the published package references follow the bytewise order of required labels'

mkdir "$t/empty-install"
empty_root=$t/empty-install/root
record install-empty env -i "$package" install --store "$store" \
    --candidate "$(candidate_ref ref-order)" --root "$empty_root"
status install-empty 0
test -d "$empty_root" && test ! -L "$empty_root" || die 'empty installation did not publish a directory'
test -z "$(ls -A "$empty_root")" || die 'empty installation root contains entries'
test "$(stat -c '%a' "$empty_root")" = 555 || die 'empty installation root mode differs from 0555'
test "$(ls -A "$t/empty-install")" = root || die 'empty installation left staging entries'
pass 'installing only empty packages publishes an empty root with mode 0555 and no staging entries'

# Standard output fails after the candidate is in the store: a status and a
# diagnostic, and the candidate stays.
for output in full-device closed-pipe; do
    set -- env -i "$package" candidate --config "$t/package-config" --workspace "$ws" \
        --revision "$output" --platform "$platform" --hlab-build /unused-engine \
        --build-config "$t/build-config" --store "$store" --index "$index" --scratch "$scratch" \
        --trace "$t/traces/$output" --work "$t/private" build-engine:ref-order
    object_list "$store" > "$t/$output.objects.before"
    case "$output" in
        full-device)
            message='No space left on device'
            record "$output" sh -c 'exec "$@" > /dev/full' sh "$@";;
        closed-pipe)
            message='Broken pipe'
            record "$output" perl -e '
                pipe(my $reader, my $writer) or die $!;
                close $reader or die $!;
                open STDOUT, ">&", $writer or die $!;
                close $writer or die $!;
                exec @ARGV or die $!;
            ' "$@";;
    esac
    object_list "$store" > "$t/$output.objects.after"
    status "$output" 1
    exact_error "$output" "error system $message"
    no_work
    ! cmp -s "$t/$output.objects.before" "$t/$output.objects.after" || die "$output: nothing was published"
    record_candidate "$output-again" "$@"
    status "$output-again" 0
    test -n "$(candidate_ref "$output-again")"
    diff -u "$t/$output.objects.after" "$t/$output-again.objects.after"
    pass "candidate reports a $output on standard output and leaves the candidate in the store"
done

# Test through an explicit package.* function whose result is observable in
# the normalized declaration, without assuming the implementation of flat.
vocabulary=$ws/system/package-manager/modules
test ! -e "$vocabulary/acceptance-layout.sexp"
cat > "$package_file" <<'EOF'
(ns package (:require [package.core :refer [defpackage]] [package.acceptance-layout :refer [layout]]))
(defpackage ^{:export :public} hlab-build
  {:build [(layout "hlab-build")] :commands ["hlab-build"] :requires []})
EOF
write_layout() {
    printf '(ns package.acceptance-layout {:export :public})\n(defn layout [target] %s)\n' "$1" \
        > "$vocabulary/acceptance-layout.sexp"
}
write_layout '{:target target :directory "." :outputs :all}'
candidate layout-before "$t/package-config" "$label"
status layout-before 0
no_actions layout-before
test "$(candidate_ref layout-before)" = "$ref"
write_layout '(let [directory "."] {:outputs :all :directory directory :target target})'
candidate layout-equal "$t/package-config" "$label"
status layout-equal 0
no_actions layout-equal
test "$(candidate_ref layout-equal)" = "$ref"
write_layout '{:target target :directory "bin" :outputs :all}'
candidate layout-different "$t/package-config" "$label"
status layout-different 0
no_actions layout-different
changed_ref=$(candidate_ref layout-different)
test -n "$changed_ref" && test "$changed_ref" != "$ref"
changed_tree=$("$cas" closure "$store" "$changed_ref" | sed -n '3p')
test "$changed_tree" != "$tree"
candidate unrelated-after "$t/package-config" build-engine:witness
status unrelated-after 0
no_actions unrelated-after
test "$(candidate_ref unrelated-before)" = "$(candidate_ref unrelated-after)"
pass 'vocabulary edits reuse all actions; only the layout change changes the relevant candidate'

state() {
    state_tag=$1
    for command in evaluate summarize; do
        env -i "$engine" "$command" --config "$t/build-config" --workspace "$ws" --emit "$t/$state_tag.$command"
    done
    build "$state_tag" "$label"
    no_actions "$state_tag"
}
state with-package-files
find "$ws" -name package.sexp -type f -delete
state without-package-files
for command in evaluate summarize; do cmp "$t/with-package-files.$command" "$t/without-package-files.$command"; done
diff -r "$t/with-package-files.restored" "$t/without-package-files.restored"
pass 'adding or removing package files leaves bundles, summaries, actions and outputs unchanged'

# Every required configuration line is checked independently. Namespace-project
# is optional; the valid invocation above deliberately has none.
for key in package-manager-config eval-time-limit-ms eval-memory-limit-bytes eval-depth-limit language-library; do
    invalid=$t/config-missing-$key
    sed "/^$key /d" "$t/package-config" > "$invalid"
    candidate "config-$key" "$invalid" "$label"
    status "config-$key" 2
    expected=$key
    [ "$key" != package-manager-config ] || expected='package-manager-config 1'
    exact_error "config-$key" "error config $invalid: missing $expected"
    no_actions "config-$key"
done
for malformed in version duplicate blank time-zero memory-overflow depth-overflow namespace-relative \
    library-parent unknown nul utf8 final-lf; do
    invalid=$t/config-$malformed
    number=6
    case "$malformed" in
        version) number=1; sed '1s/ 1$/ 2/' "$t/package-config" > "$invalid" ;;
        final-lf) printf 'package-manager-config 1' > "$invalid" ;;
        time-zero) number=2; sed '2s/ 60000$/ 0/' "$t/package-config" > "$invalid" ;;
        memory-overflow) number=3; sed '3s/ 1073741824$/ 18446744073709551616/' "$t/package-config" > "$invalid" ;;
        depth-overflow) number=4; sed '4s/ 10000$/ 10001/' "$t/package-config" > "$invalid" ;;
        library-parent) number=5; sed '5s| foundation/sexp-lang$| ../bad|' "$t/package-config" > "$invalid" ;;
        *) cp "$t/package-config" "$invalid"
           case "$malformed" in
               duplicate) printf 'language-library foundation/sexp-lang\n' ;;
               blank) printf '\n' ;;
               namespace-relative) printf 'namespace-project system/package-manager\n' ;;
               unknown) printf 'other value\n' ;;
               nul) printf 'namespace-project /some\000where\n' ;;
               utf8) printf 'namespace-project /some\377where\n' ;;
           esac >> "$invalid" ;;
    esac
    expected="malformed or duplicate line $number"
    [ "$malformed" != final-lf ] || expected='missing final LF'
    candidate "malformed-$malformed" "$invalid" "$label"
    status "malformed-$malformed" 2
    exact_error "malformed-$malformed" "error config $invalid: $expected"
    no_actions "malformed-$malformed"
done
pass 'every required configuration line has no default, malformed configuration is refused before work'
candidate unreadable-config "$t/does-not-exist" "$label"
status unreadable-config 2
suffix_error unreadable-config 'error config' 'No such file or directory'
no_actions unreadable-config
pass 'a missing configuration file is refused as a configuration error'

# The catalog token is valid for hlab-build even if it is too long to name
# a candidate platform. The report must reach the package's platform check.
long_platform=xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx
mkdir "$ws/system/long-platform"
printf 'let () = print_endline "platform witness"\n' > "$ws/system/long-platform/sample.ml"
cat > "$ws/system/long-platform/build.sexp" <<'EOF'
(ns build {:project "long-platform" :product "long-platform"}
  (:require [build.core :refer [deftarget]] [build.ocaml :refer [ocaml-binary]]))
(deftarget sample
  (ocaml-binary {:srcs ["sample.ml"] :links [] :flags [] :stdlib-libraries [] :c-link-flags []
                 :output "sample" :distribution :none}))
EOF
cat > "$ws/system/long-platform/package.sexp" <<'EOF'
(ns package (:require [package.core :refer [defpackage flat]]))
(defpackage sample {:build [(flat "sample")] :commands [] :requires []})
EOF
awk -v platform="$long_platform" '
    /^\(toolchain ocaml$/ { ocaml=1 }
    ocaml && /^  \(target / { printf "  (target \"%s\")\n", platform; ocaml=0; next }
    { print }
' "$ws/toolchains.sexp" > "$t/long-platform.catalog"
cp "$t/long-platform.catalog" "$ws/toolchains.sexp"
record long-artifacts env -i "$engine" artifacts --config "$t/build-config" --workspace "$ws" \
    --store "$store" --index "$index" --scratch "$scratch" --trace "$t/traces/long-artifacts" \
    --consumer long-platform --emit "$t/long-platform.report" long-platform:sample
status long-artifacts 0
test -s "$t/long-platform.report"
candidate long-platform "$t/package-config" long-platform:sample
status long-platform 1
exact_error long-platform \
    "error package long-platform:sample: target long-platform:sample was produced by toolchain ocaml for platform $long_platform, not x86_64-unknown-linux-gnu"
no_actions long-platform
pass 'a valid long producer platform reaches the candidate platform check'

mkdir "$scratch/occupied"
ln -s "$scratch/occupied" "$t/work-alias"
for option in workspace store index scratch; do
    case "$option" in
        workspace) protected=$ws; work_inside=$ws/system;;
        store) protected=$store; work_inside=$store/objects;;
        index) protected=$index; work_inside=$index/entries;;
        scratch) protected=$scratch; work_inside=$t/work-alias;;
    esac
    for location in "$protected" "$work_inside"; do
        test -d "$location"
        if [ "$location" = "$protected" ]; then relation=equal; else relation=inside; fi
        tag="work-$option-$relation"
        ls -A -- "$location" > "$t/$tag.entries.before"
        object_list "$store" > "$t/$tag.objects.before"
        preflight "$tag" env -i "$package" candidate --config "$t/package-config" --workspace "$ws" \
            --revision "$revision" --platform "$platform" --hlab-build /unused-engine --build-config "$t/build-config" \
            --store "$store" --index "$index" --scratch "$scratch" --trace "$t/traces/$tag" \
            --work "$location" long-platform:sample
        status "$tag" 2
        exact_error "$tag" "error usage --work $location is inside --$option $protected"
        ls -A -- "$location" | diff -u "$t/$tag.entries.before" -
        object_list "$store" | diff -u "$t/$tag.objects.before" -
        test ! -e "$t/traces/$tag"
    done
done
pass 'candidate rejects work equal to or inside each of the four protected directories'

# A path inside two protected directories is reported for the first option.
for first in store index; do
    case "$first" in
        store) set -- "$store" "$store/objects" "$scratch"; location=$store/objects; protected=$store;;
        index) set -- "$store" "$index" "$index"; location=$index/entries; protected=$index;;
    esac
    preflight "work-first-$first" env -i "$package" candidate --config "$t/package-config" --workspace "$ws" \
        --revision "$revision" --platform "$platform" --hlab-build /unused-engine --build-config "$t/build-config" \
        --store "$1" --index "$2" --scratch "$3" --trace "$t/traces/work-first-$first" \
        --work "$location" long-platform:sample
    status "work-first-$first" 2
    exact_error "work-first-$first" "error usage --work $location is inside --$first $protected"
done
pass 'candidate names the first option in order among those that hold the work directory'

# --work may hold the protected directories: only the private directory is written.
printf '%s\n' '(ns package (:require [package.core :refer [defpackage]]))' \
    '(defpackage witness {:build [] :commands [] :requires []})' > "$other_package"
candidate work-holds-none "$t/package-config" build-engine:witness
status work-holds-none 0
record_candidate work-holds-all env -i "$package" candidate --config "$t/package-config" --workspace "$ws" \
    --revision "$revision" --platform "$platform" --hlab-build /unused-engine --build-config "$t/build-config" \
    --store "$store" --index "$index" --scratch "$scratch" --trace "$t/traces/work-holds-all" \
    --work "$t" build-engine:witness
status work-holds-all 0
diff -u "$t/work-holds-none.out" "$t/work-holds-all.out"
test -z "$(find "$t" -maxdepth 1 -name 'hlab-package.*')"
pass 'candidate accepts a work directory that holds the protected directories'

if [ "$inject" = yes ]; then
    pair=$t/pair-store
    create_store "$pair"
    mkdir -p "$t/one/bin" "$t/two/bin" "$t/merged/bin"
    printf 'first package\n' > "$t/one/bin/hlab-one"
    chmod 755 "$t/one/bin/hlab-one"
    printf 'second package\n' > "$t/two/bin/other-data"
    cp -p "$t/one/bin/hlab-one" "$t/two/bin/other-data" "$t/merged/bin/"
    one_tree=$("$cas" import "$pair" "$t/one")
    two_tree=$("$cas" import "$pair" "$t/two")
    merged_tree=$("$cas" import "$pair" "$t/merged")
    perl "$here/make-invalid-candidate.pl" "$pair" "$cas" "$one_tree" shared-directory "$two_tree" > "$t/pair.refs"
    pair_ref=$(sed -n '1p' "$t/pair.refs")
    sh "$here/injection-matrix.sh" "$package" "$cas" "$closure" "$ref" "$tree" "$t/injections" \
        "$pair" "$pair_ref" "$merged_tree"
    pass 'system call injections preserve installation and candidate invariants'
else
    printf 'SKIP syscall injection matrix (--skip-injections)\n'
fi
