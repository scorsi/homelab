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

candidate() (
    candidate_tag=$1 config=$2; shift 2
    : > "$t/traces/$candidate_tag"
    record_candidate "$candidate_tag" env -i "$package" candidate --config "$config" --workspace "$ws" \
        --revision "$revision" --platform "$platform" --hlab-build "$engine" --build-config "$t/build-config" \
        --store "$store" --index "$index" --scratch "$scratch" --trace "$t/traces/$candidate_tag" \
        --work "$t/private" "$@"
)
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

# Keep the checks of the repository's own distributions and the closure
# used by the injection matrix.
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

# Keep the refusals whose after-state is not yet asserted by the scenarios.
other_package=$ws/system/build-engine/package.sexp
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
