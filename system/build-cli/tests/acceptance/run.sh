#!/bin/sh
# Black-box acceptance with the restored cas-test-tool; see README.md.
set -eu
[ "$#" -ge 5 ] || {
    echo "usage: run.sh BUILD_ENGINE RUSTC RUN STORE_TOOL WORK [--skip-directory-listing-errors] [CASE...]" >&2
    exit 2
}
here=$(CDPATH= cd -- "$(dirname "$0")" && pwd -P)
repo=$(CDPATH= cd -- "$here/../../../.." && pwd -P)
# shellcheck source=../../../../bootstrap/tools/shell-quote.sh
. "$repo/bootstrap/tools/shell-quote.sh"
engine=$1 rustc=$2 run=$3 store_tool=$4
shift 4
for tool in "$engine" "$rustc" "$store_tool" "$run/zig/run.sh" "$run/ocaml/run.sh"; do
    case "$tool" in /*) [ -x "$tool" ] || { echo "not executable: $tool" >&2; exit 2; };;
        *) echo "absolute path required: $tool" >&2; exit 2;; esac
done
umask 077
mkdir -p -- "$1"
root=$(mktemp -d "$(realpath -- "$1")/acceptance.XXXXXXXX")
case "$root/" in "$repo/"*) echo "WORK must be outside the checkout" >&2; exit 2;; esac
shift
skip_directory_listing_errors=no
if [ "${1:-}" = --skip-directory-listing-errors ]; then
    skip_directory_listing_errors=yes
    shift
fi
echo "Evidence: $root"
basepath=$(dirname "$(command -v env)")
target=x86_64-unknown-linux-gnu
failures=0

# Failing `rustc` and `cc` first on PATH: only the configured toolchain may run.
mkdir "$root/host"
for tool in rustc cc; do
    printf '#!/bin/sh\n: > %s\nexit 99\n' "$(shell_quote "$root/host-tool-ran")" > "$root/host/$tool"
    chmod 755 "$root/host/$tool"
done
# Undercounting is observable even when execution fails: fixture launchers
# count before delegating to the pinned compiler. The test linker is a member
# of the same fixture closure and delegates to the installed Zig driver.
printf '#!/bin/sh\nexec %s "$@"\n' "$(shell_quote "$run/rust/driver.sh")" > "$root/link"
toolchain="$(shell_quote "$rustc") \"-Clinker=\${0%/*}/link\" -Clinker-flavor=gcc"
# Every launcher records its own invocations: the count of tool runs does not rely on the build engine.
launches=$root/launches
launches_word=$(shell_quote "$launches")
: > "$launches"
printf '#!/bin/sh\necho launch >> %s\nexec %s "$@"\n' "$launches_word" "$toolchain" > "$root/launcher-a"
printf '#!/bin/sh\n# runner b\necho launch >> %s\nexec %s "$@"\n' "$launches_word" "$toolchain" > "$root/launcher-b"
# Observe the real launchers' calls to the base env utility without modifying
# the installed closure. Count Zig as a separate launcher for C sources,
# not when the Rust or OCaml compiler invokes it as a subordinate tool.
mkdir "$root/observe"
{
    printf '#!/bin/sh\nzig=no stub=no caller=no\nfor arg do\n'
    printf '    case "$arg" in %s|%s) echo launch >> %s; break;; %s) zig=yes;; work/stub.c) stub=yes;; work/tests/caller.c) caller=yes;; esac\n' \
        "$(shell_quote "$run/rust/distribution/bin/rustc")" \
        "$(shell_quote "$run/ocaml/distribution/ocamlopt.opt")" "$launches_word" \
        "$(shell_quote "$run/zig/distribution/zig")"
    printf 'done\nif [ "$zig:$caller" = yes:yes ]; then echo launch >> %s; fi\n' "$launches_word"
    printf 'if [ "$zig:$stub" = yes:yes ]; then\n    echo launch >> %s\n' "$launches_word"
    if [ -n "${HLAB_ACCEPTANCE_STRACE:-}" ]; then
        case "$HLAB_ACCEPTANCE_STRACE" in /*) test -x "$HLAB_ACCEPTANCE_STRACE";; *) exit 2;; esac
        printf '    if [ ! -e %s ]; then exec %s -f -qq -e trace=%%file -s 4096 -o %s %s "$@"; fi\n' \
            "$(shell_quote "$root/c-stub.files")" "$(shell_quote "$HLAB_ACCEPTANCE_STRACE")" \
            "$(shell_quote "$root/c-stub.files")" "$(shell_quote "$basepath/env")"
    fi
    printf 'fi\nexec %s "$@"\n' "$(shell_quote "$basepath/env")"
} > "$root/observe/env"
# Independent reproductions use the same toolchain without being counted.
printf '#!/bin/sh\nexec %s "$@"\n' "$toolchain" > "$root/reproducer"
chmod 755 "$root/link" "$root/launcher-a" "$root/launcher-b" "$root/reproducer" "$root/observe/env"
git -C "$repo" archive --format=tar HEAD > "$root/checkout.tar"

pass() { echo "PASS $case: $1"; }
fail() { echo "FAIL $case: $1"; failures=$((failures + 1)); }
check() { desc=$1; shift; if "$@"; then pass "$desc"; else fail "$desc"; fi; }

# Fixture workspaces read the library and vocabulary from the checkout under test.
fixture_namespaces() {
    printf 'language-library %s/foundation/sexp-lang\n' "$repo"
    for vocabulary_project in build-engine build-rules-c build-rules-ocaml build-rules-rust; do
        printf 'namespace-project %s/system/%s\n' "$repo" "$vocabulary_project"
    done
}

# config FILE LAUNCHER [omit-time|omit-memory|omit-depth] [TIME_MS MEMORY_BYTES]
# LAUNCHER is a fixture source, or RUN for an unmodified bootstrap toolchain.
config() {
    file=$1 launcher=$2 omit=${3:-none} time=${4:-60000} memory=${5:-1073741824} toolroot=$2
    action_path=$root/host:$basepath
    if [ "$launcher" = "$run" ]; then
        action_path=$root/observe:$action_path
    else
        toolroot=$file.toolchain
        mkdir -p "$toolroot"
        cp "$launcher" "$toolroot/launcher"
        cp "$root/link" "$toolroot/link"
    fi
    {
        echo 'build-engine-config 3'
        [ "$omit" = omit-time ] || echo "eval-time-limit-ms $time"
        [ "$omit" = omit-memory ] || echo "eval-memory-limit-bytes $memory"
        [ "$omit" = omit-depth ] || echo 'eval-depth-limit 10000'
        if [ "$namespace_location" = workspace ]; then
            echo 'language-library foundation/sexp-lang'
        else
            fixture_namespaces
        fi
        echo "toolchain-root rust $toolroot"
        echo "environment PATH $action_path"
        echo 'environment LC_ALL C'
    } > "$file"
}

fixture_catalog() {
    cat <<'EOF'
(toolchain-catalog 2)
(toolchain rust (host "x86_64-linux") (target "x86_64-unknown-linux-gnu")
  (location bound) (launcher "launcher") (uses)
  (members (file "launcher") (file "link")) (pins) (libraries))
EOF
}

# start_without_store NAME FIXTURE...: a fresh case directory, using "store" or fixtures under fixtures/.
start_without_store() {
    case=$1; shift
    c=$root/$case
    mkdir -p "$c/ws" "$c/scratch" "$c/traces"
    launcher_source=$root/launcher-a
    namespace_location=external
    for fixture do
        if [ "$fixture" = store ]; then
            tar -xf "$root/checkout.tar" -C "$c/ws"
            launcher_source=$run
            namespace_location=workspace
        else
            cp -R "$here/fixtures/$fixture/." "$c/ws/"
            find "$c/ws" -name build.sexp.in -exec sh -c 'for f do mv "$f" "${f%.in}"; done' sh {} +
        fi
    done
    if [ "$launcher_source" != "$run" ]; then fixture_catalog > "$c/ws/toolchains.sexp"; fi
    config "$c/config" "$launcher_source"
}

start() {
    start_without_store "$@"
    "$store_tool" create "$c/store" 1 b3 none
}

# record_command TAG COMMAND ARGS...: keep stdout, stderr and status.
record_command() {
    tag=$1; shift
    set +e
    "$@" > "$c/$tag.out" 2> "$c/$tag.err" < /dev/null
    echo "$?" > "$c/$tag.status"
    set -e
}

engine() {
    engine_tag=$1; shift
    record_command "$engine_tag" "$engine" "$@"
}

# build TAG [OPTIONS...] LABEL...: a build with a fresh trace and output directory.
build() {
    tag=$1; shift
    before=$(wc -l < "$launches")
    engine "$tag" build --config "$c/config" --workspace "$c/ws" --store "$c/store" \
        --index "$c/index" --scratch "$c/scratch" --trace "$c/traces/$tag.trace" --out "$c/$tag.outdir" "$@"
    [ -e "$c/traces/$tag.trace" ] || : > "$c/traces/$tag.trace"
    echo $(($(wc -l < "$launches") - before)) > "$c/$tag.launches"
    check "$tag trace matches the report" consistent "$tag"
}

status() { [ "$(cat "$c/$1.status")" = "$2" ]; }
requests() { grep -c '^request ' "$c/traces/$1.trace" || true; }
nreq() { [ "$(requests "$1")" = "$2" ]; }
line() { grep -qxF -- "$2" "$c/$1.out"; }
error() { grep -q "^error $2\( \|\$\)" "$c/$1.err"; }
diagnostic() { [ "$(sed -n '1p' "$c/$1.err")" = "$2" ]; }
key() { awk -v v="$2" -v l="$3" -v a="${4:-compile}" '$1 == v && $2 == l && $3 == a { print $4 }' "$c/$1.out"; }
verb() { [ -n "$(key "$@")" ]; }
requested() { grep -q "^request $2 " "$c/traces/$1.trace"; }
noout() { [ ! -e "$c/$1.outdir" ] || [ -z "$(find "$c/$1.outdir" -type f)" ]; }
same() { cmp -s "$1" "$2"; }

# Every executed, failed or rejected key was requested once, no hit was requested, and the
# counter at the launcher boundary observed one launch per request using a
# launcher. Test-run requests execute a CAS-mounted executable, not the launcher.
consistent() {
    t=$1
    [ "$(cat "$c/$t.launches")" = "$(awk '$1 == "request" && $3 != "test-run" { n++ } END { print n+0 }' "$c/traces/$t.trace")" ] || return 1
    awk '$1 == "executed" || $1 == "failed" || $1 == "rejected" { print $4 }' "$c/$t.out" | sort > "$c/$t.sent"
    awk '$1 == "request" { print $2 }' "$c/traces/$t.trace" | sort > "$c/$t.received"
    cmp -s "$c/$t.sent" "$c/$t.received" || return 1
    for k in $(awk '$1 == "hit" { print $4 }' "$c/$t.out"); do
        ! grep -q "^request $k " "$c/traces/$t.trace" || return 1
    done
}

# Reproduce an action independently, following the documented execution layout and arguments.
# reproduce PACKAGE_DIR FILES... -- RUSTC_ARGUMENTS...
reproduce() { reproduce_with "$root/reproducer" "$@"; }
reproduce_with() (
    compiler=$1; shift
    package=$1; shift
    rm -rf "$c/scratch/action"
    mkdir -p "$c/scratch/action/work" "$c/scratch/action/out"
    while [ "$1" != -- ]; do
        mkdir -p "$c/scratch/action/work/$(dirname "$1")"
        cp "$package/$1" "$c/scratch/action/work/$1"
        shift
    done
    shift
    cd "$c/scratch/action/work"
    action_env "$compiler" "$@" < /dev/null > ../stdout 2> ../stderr
)

action_env() { env -i "PATH=$(sed -n 's/^environment PATH //p' "$c/config")" LC_ALL=C "$@"; }

# The v1 index entry (not the action encoding) contains the private artifact.
# Read it independently; the oracle never takes the output from scratch.
indexed_output() {
    k=$1
    perl -e '
        use strict; use warnings;
        binmode STDIN;
        my ($want_key, $want_name, $want_exec) = @ARGV;
        my $n = length($want_name);
        read STDIN, my $entry, 121 + $n;
        my ($header, $key, $count, $len, $name, $exec, $kind, $size, $algo, $digest) =
            unpack "a6 H64 V V a$n C C Q< C H64", $entry;
        die "not the expected single-output entry" unless length($entry) == 121 + $n &&
            $header eq "HBLD\x04\x01" && $key eq $want_key && $count == 1 &&
            $len == $n && $name eq $want_name && $exec == $want_exec && $kind == 1 && $algo == 1;
        print "blob,$size,b3:$digest\n";
    ' "$@" < "$c/index/entries/$(echo "$k" | cut -c1-2)/$k"
}
test_executable() { indexed_output "$1" test 1; }

# The independent compile left ../test under precisely the same absolute cwd
# and with the same argv[0]. A run gets only declared runtime files, not sources.
test_run_oracle() (
    tag=$1 package=$2; shift 2
    rm -rf "$c/scratch/action/work"
    mkdir "$c/scratch/action/work"
    cd "$c/scratch/action/work"
    for path do mkdir -p "$(dirname "$path")"; cp "$package/$path" "$path"; done
    rc=0
    action_env ../test --test-threads=1 < /dev/null > "$c/$tag.stdout" 2> "$c/$tag.stderr" || rc=$?
    printf '%s\n' "$rc" > "$c/$tag.run-status"
)

# Serial libtest runs are ordered. Normalize only the duration on its summary line.
same_report() {
    sed '/^test result: /s/finished in [0-9.]*s$/finished in <duration>/' "$1" > "$c/actual.normalized" &&
        sed '/^test result: /s/finished in [0-9.]*s$/finished in <duration>/' "$2" > "$c/oracle.normalized" &&
        same "$c/actual.normalized" "$c/oracle.normalized"
}

store_dir() { echo "$c/ws/foundation/content-addressed-store"; }
# The flags below are those of foundation/content-addressed-store/build.sexp.
store_lib_oracle() {
    reproduce "$(store_dir)" $(cd "$(store_dir)" && ls src/*.rs) -- \
        --edition=2024 --crate-name=content_addressed_store --crate-type=staticlib "--target=$target" -Copt-level=2 \
        -Cpanic=unwind -Crelocation-model=pic src/lib.rs -o ../out/libcontent_addressed_store.a
    cp "$c/scratch/action/out/libcontent_addressed_store.a" "$c/oracle-libcontent_addressed_store.a"
}
store_test_oracle() {
    reproduce_with "$rustc" "$(store_dir)" $(cd "$(store_dir)" && ls src/*.rs) tests/unit.rs tests/canonical.rs tests/import.rs tests/canonical.tsv tests/blake3-official.tsv -- \
        --edition=2024 --crate-name=content_addressed_store --test "--target=$target" -Copt-level=0 src/lib.rs -o ../test
}
object_path() { # REF_TEXT -> object file in the store (the store's docs/store.md)
    digest=${1##*b3:}; kind=${1%%,*}
    echo "$c/store/objects/$kind/$(echo "$digest" | cut -c1-2)/b3:$digest"
}
ref_of() { awk -v l="$2" -v o="$3" '$1 == "output" && $2 == l && $3 == o { print $4 }' "$c/$1.out"; }
input_object() { # FILE -> where the store keeps it as a blob
    object_path "blob,$(wc -c < "$1"),$("$store_tool" hash-blob < "$1")"
}

# ---------------------------------------------------------------- criteria 2, 3 and reuse
case_store() {
    start store store
    build b1 content-addressed-store:archive content-addressed-store:test
    check 'empty caches: success' status b1 0
    check 'empty caches: library, test compile and test run requested' nreq b1 3
    check 'empty caches: content-addressed-store:archive executed' verb b1 executed content-addressed-store:archive
    check 'empty caches: content-addressed-store:test compiled' verb b1 executed content-addressed-store:test compile
    check 'empty caches: content-addressed-store:test ran' verb b1 executed content-addressed-store:test run
    out=$c/b1.outdir
    store_lib_oracle
    check 'library matches an independent build' same "$out/content-addressed-store/archive/libcontent_addressed_store.a" "$c/oracle-libcontent_addressed_store.a"
    check 'independent rustc compiles the store tests' store_test_oracle
    test_ref=$(test_executable "$(key b1 executed content-addressed-store:test compile)")
    "$store_tool" read "$c/store" "$test_ref" > "$c/read-test"
    check 'stored internal test executable matches independent rustc bytes' same "$c/read-test" "$c/scratch/action/test"
    check 'test executable is not exported' test ! -e "$out/content-addressed-store/test/test"
    test_run_oracle oracle-test "$(store_dir)"
    check 'test exit status matches the independent run' test "$(cat "$c/oracle-test.run-status")" = 0
    check 'test stdout matches an independent run' same_report "$out/content-addressed-store/test/stdout" "$c/oracle-test.stdout"
    check 'test stderr matches an independent run' same "$out/content-addressed-store/test/stderr" "$c/oracle-test.stderr"
    ref=$(ref_of b1 content-addressed-store:archive libcontent_addressed_store.a)
    "$store_tool" read "$c/store" "$ref" > "$c/read-libcontent_addressed_store.a"
    check 'library readable through the store' same "$c/read-libcontent_addressed_store.a" "$out/content-addressed-store/archive/libcontent_addressed_store.a"
    check 'host tools never ran' test ! -e "$root/host-tool-ran"

    build b2 content-addressed-store:archive content-addressed-store:test
    check 'unchanged: success' status b2 0
    check 'unchanged: no tool runs' nreq b2 0
    check 'unchanged: content-addressed-store:archive hit' verb b2 hit content-addressed-store:archive
    check 'unchanged: content-addressed-store:test compile hit' verb b2 hit content-addressed-store:test compile
    check 'unchanged: content-addressed-store:test run hit' verb b2 hit content-addressed-store:test run
    check 'unchanged: library restored' same "$c/b2.outdir/content-addressed-store/archive/libcontent_addressed_store.a" "$out/content-addressed-store/archive/libcontent_addressed_store.a"
    check 'unchanged: test output restored' same "$c/b2.outdir/content-addressed-store/test/stdout" "$out/content-addressed-store/test/stdout"

    printf '\n' >> "$(store_dir)/tests/canonical.tsv"
    build b3 content-addressed-store:archive content-addressed-store:test
    check 'test input changed: success' status b3 0
    check 'embedded test input changed: compile and run requested' nreq b3 2
    check 'test input changed: content-addressed-store:test compiled' verb b3 executed content-addressed-store:test compile
    check 'test input changed: content-addressed-store:test ran' verb b3 executed content-addressed-store:test run
    check 'test input changed: content-addressed-store:archive not recompiled' verb b3 hit content-addressed-store:archive

    printf '; a comment only\n' >> "$(store_dir)/build.sexp"
    build b4 content-addressed-store:archive content-addressed-store:test
    check 'comment changed: success' status b4 0
    check 'comment changed: no request' nreq b4 0

    check 'library object at its store path' test -f "$(object_path "$ref")"
    rm -f "$(object_path "$ref")"
    build b5 content-addressed-store:archive content-addressed-store:test
    check 'output removed from the store: success' status b5 0
    check 'output removed from the store: content-addressed-store:archive executed again' verb b5 executed content-addressed-store:archive
    check 'output removed from the store: content-addressed-store:test compile hit' verb b5 hit content-addressed-store:test compile
    check 'output removed from the store: content-addressed-store:test run hit' verb b5 hit content-addressed-store:test run

    ref=$(ref_of b5 content-addressed-store:archive libcontent_addressed_store.a)
    object=$(object_path "$ref")
    chmod u+w "$object"
    printf 'X' | dd of="$object" bs=1 seek=40 conv=notrunc 2> /dev/null
    build b6 content-addressed-store:archive content-addressed-store:test
    check 'corrupt output: failure' status b6 1
    check 'corrupt output: reported as store corruption' error b6 store-corrupt
    check 'corrupt output: no request' nreq b6 0
    # Republishing the content repairs the object (CONTENT-ADDRESSED-STORE-ADR-0002).
    "$store_tool" put-blob "$c/store" "$c/b5.outdir/content-addressed-store/archive/libcontent_addressed_store.a" > /dev/null

    k=$(key b5 executed content-addressed-store:archive)
    entry=$c/index/entries/$(echo "$k" | cut -c1-2)/$k
    check 'index entry stored at its documented path' test -f "$entry"
    printf 'garbage' > "$entry"
    build b7 content-addressed-store:archive content-addressed-store:test
    check 'corrupt index entry: failure' status b7 1
    check 'corrupt index entry: reported as index corruption' error b7 index-corrupt
    check 'corrupt index entry: no request' nreq b7 0
}

case_c_abi() {
    start c-abi store
    printf 'toolchain-root c %s\n' "$run" >> "$c/config"
    label=content-addressed-store:caller
    build cold "$label"
    check 'C ABI caller builds and runs without an OCaml toolchain' status cold 0
    check 'cold: Rust archive, C compile/link and C test run' nreq cold 3
    check 'C caller exports its executable' test -x "$c/cold.outdir/content-addressed-store/caller/test"
    build warm "$label"
    check 'warm: C caller succeeds' status warm 0
    check 'warm: C caller reuses both actions' nreq warm 0

    manifest=$(store_dir)/build.sexp
    cp "$manifest" "$c/valid"
    call_line=$(grep -n '^  (c-test$' "$c/valid" | cut -d: -f1)
    sed "/^  (c-test$/{n;s/{/{:toolchain :ocaml /;}" "$c/valid" > "$manifest"
    build wrong_toolchain "$label"
    check 'c-test refuses any per-target toolchain selection' diagnostic wrong_toolchain \
        "error evaluation-invalid $manifest:$call_line:3: c-test: unknown field :toolchain"
    check 'wrong toolchain: no requests' nreq wrong_toolchain 0

    sed 's/^  (c-test$/  (c-object/' "$c/valid" > "$manifest"
    build obsolete_rule "$label"
    check 'the old c-object rule is not registered' diagnostic obsolete_rule \
        "error evaluation-analysis $manifest:$call_line:4: unresolved symbol: c-object"
    check 'obsolete rule: no requests' nreq obsolete_rule 0
}

case_store_create() {
    start_without_store store-create producer
    build missing chain:other
    check 'missing store: build fails' status missing 1
    check 'missing store: reports a store open error' grep -q '^error execution open store:' "$c/missing.err"
    check 'missing store: no request' nreq missing 0
    check 'missing store: instance path stays absent' test ! -e "$c/store"
    check 'missing store: index path stays absent' test ! -e "$c/index"

    for opt in store layout-version algorithm encoding; do
        set --
        [ "$opt" = store ] || set -- "$@" --store "$c/store"
        [ "$opt" = layout-version ] || set -- "$@" --layout-version 1
        [ "$opt" = algorithm ] || set -- "$@" --algorithm b3
        [ "$opt" = encoding ] || set -- "$@" --encoding none
        engine "no-$opt" store-create "$@"
        check "missing --$opt: exit status 2" status "no-$opt" 2
        check "missing --$opt: usage names the option" grep -qxF "error usage missing --$opt" "$c/no-$opt.err"
    done
    engine relative store-create --store relative --layout-version 1 --algorithm b3 --encoding none
    check 'relative instance path: exit status 2' status relative 2
    check 'relative instance path: usage error' error relative usage
    engine overflow store-create --store "$c/store" --layout-version 4294967297 --algorithm b3 --encoding none
    check 'overflowing layout version: exit status 2' status overflow 2
    check 'overflowing layout version: usage error' error overflow usage
    engine unsupported store-create --store "$c/store" --layout-version 2 --algorithm b3 --encoding none
    check 'unsupported configuration: exit status 1' status unsupported 1
    check 'unsupported configuration: store creation error' \
        grep -qxF 'error execution create store: unsupported store configuration' "$c/unsupported.err"
    check 'rejected creation: instance path stays absent' test ! -e "$c/store"

    engine create store-create --store "$c/store" --layout-version 1 --algorithm b3 --encoding none
    check 'explicit creation succeeds' status create 0
    check 'test tool verifies the new instance' "$store_tool" verify "$c/store" check
    engine existing store-create --store "$c/store" --layout-version 1 --algorithm b3 --encoding none
    check 'existing instance: creation fails' status existing 1
    check 'existing instance: store creation error' grep -q '^error execution create store:' "$c/existing.err"
    build first chain:other
    check 'build into the explicitly created store succeeds' status first 0
    check 'build into the explicitly created store requests one action' nreq first 1
    check 'test tool verifies the instance after building' "$store_tool" verify "$c/store" check
}

case_store_layout() {
    start store-layout store
    build seed content-addressed-store:archive
    check 'valid store: build succeeds' status seed 0
    build cached content-addressed-store:archive
    check 'valid store: cached result is reused' verb cached hit content-addressed-store:archive

    mv "$c/store/objects/blob" "$c/removed-blob"
    build broken content-addressed-store:archive
    check 'missing namespace: build fails' status broken 1
    check 'missing namespace: no request' nreq broken 0
    check 'missing namespace: no hit or other action report' test ! -s "$c/broken.out"
    check 'missing namespace: reported as a store open error' \
        grep -q '^error execution open store: store directory .*/objects/blob:' "$c/broken.err"
}

# Evaluated declarations do not depend on other files found beside a build file.
case_neighbours() {
    start neighbours store
    engine e1 evaluate --config "$c/config" --workspace "$c/ws" --emit "$c/clean.bundle"
    mkdir -p "$(store_dir)/cache" "$(store_dir)/.git/build.sexp" "$c/outside" "$c/ws/mixed" "$c/ws/upper"
    printf '(ns build {:project "other" :product "other"})\n' > "$(store_dir)/build.sexp.orig"
    printf '(ns build {:project "other" :product "other"})\n' > "$(store_dir)/build.sexp~"
    printf 'not a build file' > "$(store_dir)/cache/build.sexp.bin"
    cp "$(store_dir)/build.sexp" "$(store_dir)/BUILD"
    cp "$(store_dir)/build.sexp" "$(store_dir)/Build.sexp"
    cp "$(store_dir)/build.sexp" "$c/ws/mixed/Build.sexp"
    cp "$(store_dir)/build.sexp" "$c/ws/upper/BUILD.SEXP"
    cp "$(store_dir)/build.sexp" "$c/outside/build.sexp"
    ln -s "$c/outside" "$(store_dir)/linked-directory"
    engine e2 evaluate --config "$c/config" --workspace "$c/ws" --emit "$c/planted.bundle"
    check 'evaluate succeeds' status e1 0
    check 'planted neighbour files ignored' status e2 0
    check 'identical declarations' same "$c/clean.bundle" "$c/planted.bundle"
    sed -i '2i; a comment shifts the source locations' "$(store_dir)/build.sexp"
    engine e3 evaluate --config "$c/config" --workspace "$c/ws" --emit "$c/comment.bundle"
    check 'comment change evaluates' status e3 0
    check 'comment change preserves identical bundle bytes' same "$c/clean.bundle" "$c/comment.bundle"
}

case_manifest_name() {
    start manifest-name
    engine e1 evaluate --config "$c/config" --workspace "$c/ws" --emit "$c/empty.bundle"
    mkdir -p "$c/ws/foundation/p"
    {
        rust_manifest_header p rust-library
        link_target old rust-library BUILD ''
    } > "$c/ws/foundation/p/BUILD"
    engine e2 evaluate --config "$c/config" --workspace "$c/ws" --emit "$c/planted.bundle"
    check 'evaluate succeeds on an empty workspace' status e1 0
    check 'evaluate succeeds with BUILD only' status e2 0
    check 'BUILD alone adds no package' same "$c/empty.bundle" "$c/planted.bundle"

    cp "$c/ws/foundation/p/BUILD" "$c/ws/foundation/p/build.sexp"
    engine p1 plan --config "$c/config" --workspace "$c/ws" --scratch "$c/scratch" --emit-actions "$c/p1.actions" p:old
    check 'BUILD can be selected as a regular input' status p1 0
    check 'target using BUILD as its source has an action' test -n "$(key p1 action p:old)"
}

case_manifest_kind() {
    for kind in symlink directory fifo; do
        start "manifest-$kind" producer
        mkdir "$c/ws/foundation/bad"
        manifest=$c/ws/foundation/bad/build.sexp
        case "$kind" in
            symlink) ln -s ../chain/build.sexp "$manifest" ;;
            directory) mkdir "$manifest" ;;
            fifo) mkfifo "$manifest" ;;
        esac

        engine e1 evaluate --config "$c/config" --workspace "$c/ws" --emit "$c/bad.bundle"
        engine p1 plan --config "$c/config" --workspace "$c/ws" --scratch "$c/scratch" --emit-actions "$c/p1.actions" chain:other
        engine a1 affected --config "$c/config" --base "$c/ws" --head "$c/ws"
        build b1 chain:other
        for attempt in e1 p1 a1 b1; do
            check "$attempt rejects the $kind" status "$attempt" 1
            check "$attempt reports a graph error naming the $kind" \
                grep -qxF "error graph $manifest: build file is not a regular file" "$c/$attempt.err"
        done
        check 'invalid manifest: no bundle emitted' test ! -e "$c/bad.bundle"
        check 'invalid manifest: no plan emitted' test ! -e "$c/p1.actions"
        check 'invalid manifest: no request' nreq b1 0
    done
}

# ---------------------------------------------------------------- producer and runner
case_producer() {
    start producer producer
    labels='chain:app chain:gen chain:other'
    build b1 $labels
    check 'empty caches: success' status b1 0
    check 'empty caches: three requests' nreq b1 3
    check 'consumer runs' "$c/b1.outdir/chain/app/app"
    reproduce "$c/ws/foundation/chain" gen.rs -- --edition=2024 --crate-name=chain_gen --crate-type=staticlib \
        "--target=$target" -Copt-level=2 gen.rs -o ../out/libchain_gen.a
    check 'producer output matches an independent build' same "$c/scratch/action/out/libchain_gen.a" \
        "$c/b1.outdir/chain/gen/libchain_gen.a"
    gen_before=$(key b1 executed chain:gen)

    printf '// comment\n' >> "$c/ws/foundation/chain/gen.rs"
    build b2 $labels
    check 'producer changed: success' status b2 0
    check 'producer changed: one request' nreq b2 1
    check 'producer changed: producer executed' verb b2 executed chain:gen
    check 'producer changed: under a new key' test "$(key b2 executed chain:gen)" != "$gen_before"
    check 'producer changed: identical output bytes' same "$c/b1.outdir/chain/gen/libchain_gen.a" \
        "$c/b2.outdir/chain/gen/libchain_gen.a"
    check 'producer changed: consumer reused' verb b2 hit chain:app
    check 'producer changed: independent target reused' verb b2 hit chain:other

    # A hit stores no input; the next miss stores it again before running.
    source=$(input_object "$c/ws/foundation/chain/other.rs")
    check 'input stored by its first execution' test -f "$source"
    rm -f "$source"
    build b2b $labels
    check 'input removed from the store: success' status b2b 0
    check 'input removed from the store: no request' nreq b2b 0
    check 'hit: no input stored' test ! -e "$source"
    printf '// comment\n' >> "$c/ws/foundation/chain/other.rs"
    build b2c $labels
    check 'miss after removal: success' status b2c 0
    check 'miss after removal: only the changed target runs' nreq b2c 1
    check 'miss after removal: executed' verb b2c executed chain:other
    source=$(input_object "$c/ws/foundation/chain/other.rs")
    check 'miss: input stored before running' test -f "$source"

    config "$c/config" "$root/launcher-b"
    build b3 $labels
    check 'runner changed: success' status b3 0
    check 'runner changed: every action requested' nreq b3 3
}

# ---------------------------------------------------------------- criterion 4 and glob resolution
case_nested() {
    start nested nested/base
    mkdir "$c/head"
    cp -R "$c/ws/." "$c/head/"
    cp -R "$here/fixtures/nested/head-overlay/." "$c/head/"
    mv "$c/head/foundation/p/lib/sub/build.sexp.in" "$c/head/foundation/p/lib/sub/build.sexp"
    engine a1 affected --config "$c/config" --base "$c/ws" --head "$c/head"
    check 'affected rejects a nested project' status a1 1
    check 'nested project: diagnostic names the misplaced manifest' \
        grep -qxF 'error graph foundation/p/lib/sub/build.sexp: project sub must be at <layer>/sub' "$c/a1.err"

    engine e1 evaluate --config "$c/config" --workspace "$c/ws" --emit "$c/before.bundle"
    engine p1 plan --config "$c/config" --workspace "$c/ws" --scratch "$c/scratch" --emit-actions "$c/p1.actions" p:lib
    printf 'pub const ADDED: u32 = 2;\n' > "$c/ws/foundation/p/lib/added.rs"
    engine e2 evaluate --config "$c/config" --workspace "$c/ws" --emit "$c/after.bundle"
    engine p2 plan --config "$c/config" --workspace "$c/ws" --scratch "$c/scratch" --emit-actions "$c/p2.actions" p:lib
    check 'glob: same declared pattern after adding a match' same "$c/before.bundle" "$c/after.bundle"
    check 'glob: resolved inputs differ' test "$(key p1 action p:lib)" != "$(key p2 action p:lib)"
    check 'glob: plan succeeds' test -n "$(key p2 action p:lib)"
}

# ---------------------------------------------------------------- tool failure in one process
# ---------------------------------------------------------------- linkable rules
rust_manifest_header() { # PROJECT RULES
    printf '(ns build {:project "%s" :product "%s"}\n' "$1" "$1"
    printf '  (:require [build.core :refer [deftarget]] [build.rust :refer [%s]]))\n' "$2"
}

link_target() { # NAME RULE ROOT LINKS
    printf '(deftarget %s\n  (%s' "$1" "$2"
    printf ' {:edition "2024" :optimize "0" :crate "l_%s" :flags []' "$1"
    printf ' :features [] :cfgs []'
    printf ' :root "%s" :srcs ["%s"] :links [%s]' "$3" "$3" "$4"
    [ "$2" != rust-binary ] || printf ' :output "%s"' "$1"
    [ "$2" != rust-test ] || printf ' :run-srcs []'
    printf '}))\n'
}
link_build() { # DEP_RULE USER_RULE: a package "l" where l:user links l:dep
    mkdir -p "$c/ws/foundation/l"
    {
        rules=$1
        [ "$1" = "$2" ] || rules="$rules $2"
        rust_manifest_header l "$rules"
        link_target dep "$1" dep.rs ''
        link_target user "$2" main.rs dep
    } > "$c/ws/foundation/l/build.sexp"
    printf 'pub fn dep() {}\n' > "$c/ws/foundation/l/dep.rs"
    printf 'fn main() {}\n' > "$c/ws/foundation/l/main.rs"
}
case_links() {
    for pair in rust-binary:rust-binary rust-test:rust-binary rust-staticlib:rust-library \
        rust-staticlib:rust-staticlib; do
        start "links-${pair%%:*}-from-${pair#*:}"
        link_build "${pair%%:*}" "${pair#*:}"
        build b1 l:user
        check "${pair#*:} linking a ${pair%%:*}: build fails" status b1 1
        check "${pair#*:} linking a ${pair%%:*}: graph error" error b1 graph
        check "${pair#*:} linking a ${pair%%:*}: no request" nreq b1 0
    done
    for pair in rust-library:rust-binary rust-staticlib:rust-binary rust-library:rust-staticlib rust-library:rust-library; do
        start "links-${pair%%:*}-from-${pair#*:}"
        link_build "${pair%%:*}" "${pair#*:}"
        build b1 l:user
        check "${pair#*:} linking a ${pair%%:*}: success" status b1 0
    done
}

case_products() {
    start products products
    build product --product kit kit-tool:main
    check 'product builds every target of both members' status product 0
    check 'product: six compiler launches and one test run' nreq product 7
    check 'product: independent compiler launch count' grep -qx 6 "$c/product.launches"
    check 'product: test runs' verb product executed kit-tool:check run
    check 'product: running consumer uses public and same-product exports' "$c/product.outdir/kit-tool/main/kit-tool"
    check 'product: unrelated product not selected' test ! -e "$c/product.outdir/outside"
    check 'product: private member target restored' test -s "$c/product.outdir/kit-lib/secret/libkit_secret.rlib"

    engine e evaluate --config "$c/config" --workspace "$c/ws" --emit "$c/kit.bundle"
    check 'evaluate encodes products and exports' status e 0
    build bundle --declarations "$c/kit.bundle" --product kit
    check 'bundle resolves the same targets and exports' status bundle 0
    check 'bundle product build: no request' nreq bundle 0
    check 'bundle: test result reused' verb bundle hit kit-tool:check run

    engine p1 plan --config "$c/config" --workspace "$c/ws" --scratch "$c/scratch" \
        --emit-actions "$c/p1.actions" --product kit
    check 'plan selects the product' status p1 0
    check 'plan includes otherwise unused member target' verb p1 action kit-lib:alternate
    check 'plan includes the test compile' verb p1 action kit-tool:check
    check 'plan includes the pending test run' line p1 'pending kit-tool:check run'
    check 'plan does not cover the unrelated product' test ! -e "$c/p1.actions/outside"

    build external outside:main
    check 'public export is usable across both a product and a layer' status external 0
    check 'public export consumer runs' "$c/external.outdir/outside/main/outside"
    check 'external consumer reuses the already built producer' nreq external 1

    # A product can move as a unit if every layer edge remains legal.
    mkdir "$c/base" "$c/ws/system"
    cp -R "$c/ws/." "$c/base/"
    mv "$c/ws/foundation/kit-lib" "$c/ws/foundation/kit-tool" "$c/ws/system/"
    build moved --product kit outside:main
    check 'the same logical selectors work after the product moves' status moved 0
    check 'moving the product does not change action keys' nreq moved 0
    check 'external consumer key survives producer directory move' \
        test "$(key external executed outside:main)" = "$(key moved hit outside:main)"
    engine move-affected affected --config "$c/config" --base "$c/base" --head "$c/ws"
    check 'affected accepts the product move' status move-affected 0
    check 'affected finds no target changes in the move' test ! -s "$c/move-affected.out"

    # Each consumer names its new producer directly; the extra export does
    # not change the newly exported target's own build.
    sed -i 's/^(deftarget alternate /(deftarget ^{:export :public} alternate /' "$c/ws/system/kit-lib/build.sexp"
    sed -i 's/kit-lib:core/kit-lib:alternate/' \
        "$c/ws/system/kit-tool/build.sexp" "$c/ws/infrastructure/outside/build.sexp"
    engine export-affected affected --config "$c/config" --base "$c/base" --head "$c/ws"
    engine kit-affected affected --config "$c/config" --base "$c/base" --head "$c/ws" --product kit
    printf 'affected kit-tool:main\naffected outside:main\n' > "$c/expected-all"
    printf 'affected kit-tool:main\n' > "$c/expected-kit"
    check 'affected accepts the newly exported target' status export-affected 0
    check 'only consumers of the changed edge are affected' same "$c/export-affected.out" "$c/expected-all"
    check 'affected can filter to the selected product' status kit-affected 0
    check 'filtered affected omits the consumer outside the product' same "$c/kit-affected.out" "$c/expected-kit"
    rm "$c/ws/infrastructure/outside/build.sexp"
    engine removed affected --config "$c/config" --base "$c/base" --head "$c/ws" --product outside
    check 'affected can select a removed product' status removed 0
    check 'affected reports removed members' line removed 'affected outside:main'

    build unknown --product unknown
    check 'unknown product is a graph error' error unknown graph
    check 'unknown product requests no action' nreq unknown 0

    for problem in unexported private outside-product unknown-project unknown-target unknown-export-target \
        duplicate-project duplicate-export duplicate-target transitive-private transitive-product \
        split-product higher-layer wrong-directory \
        wrong-depth unknown-layer; do
        start "products-$problem" products
        lib=$c/ws/foundation/kit-lib/build.sexp
        consumer=$c/ws/foundation/kit-tool/build.sexp
        outside=$c/ws/infrastructure/outside/build.sexp
        expected_code=graph
        expected_location=
        case "$problem" in
            unexported)
                sed -i 's/^(deftarget \^{:export :public} core /(deftarget core /' "$lib"
                expected='dependency kit-lib:core is not exported' ;;
            private)
                sed -i 's/kit-lib:core/kit-lib:secret/' "$consumer"
                expected='dependency kit-lib:secret is not exported' ;;
            outside-product)
                sed -i 's/kit-lib:core/kit-lib:sibling/' "$outside"
                expected='dependency kit-lib:sibling has product visibility' ;;
            unknown-project)
                sed -i 's/kit-lib:core/missing:core/' "$consumer"
                expected='unknown project missing' ;;
            unknown-target)
                sed -i 's/kit-lib:core/kit-lib:missing/' "$consumer"
                expected='unknown target kit-lib:missing' ;;
            unknown-export-target)
                # Export metadata can only sit on a definition. Mark one that has no target value.
                printf '(def ^{:build/target true :export :public} missing nil)\n' >> "$lib"
                expected_code=evaluation-invalid
                expected_location="$lib:$(wc -l < "$lib"):44"
                expected='missing is marked as a target but its value is not a target value named missing' ;;
            duplicate-project)
                mkdir "$c/ws/system"
                cp -R "$c/ws/foundation/kit-lib" "$c/ws/system/"
                expected='duplicate project kit-lib' ;;
            duplicate-export)
                core_line=$(grep -n '^(deftarget \^{:export :public} core ' "$lib" | cut -d: -f1)
                sed -i 's/^(deftarget \^{:export :public} core /(deftarget ^{:export :public} ^{:export :product} core /' "$lib"
                expected_code=evaluation-syntax
                expected_location="$lib:$core_line:31"
                expected='duplicate metadata key: :export' ;;
            duplicate-target)
                grep '^(deftarget \^{:export :public} core ' "$lib" > "$c/repeated"
                cat "$c/repeated" >> "$lib"
                expected_code=evaluation-analysis
                expected_location="$lib:$(wc -l < "$lib"):31"
                expected='core is already defined in this namespace' ;;
            transitive-private)
                sed -i '/^(deftarget .* core /s/\[\]/["kit-lib:secret"]/' "$lib"
                expected='dependency kit-lib:secret is not exported' ;;
            transitive-product)
                sed -i '/^(deftarget .* core /s/\[\]/["kit-lib:sibling"]/' "$lib"
                expected='outside:main: dependency kit-lib:sibling has product visibility' ;;
            split-product)
                mv "$c/ws/foundation/kit-lib" "$c/ws/infrastructure/"
                expected='product kit spans layers' ;;
            higher-layer)
                mkdir "$c/ws/applications"
                mv "$c/ws/foundation/kit-lib" "$c/ws/foundation/kit-tool" "$c/ws/applications/"
                expected='dependency kit-lib:core is in a higher layer' ;;
            wrong-directory)
                mv "$c/ws/foundation/kit-lib" "$c/ws/foundation/wrong"
                expected='foundation/wrong/build.sexp: project kit-lib must be at <layer>/kit-lib' ;;
            wrong-depth)
                mv "$c/ws/foundation/kit-lib" "$c/ws/"
                expected='kit-lib/build.sexp: project kit-lib must be at <layer>/kit-lib' ;;
            unknown-layer)
                mkdir "$c/ws/packages"
                mv "$c/ws/foundation/kit-lib" "$c/ws/packages/"
                expected='packages/kit-lib/build.sexp: project kit-lib must be at <layer>/kit-lib' ;;
        esac
        build rejected --product kit
        check "$problem: build is refused" status rejected 1
        check "$problem: $expected_code diagnostic" error rejected "$expected_code"
        if [ -n "$expected_location" ]; then
            check "$problem: located diagnostic describes the failed invariant" diagnostic rejected \
                "error $expected_code $expected_location: $expected"
        else
            check "$problem: diagnostic describes the failed invariant" grep -qF "$expected" "$c/rejected.err"
        fi
        check "$problem: no request" nreq rejected 0
    done
}

native_archive_order() {
    start native-link-order native-link-order
    launcher=$c/config.toolchain/launcher
    {
        printf '#!/bin/sh\nfor arg do\n'
        printf '    case "$arg" in -Clink-arg=*) printf "%%s\\n" "$arg";; esac\n'
        printf 'done >> %s\n' "$(shell_quote "$c/archive-argv")"
        sed '1d' "$root/launcher-a"
    } > "$launcher"

    # Request the archives explicitly so build restores and reports them too.
    build linked native:archive peer:archive consumer:app
    check 'two static archives and their consumer build' status linked 0
    check 'three compiler launches' nreq linked 3
    app=$c/linked.outdir/consumer/app/app
    check 'the binary uses symbols from both archives' "$app"
    peer=_outputs/archive_peer/libarchive_peer.a
    native=_outputs/archive_native/libarchive_native.a
    printf '%s\n' "-Clink-arg=$peer" "-Clink-arg=$native" > "$c/expected-argv"
    check 'rustc receives the declared archive order' same "$c/expected-argv" "$c/archive-argv"

    oracle=$c/oracle
    mkdir -p "$oracle/${peer%/*}" "$oracle/${native%/*}"
    cp "$c/ws/system/consumer/main.rs" "$oracle/"
    for producer in native peer; do
        crate=archive_$producer
        name=lib$crate.a
        check "independent $producer archive compiles" reproduce "$c/ws/foundation/$producer" lib.rs -- \
            --edition=2024 "--crate-name=$crate" --crate-type=staticlib "--target=$target" -Copt-level=0 \
            lib.rs -o "../out/$name"
        cp "$c/scratch/action/out/$name" "$oracle/_outputs/$crate/"
        check "$producer archive matches independent rustc bytes" \
            same "$c/linked.outdir/$producer/archive/$name" "$oracle/_outputs/$crate/$name"
    done
    check 'independent binary links with the declared archive order' reproduce "$oracle" main.rs "$peer" "$native" -- \
        --edition=2024 --crate-name=app --crate-type=bin "--target=$target" -Copt-level=0 \
        "-Clink-arg=$peer" "-Clink-arg=$native" main.rs -o ../out/app
    check 'binary matches independent rustc bytes' same "$app" "$c/scratch/action/out/app"

    native_ref=$(ref_of linked native:archive libarchive_native.a)
    peer_ref=$(ref_of linked peer:archive libarchive_peer.a)
    archive_plan before native
    mv "$c/ws/foundation/native" "$c/ws/foundation/z-native"
    sed -i 's/:project "native"/:project "z-native"/' "$c/ws/foundation/z-native/build.sexp"
    sed -i 's/"native:archive"/"z-native:archive"/' "$c/ws/system/consumer/build.sexp"
    archive_plan renamed z-native
    check 'a producer project rename preserves every consumer action byte' \
        same "$c/before.actions/consumer/app/compile.action" "$c/renamed.actions/consumer/app/compile.action"
    check 'the renamed graph has the same consumer key' line renamed \
        "action consumer:app compile $(key linked executed consumer:app)"
    build reused consumer:app
    check 'renamed graph builds successfully' status reused 0
    check 'renamed graph makes no execution requests' nreq reused 0
    check 'consumer hits the original cache entry' verb reused hit consumer:app
}

archive_plan() { # TAG NATIVE_PROJECT
    engine "$1" plan --config "$c/config" --workspace "$c/ws" --scratch "$c/scratch" \
        --emit-actions "$c/$1.actions" --assume-output "peer:archive" libarchive_peer.a 0 "$peer_ref" \
        --assume-output "$2:archive" libarchive_native.a 0 "$native_ref" consumer:app
    check "$1 plan emits a closed consumer action" verb "$1" action consumer:app
}

case_crate_chain() {
    start crate-chain crate-chain
    build chain crate-chain:a crate-chain:b crate-chain:c crate-chain:app crate-chain:test
    check 'engine builds and tests the chain' status chain 0
    check 'exactly six actions requested' nreq chain 6
    result=$c/chain.outdir/crate-chain
    oracle=$c/oracle
    a=_outputs/a
    b=_outputs/b
    d=_outputs/c
    transitive=_outputs/_transitive
    mkdir -p "$oracle/$a" "$oracle/$b" "$oracle/$d" "$oracle/$transitive/a" "$oracle/$transitive/b"
    cp "$c/ws/foundation/crate-chain/"*.rs "$oracle/"

    check 'independent a compiles with explicit features and cfgs' reproduce "$oracle" a.rs -- \
        --edition=2018 --crate-name=a --crate-type=rlib "--target=$target" -Copt-level=0 \
        --cfg 'feature="x"' --cfg 'mode="fixture"' --cfg special a.rs -o ../out/liba.rlib
    cp "$c/scratch/action/out/liba.rlib" "$oracle/$a/"
    cp "$oracle/$a/liba.rlib" "$oracle/$transitive/a/"
    check 'a matches independent rustc bytes' same "$result/a/liba.rlib" "$oracle/$a/liba.rlib"

    check 'independent b compiles against a' reproduce "$oracle" b.rs "$a/liba.rlib" -- \
        --edition=2021 --crate-name=b --crate-type=rlib "--target=$target" -Copt-level=0 \
        --extern "a=$a/liba.rlib" -L "dependency=$a" b.rs -o ../out/libb.rlib
    cp "$c/scratch/action/out/libb.rlib" "$oracle/$b/"
    cp "$oracle/$b/libb.rlib" "$oracle/$transitive/b/"
    check 'b matches independent rustc bytes' same "$result/b/libb.rlib" "$oracle/$b/libb.rlib"

    # Even though a is staged and b is directly available, a must be searchable.
    if reproduce "$oracle" c.rs "$b/libb.rlib" "$transitive/a/liba.rlib" -- \
        --edition=2024 --crate-name=c --crate-type=rlib "--target=$target" -Copt-level=0 \
        --extern "b=$b/libb.rlib" c.rs -o ../out/libc.rlib; then
        fail 'rustc unexpectedly accepted c with no dependency search path'
    else
        check 'rustc needs the transitive a on its search path' \
            grep -q '^error\[E0463\]:.*crate for `a`' "$c/scratch/action/stderr"
    fi
    check 'independent c compiles with a only on the search path' \
        reproduce "$oracle" c.rs "$b/libb.rlib" "$transitive/a/liba.rlib" -- \
        --edition=2024 --crate-name=c --crate-type=rlib "--target=$target" -Copt-level=0 \
        --extern "b=$b/libb.rlib" -L "dependency=$transitive/a" -L "dependency=$b" c.rs -o ../out/libc.rlib
    cp "$c/scratch/action/out/libc.rlib" "$oracle/$d/"
    check 'c matches independent rustc bytes' same "$result/c/libc.rlib" "$oracle/$d/libc.rlib"

    check 'independent app compiles with only c as a direct extern' \
        reproduce "$oracle" app.rs "$d/libc.rlib" "$transitive/a/liba.rlib" "$transitive/b/libb.rlib" -- \
        --edition=2024 --crate-name=app --crate-type=bin "--target=$target" -Copt-level=0 \
        --extern "c=$d/libc.rlib" -L "dependency=$transitive/a" -L "dependency=$transitive/b" \
        -L "dependency=$d" app.rs -o ../out/app
    check 'app matches independent rustc bytes' same "$result/app/app" "$c/scratch/action/out/app"
    "$result/app/app" > "$c/engine-answer"
    "$c/scratch/action/out/app" > "$c/oracle-answer"
    printf '42\n' > "$c/expected-answer"
    check 'app output matches the standalone binary' same "$c/engine-answer" "$c/oracle-answer"
    check 'app prints the expected result' same "$c/engine-answer" "$c/expected-answer"

    check 'independent rustc compiles the tests on c' \
        reproduce_with "$rustc" "$oracle" c.rs "$b/libb.rlib" "$transitive/a/liba.rlib" -- \
        "-Clinker=$c/config.toolchain/link" -Clinker-flavor=gcc \
        --edition=2024 --crate-name=c --test "--target=$target" -Copt-level=0 \
        --extern "b=$b/libb.rlib" -L "dependency=$transitive/a" -L "dependency=$b" c.rs -o ../test
    test_ref=$(test_executable "$(key chain executed crate-chain:test compile)")
    "$store_tool" read "$c/store" "$test_ref" > "$c/read-test"
    check 'stored internal test executable matches independent rustc bytes' same "$c/read-test" "$c/scratch/action/test"
    test_run_oracle oracle-tests "$oracle"
    check 'test exit status matches the independent run' test "$(cat "$c/oracle-tests.run-status")" = 0
    check 'test stdout matches an independent run' same_report "$result/test/stdout" "$c/oracle-tests.stdout"
    check 'test stderr matches an independent run' same "$result/test/stderr" "$c/oracle-tests.stderr"

    a_ref=$(ref_of chain crate-chain:a liba.rlib)
    b_ref=$(ref_of chain crate-chain:b libb.rlib)
    engine partial plan --config "$c/config" --workspace "$c/ws" --scratch "$c/scratch" --emit-actions "$c/partial.actions" \
        --assume-output crate-chain:b libb.rlib 0 "$b_ref" crate-chain:c
    check 'a plan without an assumed transitive output is pending' line partial 'pending crate-chain:c compile'
    engine complete plan --config "$c/config" --workspace "$c/ws" --scratch "$c/scratch" --emit-actions "$c/complete.actions" \
        --assume-output crate-chain:a liba.rlib 0 "$a_ref" \
        --assume-output crate-chain:b libb.rlib 0 "$b_ref" crate-chain:c
    check 'the complete plan matches the executed key' \
        line complete "action crate-chain:c compile $(key chain executed crate-chain:c)"

    # If a is also reached directly, the same producer/output is mounted only once.
    sed -i '/^(deftarget c$/,/^$/s/:links \[b\]/:links [a b]/' "$c/ws/foundation/crate-chain/build.sexp"
    build shared crate-chain:c
    check 'a repeated reference to the same output is allowed' status shared 0
    check 'only c was rebuilt' nreq shared 1
    check 'direct a was mounted' test -s "$c/scratch/action/work/$a/liba.rlib"
    check 'inherited a was not mounted again' test ! -e "$c/scratch/action/work/$transitive/a/liba.rlib"

    start crate-chain-conflict crate-chain
    # Insert the extra definitions before c uses other-b by value.
    manifest=$c/ws/foundation/crate-chain/build.sexp
    {
        sed '/^(deftarget c$/,$d' "$manifest"
        cat "$c/ws/duplicate.sexp"
        printf '\n'
        sed -n '/^(deftarget c$/,$p' "$manifest" |
            sed '/^(deftarget c$/,/^$/s/:links \[b\]/:links [b other-b]/'
    } > "$c/conflict.sexp"
    mv "$c/conflict.sexp" "$manifest"
    build conflict crate-chain:c
    check 'two transitive producers for a are rejected' status conflict 1
    check 'duplicate crate name is a graph error' \
        grep -qxF 'error graph crate-chain:c: duplicate linked crate name a from crate-chain:other-a' "$c/conflict.err"
    check 'duplicate crate name is rejected before any request' nreq conflict 0

    native_archive_order
}

case_test_stages() {
    start test-stages test-stages
    pkg=$c/ws/foundation/staged
    build bad staged:check
    check 'runtime failure rejects the target' status bad 1
    check 'runtime failure requests compile and run' nreq bad 2
    check 'runtime failure leaves the successful compile report' verb bad executed staged:check compile
    check 'runtime failure reports the run action' verb bad failed staged:check run
    check 'runtime failure exports nothing' noout bad
    compile=$(key bad executed staged:check compile)
    test_ref=$(test_executable "$compile")
    "$store_tool" read "$c/store" "$test_ref" > "$c/read-test"
    cp "$c/scratch/action/out/stdout" "$c/bad-run.stdout"
    cp "$c/scratch/action/out/stderr" "$c/bad-run.stderr"
    check 'independent invocation compiles the test harness' \
        reproduce_with "$rustc" "$pkg" test.rs compile-only.txt -- \
        "-Clinker=$c/config.toolchain/link" -Clinker-flavor=gcc \
        --edition=2024 --crate-name=staged --test "--target=$target" -Copt-level=0 test.rs -o ../test
    check 'stored test executable equals the independently compiled bytes' same "$c/read-test" "$c/scratch/action/test"
    test_run_oracle oracle-bad "$pkg" runtime.txt
    check 'engine and oracle report the same nonzero test exit' sh -c '
        status=$(cat "$1"); [ "$status" -gt 0 ] && grep -q "exited with status $status" "$2"
    ' sh "$c/oracle-bad.run-status" "$c/bad.err"
    check 'failed test stdout matches the independent run' same_report "$c/bad-run.stdout" "$c/oracle-bad.stdout"
    check 'failed test stderr matches the independent run' same "$c/bad-run.stderr" "$c/oracle-bad.stderr"

    printf 'ready\n' > "$pkg/runtime.txt"
    build fixed staged:check
    check 'fixing only runtime data succeeds' status fixed 0
    check 'runtime-only change reuses the same compile entry' test "$(key fixed hit staged:check compile)" = "$compile"
    check 'runtime-only change requests just the run' nreq fixed 1
    check 'runtime-only change executes a new run key' sh -c '[ -n "$1" ] && [ "$1" != "$2" ]' sh \
        "$(key fixed executed staged:check run)" "$(key bad failed staged:check run)"
    check 'run has not mounted compile-only files' test ! -e "$c/scratch/action/work/compile-only.txt"
    check 'run captures nonempty stderr' test -s "$c/fixed.outdir/staged/check/stderr"

    printf 'another unused compile input\n' > "$pkg/compile-only.txt"
    build recompiled staged:check
    check 'compile-only change succeeds' status recompiled 0
    check 'compile-only change requests just the compiler' nreq recompiled 1
    compiled_again=$(key recompiled executed staged:check compile)
    check 'compile-only change produces a new compile key' sh -c '[ -n "$1" ] && [ "$1" != "$2" ]' sh \
        "$compiled_again" "$compile"
    check 'both compile keys produced the same executable reference' test "$(test_executable "$compiled_again")" = "$test_ref"
    check 'same executable reference hits the original successful run key' test \
        "$(key recompiled hit staged:check run)" = "$(key fixed executed staged:check run)"
    check 'run-only input was not mounted for compilation' test ! -e "$c/scratch/action/work/runtime.txt"
    check 'run hit restores the original stdout and stderr' diff -r \
        "$c/fixed.outdir/staged/check" "$c/recompiled.outdir/staged/check"

    printf 'this will not compile\n' > "$pkg/test.rs"
    build broken staged:check
    check 'compile failure rejects the target' status broken 1
    check 'compile failure reports the compile action' verb broken failed staged:check compile
    check 'compile failure makes no run request' nreq broken 1
    check 'compile failure exports nothing' noout broken
}

case_failure() {
    start failure failing
    build b1 f:app f:good
    check 'failing tool: build fails' status b1 1
    check 'failing tool: reported' verb b1 failed f:bad
    check 'failing tool: dependent skipped' line b1 'skipped f:app'
    check 'failing tool: next request succeeds in the same process' verb b1 executed f:good
    bad=$(key b1 failed f:bad) good=$(key b1 executed f:good)
    check 'trace: failure then success' test "$(grep '^result ' "$c/traces/b1.trace" | cut -d' ' -f2-3 | tr '\n' ' ')" = "$bad error $good ok "
    check 'failing tool: execution error' error b1 execution

    {
        printf '#!/bin/sh\necho launch >> %s\n' "$launches_word"
        printf 'case " $* " in *" --crate-name=f_bad "*) echo "about to terminate" >&2; kill -TERM "$$";; esac\n'
        printf 'exec %s "$@"\n' "$toolchain"
    } > "$root/launcher-term"
    chmod 755 "$root/launcher-term"
    config "$c/config" "$root/launcher-term"
    build b2 f:app f:good
    check 'signalled tool: build fails' status b2 1
    check 'signalled tool: failure reported' verb b2 failed f:bad
    check 'signalled tool: dependent skipped' line b2 'skipped f:app'
    check 'signalled tool: next request succeeds in the same process' verb b2 executed f:good
    check 'signalled tool: execution error names SIGTERM and its Linux number' \
        grep -qF 'error execution f:bad: terminated by signal SIGTERM (15)\n' "$c/b2.err"
    check 'signalled tool: stderr preserved' grep -qF '\nabout to terminate\n' "$c/b2.err"
}

# ---------------------------------------------------------------- criterion 5
mutating_launcher() { # FILE LINE: append LINE during the first execution
    marker_word=$(shell_quote "$c/mutated")
    printf '#!/bin/sh\necho launch >> %s\nif [ ! -e %s ]; then : > %s; printf "%%s\\n" %s >> %s; fi\nexec %s "$@"\n' \
        "$launches_word" "$marker_word" "$marker_word" "$(shell_quote "$2")" "$(shell_quote "$1")" \
        "$toolchain" > "$c/launcher-mutate"
    chmod 755 "$c/launcher-mutate"
    config "$c/config" "$c/launcher-mutate"
}

case_live() {
    start live producer
    mutating_launcher "$c/ws/foundation/chain/main.rs" '// changed'
    build b1 chain:app chain:other
    check 'change during execution: failure' status b1 1
    check 'change during execution: inputs-changed' error b1 inputs-changed
    check 'change during execution: attempt rejected' verb b1 rejected chain:gen
    check 'change during execution: nothing executed' test -z "$(key b1 executed chain:gen)"
    check 'change during execution: no output' noout b1
    rejected=$(awk '$1 == "rejected" { print $6 }' "$c/b1.out")
    check 'rejected output kept in the store' sh -c '"$1" read "$2" "$3" > /dev/null' sh "$store_tool" "$c/store" "$rejected"
    gen=$(key b1 rejected chain:gen)
    build b2 chain:app chain:other
    check 'retry on stable inputs: success' status b2 0
    check 'retry: rejected attempt was not published' requested b2 "$gen"

    start coverage producer
    build b1 --test-fault watch-loss-after-request=1 chain:app chain:other
    check 'coverage lost: failure' status b1 1
    check 'coverage lost: watch-coverage-lost' error b1 watch-coverage-lost
    check 'coverage lost: attempt rejected' verb b1 rejected chain:gen
    gen=$(key b1 rejected chain:gen)
    build b2 chain:app chain:other
    check 'coverage retry: success' status b2 0
    check 'coverage retry: rejected attempt was not published' requested b2 "$gen"
}

# ---------------------------------------------------------------- scratch reservation and cleanup
scratch_overlap() (
    attempt=$1 option=$2 scratch_path=$3 protected_dir=$4
    workspace=$c/ws store=$c/store index=$c/index out=$c/$attempt.outdir trace=$c/traces/$attempt.trace
    case "$option" in
        workspace) workspace=$protected_dir ;;
        store) store=$protected_dir ;;
        index) index=$protected_dir ;;
        out) out=$protected_dir ;;
        trace) trace=$protected_dir/trace ;;
    esac
    engine "$attempt" build --config "$c/config" --workspace "$workspace" --store "$store" \
        --index "$index" --scratch "$scratch_path" --trace "$trace" --out "$out" chain:other
    [ ! -e "$trace" ] || cp "$trace" "$c/$attempt.actual-trace"
    [ -e "$c/$attempt.actual-trace" ] || : > "$c/$attempt.actual-trace"
)

wait_marker() (
    attempts=0
    until [ -e "$1" ]; do
        [ "$attempts" -lt "$2" ] || exit 1
        attempts=$((attempts + 1))
        sleep .1
    done
)

waiting_launcher() {
    # Stay in the action directory until released. Cancellation exits without
    # touching that directory, even if the engine has died and it is now stale.
    {
        printf '#!/bin/sh\nset -eu\necho launch >> %s\npwd -P > held\n' "$launches_word"
        printf 'echo "$$" > %s\n: > %s\n' "$(shell_quote "$c/launcher.pid")" "$(shell_quote "$c/ready")"
        printf 'n=0\nwhile [ "$n" -lt 600 ]; do\n'
        printf '    if [ -e %s ]; then\n' "$(shell_quote "$c/release")"
        printf '        [ ! -e %s ] || exit 0\n' "$(shell_quote "$c/cancel")"
        printf '        test -s held\n        exec %s "$@"\n    fi\n' "$toolchain"
        printf '    n=$((n + 1))\n    sleep .1\ndone\nexit 90\n'
    } > "$c/launcher"
    chmod 755 "$c/launcher"
    config "$c/waiting.config" "$c/launcher"
}

mmap_build() { # TAG FILE BUILD-ARGUMENTS...
    mmap_tag=$1 mmap_file=$2
    shift 2
    "$root/mmap-write" "$mmap_file" "$c/mapped" "$c/ready" "$c/release" "$c/done" &
    writer=$!
    if ! wait_marker "$c/mapped" 100; then
        kill "$writer" 2>/dev/null || :
        wait "$writer" || :
        fail 'writer did not reach the mapping barrier'
        return 1
    fi
    build "$mmap_tag" "$@"
    if [ ! -e "$c/release" ]; then
        kill "$writer" 2>/dev/null || :
    fi
    : > "$c/done"
    check 'writer kept the shared mapping open during the build' wait "$writer"
}

check_rejected_attempt() { # TAG LABEL KEY
    check 'the old action was requested once' nreq "$1" 1
    check 'build rejected the attempt' status "$1" 1
    check 'provisional result rejected under the old key' test "$(key "$1" rejected "$2")" = "$3"
    check 'nothing restored' noout "$1"
    check 'nothing indexed' no_index_entries
}

case_live_mmap() {
    (cd "$root" && "$rustc" --edition=2024 "--target=$target" "$here/mmap-write.rs" -o mmap-write)
    for edit in driver source module manifest catalog; do
        start "live-mmap-$edit"
        pkg=$c/ws/foundation/p
        mkdir -p "$pkg"
        {
            rust_manifest_header p rust-binary
            link_target app rust-binary main.rs ''
        } > "$pkg/build.sexp"
        printf 'fn main() { println!("O"); }\n' > "$pkg/main.rs"
        waiting_launcher
        cp "$c/waiting.config" "$c/config"
        binary=app
        case "$edit" in
            driver|source)
                # A shell can read the mapped driver even while execve would return ETXTBSY.
                driver=$c/waiting.config.toolchain/driver.sh
                sed -i 's/(file "link")/(file "link") (file "driver.sh")/' "$c/ws/toolchains.sexp"
                printf '#!/bin/sh\nexec /bin/sh %s "$@"\n' "$(shell_quote "$driver")" > "$c/waiting.config.toolchain/link"
                {
                    printf '#!/bin/sh\nprintf "O\\\\n" > %s\n' "$(shell_quote "$c/driver-ran")"
                    printf 'exec %s "$@"\n' "$(shell_quote "$run/rust/driver.sh")"
                } > "$driver"
                case "$edit" in
                    driver) watched_file=$driver; expected_driver=N ;;
                    source) watched_file=$pkg/main.rs; expected_driver=O ;;
                esac
                ;;
            module)
                watched_file=$pkg/modules/options.sexp
                mkdir "$pkg/modules"
                printf '(ns p.options)\n(def output "O")\n' > "$watched_file"
                sed -i -e '/\[build\.rust /s/))$/ [p.options :as options]))/' \
                    -e 's/:output "app"/:output options\/output/' "$pkg/build.sexp"
                binary=O
                ;;
            manifest)
                watched_file=$pkg/build.sexp
                sed -i 's/:output "app"/:output "O"/' "$watched_file"
                binary=O
                ;;
            catalog)
                watched_file=$c/ws/toolchains.sexp
                # A comment changes the bytes read, even when the toolchain identity is equal.
                printf '; O\n' >> "$watched_file"
                ;;
        esac

        engine before plan --config "$c/config" --workspace "$c/ws" --scratch "$c/scratch" \
            --emit-actions "$c/before.actions" p:app
        old_key=$(key before action p:app)
        check "$edit: old key known" test -n "$old_key"
        cp "$watched_file" "$c/original"
        mmap_build b1 "$watched_file" p:app || continue
        check_rejected_attempt b1 p:app "$old_key"
        check "$edit: provisional binary uses the original source and declaration" \
            test "$("$c/scratch/action/out/$binary")" = O
        case "$edit" in
            driver|source)
                check "$edit: action observed the expected live driver" grep -qxF "$expected_driver" "$c/driver-ran"
                check "$edit: reports inputs-changed" error b1 inputs-changed
                ;;
            module|manifest|catalog)
                check "$edit: second measurement names the changed file" diagnostic b1 \
                    "error inputs-changed $watched_file changed after it was read"
                cp "$c/original" "$watched_file"
                build stable p:app
                check "$edit: untouched bytes build successfully" status stable 0
                check "$edit: untouched bytes execute the original key" line stable "executed p:app compile $old_key"
                check "$edit: untouched output is restored" test -x "$c/stable.outdir/p/app/$binary"
                ;;
        esac
    done
    bundle_watch
}

bundle_watch() {
    for edit in replace mmap; do
        start "live-bundle-$edit"
        pkg=$c/ws/foundation/p
        mkdir -p "$pkg"
        {
            rust_manifest_header p rust-binary
            link_target app rust-binary main.rs '' | sed 's/:output "app"/:output "O"/'
        } > "$pkg/build.sexp"
        printf 'fn main() { println!("bundle"); }\n' > "$pkg/main.rs"
        waiting_launcher
        cp "$c/waiting.config" "$c/config"
        engine original evaluate --config "$c/config" --workspace "$c/ws" --emit "$c/original.bundle"
        sed -i 's/:output "O"/:output "N"/' "$pkg/build.sexp"
        engine alternate evaluate --config "$c/config" --workspace "$c/ws" --emit "$c/alternate.bundle"
        check 'original bundle evaluates' status original 0
        check 'alternate bundle evaluates' status alternate 0

        for variant in original alternate; do
            engine "$variant-plan" plan --config "$c/config" --workspace "$c/ws" --scratch "$c/scratch" \
                --declarations "$c/$variant.bundle" --emit-actions "$c/$variant.actions" p:app
            check "$variant bundle plans successfully" status "$variant-plan" 0
        done
        old_key=$(key original-plan action p:app)
        new_key=$(key alternate-plan action p:app)
        check 'both bundles give distinct action keys' \
            sh -c '[ -n "$1" ] && [ -n "$2" ] && [ "$1" != "$2" ]' sh "$old_key" "$new_key"

        bundle=$c/active.bundle
        cp "$c/original.bundle" "$bundle"
        case "$edit" in
            replace)
                cp "$c/alternate.bundle" "$c/replacement"
                build changed --declarations "$bundle" p:app &
                job=$!
                if wait_marker "$c/ready" 100; then
                    mv "$c/replacement" "$bundle"
                else
                    fail 'the compiler did not reach the bundle replacement barrier'
                fi
                : > "$c/release"
                wait "$job"
                check 'replacing the bundle reports inputs-changed' error changed inputs-changed
                ;;
            mmap)
                mmap_build changed "$bundle" --declarations "$bundle" p:app || continue
                check 'second measurement names the changed bundle' diagnostic changed \
                    "error inputs-changed $bundle changed after it was read"
                ;;
        esac
        check 'the changed file is the independently evaluated alternate bundle' same "$c/alternate.bundle" "$bundle"
        check_rejected_attempt changed p:app "$old_key"
        cp "$c/original.bundle" "$bundle"
        build stable --declarations "$bundle" p:app
        check 'untouched bundle builds successfully' status stable 0
        check 'untouched bundle executes the original key' line stable "executed p:app compile $old_key"
        check 'untouched bundle restores its declared output' test -x "$c/stable.outdir/p/app/O"
    done
}

write_path_command() { # TAG COMMAND LABEL
    path_tag=$1 path_command=$2 path_label=$3
    case "$path_command" in
        build) set -- --out "$output_path" ;;
        artifacts) set -- --emit "$output_path" --consumer chain ;;
    esac
    engine "$path_tag" "$path_command" --config "$c/config" --workspace "$workspace_path" --store "$store_path" \
        --index "$index_path" --scratch "$scratch_path" --trace "$trace_path" "$@" "$path_label"
}

write_path_setup() { # TAG
    paths=$c/$1
    mkdir -p "$paths/traces"
    workspace_path=$c/ws
    store_path=$paths/store
    index_path=$paths/index
    scratch_path=$paths/scratch
    trace_path=$paths/traces/build
    output_path=$paths/out
}

refuse_write_paths() { # TAG COMMAND DIAGNOSTIC (after "error usage ")
    # Archive all mutable paths together, without following symlinks. This compares names,
    # types, link targets, modes and contents, including existing traces and cache entries.
    tar --sort=name -cf "$c/$1.before.tar" -C "$paths" .
    printf 'error usage %s\n' "$3" > "$c/$1.expected"
    write_path_command "$1" "$2" chain:other
    check "$1: exit status 2" status "$1" 2
    check "$1: exact usage diagnostic" same "$c/$1.expected" "$c/$1.err"
    check "$1: no action or output report" test ! -s "$c/$1.out"
    tar --sort=name -cf "$c/$1.after.tar" -C "$paths" .
    check "$1: store, index, scratch, output and trace unchanged" same "$c/$1.before.tar" "$c/$1.after.tar"
}

case_write_paths() {
    start write-paths producer
    build seed chain:gen
    check 'seed has a valid store and populated index' status seed 0
    if ! status seed 0; then return; fi

    while read -r command writer protected; do
        for state in absent present; do
            for relation in equal parent child writer-alias protected-alias; do
                # A child of a regular trace file is not a resolvable path.
                [ "$protected:$state:$relation" != trace:present:child ] || continue
                name=$command-$writer-$protected-$state-$relation
                write_path_setup "$name"
                # The trace's containing directory is separate from scratch, even when
                # the trace is the parent or has the same spelling as the protected path.
                mkdir "$paths/protected"
                case "$relation" in
                    parent) real_writer=$paths/protected/parent; peer_path=$real_writer/$protected ;;
                    child)
                        peer_path=$paths/protected/$protected
                        case "$writer:$protected" in
                            trace:index) real_writer=$peer_path/format ;;
                            *) real_writer=$peer_path/child ;;
                        esac ;;
                    *) peer_path=$paths/protected/$protected; real_writer=$peer_path ;;
                esac
                case "$protected:$state" in
                    store:present)
                        mkdir -p "$(dirname "$peer_path")"
                        cp -a "$c/store" "$peer_path" ;;
                    store:absent) : ;;
                    index:present)
                        cp -a "$c/store" "$store_path"
                        mkdir -p "$(dirname "$peer_path")"
                        cp -a "$c/index" "$peer_path" ;;
                    trace:present)
                        "$store_tool" create "$store_path" 1 b3 none
                        mkdir -p "$(dirname "$peer_path")"
                        printf 'existing trace\n' > "$peer_path" ;;
                    *) "$store_tool" create "$store_path" 1 b3 none ;;
                esac

                given_writer=$real_writer given_peer=$peer_path
                case "$state:$relation" in
                    absent:writer-alias|absent:protected-alias)
                        ln -s protected "$paths/alias"
                        alias_path=$paths/alias/$protected ;;
                    present:writer-alias|present:protected-alias)
                        ln -s "$peer_path" "$paths/alias"
                        alias_path=$paths/alias ;;
                esac
                case "$relation" in
                    writer-alias) given_writer=$alias_path ;;
                    protected-alias) given_peer=$alias_path ;;
                esac
                case "$protected" in
                    store) store_path=$given_peer ;;
                    index) index_path=$given_peer ;;
                    trace) trace_path=$given_peer ;;
                esac
                case "$writer" in
                    trace) trace_path=$given_writer ;;
                    *) output_path=$given_writer ;;
                esac
                if [ "$writer:$protected" = emit:trace ] && [ "$real_writer" = "$peer_path" ]; then
                    expected="--emit $given_writer is the file of --trace"
                else
                    expected="--$writer $real_writer overlaps --$protected $peer_path"
                fi
                refuse_write_paths "$name" "$command" "$expected"
            done
        done
    done <<'EOF'
build out trace
build out store
build out index
build trace store
build trace index
artifacts emit trace
artifacts trace store
artifacts trace index
EOF

    # Adjacent rules of the ordered table conflict in these layouts.
    for order in emit-equal out-trace out-store out-index trace-store trace-index; do
        write_path_setup "order-$order"
        command=build
        case "$order" in
            emit-equal)
                command=artifacts
                trace_path=$store_path/trace
                ln -s . "$paths/alias"
                output_path=$paths/alias/store/trace
                expected="--emit $output_path is the file of --trace" ;;
            out-trace)
                output_path=$store_path
                trace_path=$store_path/trace
                expected="--out $output_path overlaps --trace $trace_path" ;;
            out-store)
                output_path=$paths/protected
                store_path=$output_path/store
                index_path=$output_path/index
                expected="--out $output_path overlaps --store $store_path" ;;
            out-index)
                output_path=$index_path
                trace_path=$store_path/trace
                expected="--out $output_path overlaps --index $index_path" ;;
            trace-store)
                trace_path=$paths/protected
                store_path=$trace_path/store
                index_path=$trace_path/index
                expected="--trace $trace_path overlaps --store $store_path" ;;
            trace-index)
                workspace_path=$paths/ws
                cp -R "$c/ws" "$workspace_path"
                index_path=$workspace_path/index
                trace_path=$index_path/format
                expected="--trace $trace_path overlaps --index $index_path" ;;
        esac
        refuse_write_paths "order-$order" "$command" "$expected"
    done

    for writer in out trace; do
        write_path_setup "dangling-$writer"
        "$store_tool" create "$store_path" 1 b3 none
        ln -s missing "$paths/dangling"
        case "$writer" in
            out) output_path=$paths/dangling ;;
            trace) trace_path=$paths/dangling ;;
        esac
        refuse_write_paths "dangling-$writer" build "$paths/dangling: No such file or directory"
    done

    write_path_setup beside
    "$store_tool" create "$store_path" 1 b3 none
    output_path=$paths/index-out
    write_path_command beside-build build chain:other
    check 'beside the index: build succeeds' status beside-build 0
    check 'beside the index: build restores its output' test -s "$output_path/chain/other/libchain_other.a"
    check 'beside the index: build writes its trace' test -s "$trace_path"
    output_path=$paths/index-report
    trace_path=$paths/traces/artifacts
    write_path_command beside-artifacts artifacts chain:gen
    check 'beside the index: artifacts succeeds' status beside-artifacts 0
    check 'beside the index: artifacts writes its report' test -s "$output_path"
    check 'beside the index: artifacts writes its trace' test -s "$trace_path"
}

listing_setup() {
    mkdir -p "$trial/scratch/action/stale" "$trial/traces"
    printf 'stale root file\n' > "$trial/scratch/action/sentinel"
    printf 'stale nested file\n' > "$trial/scratch/action/stale/sentinel"
    "$store_tool" create "$trial/store" 1 b3 none
}

listing_build() { # TAG OUTPUT_NAME [STRACE ARGS...]
    listing_tag=$1 listing_output=$2; shift 2
    record_command "$listing_tag" env -i LC_ALL=C "$@" "$engine" build \
        --config "$c/config" --workspace "$c/ws" --store "$trial/store" --index "$trial/index" \
        --scratch "$trial/scratch" --trace "$trial/traces/$listing_output" --out "$trial/$listing_output" chain:other
}

case_directory_listing_errors() {
    case=directory-listing-errors
    if [ "$skip_directory_listing_errors" = yes ]; then
        echo "SKIP $case: --skip-directory-listing-errors was specified"
        return
    fi
    if ! tracer=$(command -v strace); then
        fail 'strace is required on PATH; use --skip-directory-listing-errors to skip explicitly'
        return
    fi
    start_without_store directory-listing-errors producer
    # One action, with an observable glob input. The fixture launcher copies its inputs to
    # the declared output without listing directories, so strace's per-process injection
    # counter addresses exactly one getdents64 per trial even with -f.
    package=$c/ws/foundation/chain
    mkdir "$package/extra"
    printf 'glob input\n' > "$package/extra/value.txt"
    sed -i 's/:refer \[deftarget\]/:refer [deftarget glob]/;
            s/:srcs \["other.rs"\]/:srcs ["other.rs" (glob "extra\/**")]/' "$package/build.sexp"
    launcher=$c/config.toolchain/launcher
    {
        printf '#!/bin/sh\nset -eu\necho launch >> %s\n' "$launches_word"
        printf 'cat other.rs > ../out/libchain_other.a\n'
        printf 'if [ -f extra/value.txt ]; then cat extra/value.txt >> ../out/libchain_other.a; fi\n'
    } > "$launcher"
    cat "$package/other.rs" "$package/extra/value.txt" > "$c/expected-output"
    output_file=chain/other/libchain_other.a

    trial=$c/trial
    listing_setup
    listing_build clean out "$tracer" -f -qq -y -s 4096 \
        -e trace=getdents64,inotify_add_watch -o "$c/clean.getdents"
    check 'normal traced build succeeds' status clean 0
    if ! status clean 0; then return; fi
    check 'normal traced build restores the complete fixture output' same "$c/expected-output" "$trial/out/$output_file"
    mv "$trial" "$c/clean"

    # A listing directly after adding that directory's watch is part of watch setup;
    # a later workspace listing is discovery. Include the call returning zero in each.
    sed -nE '
        s/^([0-9]+)[[:blank:]]+inotify_add_watch\([^,]+, "(.*)", .* = [0-9]+$/\1 watch \2/p
        s/^([0-9]+)[[:blank:]]+getdents64\([0-9]+<(.+)>,.* = ([0-9]+)$/\1 \3 \2/p
    ' "$c/clean.getdents" | awk '{
        pid = $1
        event = $2
        sub(/^[^ ]+ [^ ]+ /, "")
        if (event == "watch") {
            watched = $0
        } else {
            print pid, ($0 == watched ? "watch-coverage-lost" : "graph"), $0
            if (event == "0" || $0 != watched) watched = ""
        }
    }' > "$c/listings"
    calls=$(grep -c 'getdents64(' "$c/clean.getdents" || true)
    if [ "$calls" -eq 0 ] || [ "$calls" -ne "$(wc -l < "$c/listings")" ] ||
        [ "$(cut -d ' ' -f1 "$c/listings" | sort -u | wc -l)" -ne 1 ]; then
        fail 'expected a nonempty getdents64 trace with all directory paths in one process'
        return
    fi
    echo "$case: injecting EIO at each of $calls getdents64 calls"
    n=0
    while IFS=' ' read -r pid code directory; do
        n=$((n + 1))
        name=eio-$n
        listing_setup
        before=$(wc -l < "$launches")
        listing_build "$name" out "$tracer" -f -qq -y -e trace=getdents64 \
            -e "inject=getdents64:error=EIO:when=$n" -o "$c/$name.getdents"
        # A nonzero exit alone could come from strace or from an unrelated failure.
        check "$name: EIO injected into $directory" test \
            "$(sed -nE 's/^[0-9]+[[:blank:]]+getdents64\([0-9]+<(.+)>,.* = -1 EIO .* \(INJECTED\)$/\1/p' "$c/$name.getdents")" \
            = "$directory"
        check "$name: exit status 1" status "$name" 1
        case "$directory" in
            "$trial/scratch/action"|"$trial/scratch/action/"*)
                expected="error execution chain:other: read directory $directory: Input/output error" ;;
            *) expected="error $code $directory: Input/output error" ;;
        esac
        printf '%s\n' "$expected" > "$c/$name.expected"
        check "$name: exact directory diagnostic" same "$c/$name.expected" "$c/$name.err"
        if grep -Eq '^(executed|hit|output) ' "$c/$name.out" ||
            { [ -f "$trial/traces/out" ] && grep -Eq '^result .* ok$' "$trial/traces/out"; }; then
            fail "$name: no successful action or output is reported"
        else
            pass "$name: no successful action or output is reported"
        fi
        check "$name: launcher was not invoked" test "$(wc -l < "$launches")" = "$before"
        case "$directory" in
            "$trial/scratch/action"|"$trial/scratch/action/"*)
                check "$name: failed directory listing did not remove its sentinel" test -s "$directory/sentinel" ;;
        esac

        listing_build "$name-retry" retry
        check "$name: retry succeeds with the same store and index" status "$name-retry" 0
        check "$name: retry executes the same action as the clean build" \
            line "$name-retry" "executed chain:other compile $(key clean executed chain:other)"
        check "$name: retry restores the same outputs as the clean build" \
            diff -r --no-dereference "$c/clean/out" "$trial/retry"
        mv "$trial" "$c/$name"
    done < "$c/listings"
}

case_scratch() {
    start scratch-overlap producer
    protected=$c/arena/action
    mkdir -p "$protected/inside/action" "$protected/action"
    printf 'sentinel\n' > "$c/expected"
    cp "$c/expected" "$protected/sentinel"
    cp "$c/expected" "$protected/action/sentinel"
    cp "$c/expected" "$protected/inside/action/sentinel"
    ln -s "$c/arena" "$c/alias"
    for option in workspace store index out trace; do
        for relation in equal parent inside alias; do
            case "$relation" in
                equal) scratch_path=$protected ;;
                parent) scratch_path=$c/arena ;;
                inside) scratch_path=$protected/inside ;;
                alias) scratch_path=$c/alias/action/inside ;;
            esac
            tag=$option-$relation
            scratch_overlap "$tag" "$option" "$scratch_path" "$protected"
            check "$tag: exit status 2" status "$tag" 2
            check "$tag: usage reports overlap with --$option" \
                grep -q "^error usage --scratch .* overlaps --$option " "$c/$tag.err"
            check "$tag: no request" test ! -s "$c/$tag.actual-trace"
            check "$tag: protected sentinel survives" same "$protected/sentinel" "$c/expected"
            if [ "$relation" = equal ] || [ "$relation" = inside ] || [ "$relation" = alias ]; then
                check "$tag: action sentinel survives" same "$scratch_path/action/sentinel" "$c/expected"
            fi
        done
    done
    # A missing leaf must still be checked after resolving its symlinked ancestor.
    scratch_overlap absent out "$c/arena" "$c/alias/action/new-out"
    check 'prospective output: exit status 2' status absent 2
    check 'prospective output: overlap names its effective path' \
        grep -qxF "error usage --scratch $c/arena overlaps --out $protected/new-out" "$c/absent.err"
    check 'prospective output: no request' test ! -s "$c/absent.actual-trace"
    check 'prospective output: protected sentinel survives' same "$protected/sentinel" "$c/expected"
    cp "$c/expected" "$protected/trace"
    scratch_overlap trace-file trace "$protected/trace" "$protected"
    check 'trace file as scratch: exit status 2' status trace-file 2
    check 'trace file as scratch: usage names the overlap' \
        grep -qxF "error usage --scratch $protected/trace overlaps --trace $protected/trace" "$c/trace-file.err"
    check 'trace file as scratch: trace unchanged' same "$c/trace-file.actual-trace" "$c/expected"

    start scratch-recheck producer
    # The first launcher retargets the previously absent output into its own action tree.
    # The second request must not remove that tree based on the initial path check.
    printf '#!/bin/sh\nset -eu\necho launch >> %s\n%s "$@"\nln -s %s %s\n' \
        "$launches_word" "$toolchain" "$(shell_quote "$c/scratch/action/out")" \
        "$(shell_quote "$c/retargeted.outdir")" > "$c/launcher"
    chmod 755 "$c/launcher"
    config "$c/config" "$c/launcher"
    before=$(wc -l < "$launches")
    engine retargeted build --config "$c/config" --workspace "$c/ws" --store "$c/store" \
        --index "$c/index" --scratch "$c/scratch" --trace "$c/traces/retargeted.trace" \
        --out "$c/retargeted.outdir" chain:gen chain:other
    check 'retargeted output: first action succeeds' verb retargeted executed chain:gen
    check 'retargeted output: second action fails' verb retargeted failed chain:other
    check 'retargeted output: reports the new effective overlap' \
        grep -q '^error execution chain:other: --scratch .* overlaps --out ' "$c/retargeted.err"
    check 'retargeted output: launcher ran only once' test "$(wc -l < "$launches")" = "$((before + 1))"
    check 'retargeted output: first action tree survives' test -s "$c/retargeted.outdir/libchain_gen.a"

    start scratch-concurrent producer
    build warm chain:gen
    check 'warm-up builds the target to be reused' status warm 0
    waiting_launcher
    before=$(wc -l < "$launches")
    shared=$c/traces/shared.trace
    "$engine" build --config "$c/waiting.config" --workspace "$c/ws" --store "$c/store" \
        --index "$c/owner.index" --scratch "$c/scratch" --trace "$shared" --out "$c/owner.outdir" \
        chain:other > "$c/owner.out" 2> "$c/owner.err" < /dev/null &
    owner=$!
    check 'first launcher is running at the reserved path' wait_marker "$c/ready" 100
    check 'first action records the stable working directory' \
        grep -qxF "$c/scratch/action/work" "$c/scratch/action/work/held"
    ln -s "$c" "$c/alias"
    # The contender's new input is published only on a miss, just before requesting execution.
    input=$(input_object "$c/ws/foundation/chain/main.rs")
    check 'not-yet-built target starts with an absent input object' test ! -e "$input"
    timeout 90 "$engine" build --config "$c/config" --workspace "$c/ws" --store "$c/store" \
        --index "$c/index" --scratch "$c/alias/scratch" --trace "$shared" --out "$c/contender.outdir" \
        chain:app > "$c/contender.out" 2> "$c/contender.err" < /dev/null &
    contender=$!
    check 'contender publishes its input while the first action waits' wait_marker "$input" 100

    hit_status=0
    timeout 10 "$engine" build --config "$c/config" --workspace "$c/ws" --store "$c/store" \
        --index "$c/index" --scratch "$c/scratch" --trace "$c/traces/hit.trace" --out "$c/hit.outdir" \
        chain:gen > "$c/hit.out" 2> "$c/hit.err" < /dev/null || hit_status=$?
    echo "$hit_status" > "$c/hit.status"
    [ -e "$c/traces/hit.trace" ] || : > "$c/traces/hit.trace"
    check 'cache-hit build finishes before releasing the first action' status hit 0
    check 'cache-hit build reports a hit' verb hit hit chain:gen
    check 'cache-hit build did not request execution' nreq hit 0
    check 'cache-hit build restored the seeded output' same "$c/hit.outdir/chain/gen/libchain_gen.a" \
        "$c/warm.outdir/chain/gen/libchain_gen.a"
    check 'contender is still waiting' kill -0 "$contender"
    check 'only the first request is traced while the first action is blocked' \
        test "$(wc -l < "$shared")" -eq 1
    check 'only the first launcher ran while it held scratch' test "$(wc -l < "$launches")" -eq "$((before + 1))"
    check 'first action working directory is still intact' test -s "$c/scratch/action/work/held"

    : > "$c/release"
    owner_status=0
    wait "$owner" || owner_status=$?
    echo "$owner_status" > "$c/owner.status"
    contender_status=0
    wait "$contender" || contender_status=$?
    echo "$contender_status" > "$c/contender.status"
    check 'first build succeeds' status owner 0
    check 'contender succeeds' status contender 0
    printf 'request %s staticlib\nresult %s ok\nrequest %s bin\nresult %s ok\n' \
        "$(key owner executed chain:other)" "$(key owner executed chain:other)" \
        "$(key contender executed chain:app)" "$(key contender executed chain:app)" > "$c/ordered-trace"
    check 'shared trace orders the first result before the next request' same "$shared" "$c/ordered-trace"
    check 'both launchers ran exactly once' test "$(wc -l < "$launches")" -eq "$((before + 2))"
    check 'contender output is intact and runs' "$c/contender.outdir/chain/app/app"
    check 'first output reproduced independently' \
        reproduce "$c/ws/foundation/chain" other.rs -- --edition=2024 --crate-name=chain_other --crate-type=staticlib \
        "--target=$target" -Copt-level=0 other.rs -o ../out/libchain_other.a
    check 'first build restores the independently reproduced output' same "$c/owner.outdir/chain/other/libchain_other.a" \
        "$c/scratch/action/out/libchain_other.a"

    start scratch-recovery producer
    waiting_launcher
    "$engine" build --config "$c/waiting.config" --workspace "$c/ws" --store "$c/store" \
        --index "$c/index" --scratch "$c/scratch" --trace "$c/traces/killed.trace" --out "$c/killed.outdir" \
        chain:other > "$c/killed.out" 2> "$c/killed.err" < /dev/null &
    interrupted=$!
    check 'interrupted build is blocked inside its action' wait_marker "$c/ready" 100
    printf 'protected\n' > "$c/store/sentinel"
    ln -s "$c/store" "$c/scratch/action/work/link"
    check 'kill the engine while it holds the scratch lock' kill -KILL "$interrupted"
    killed_status=0
    wait "$interrupted" || killed_status=$?
    echo "$killed_status" > "$c/killed.status"
    check 'interrupted build was killed after its request' status killed 137
    check 'interrupted action has a request and no result' test "$(wc -l < "$c/traces/killed.trace")" -eq 1
    check 'the killed build left its action tree behind' test -s "$c/scratch/action/work/held"
    : > "$c/cancel"
    # Leave the old launcher waiting harmlessly. It must not inherit the lock.
    recovered_status=0
    timeout 15 "$engine" build --config "$c/config" --workspace "$c/ws" --store "$c/store" \
        --index "$c/index" --scratch "$c/scratch" --trace "$c/traces/recovered.trace" --out "$c/recovered.outdir" \
        chain:other > "$c/recovered.out" 2> "$c/recovered.err" < /dev/null || recovered_status=$?
    echo "$recovered_status" > "$c/recovered.status"
    check 'recovery succeeds without waiting for the old launcher to exit' status recovered 0
    check 'the old launcher is still alive after recovery' kill -0 "$(cat "$c/launcher.pid")"
    : > "$c/release"
    check 'recovery: next build ran one action' nreq recovered 1
    check 'recovery: stale action data removed' test ! -e "$c/scratch/action/work/held"
    check 'recovery: stale child symlink removed' test ! -L "$c/scratch/action/work/link"
    check 'recovery: child symlink was not followed' grep -qxF protected "$c/store/sentinel"
    check 'recovery: output restored from the fresh action' same \
        "$c/recovered.outdir/chain/other/libchain_other.a" "$c/scratch/action/out/libchain_other.a"
    build recovered-hit chain:other
    check 'cache hit: build succeeds without executing' status recovered-hit 0
    check 'cache hit: no request' nreq recovered-hit 0
    check 'cache hit: previous action tree is untouched' test -s "$c/scratch/action/out/libchain_other.a"
    check 'cache hit: output still restored' same "$c/recovered-hit.outdir/chain/other/libchain_other.a" \
        "$c/recovered.outdir/chain/other/libchain_other.a"

    start scratch-symlink producer
    printf 'protected\n' > "$c/store/sentinel"
    ln -s "$c/store" "$c/scratch/action"
    before=$(wc -l < "$launches")
    engine planted build --config "$c/config" --workspace "$c/ws" --store "$c/store" \
        --index "$c/index" --scratch "$c/scratch" --trace "$c/traces/planted.trace" \
        --out "$c/planted.outdir" chain:other
    check 'symlink action: fails with status 1' status planted 1
    check 'symlink action: execution error names the action directory' \
        grep -qxF "error execution chain:other: $c/scratch/action must be a real directory owned by the build user" "$c/planted.err"
    check 'symlink action: one refused request' nreq planted 1
    check 'symlink action: trace records the execution error' grep -q '^result .* error execution$' "$c/traces/planted.trace"
    check 'symlink action: launcher did not run' test "$(wc -l < "$launches")" -eq "$before"
    check 'symlink action: no output' noout planted
    check 'symlink action: link left untouched' test -L "$c/scratch/action"
    check 'symlink action: protected sentinel survives' grep -qxF protected "$c/store/sentinel"
}

# ---------------------------------------------------------------- index publication
case_blocked_report() {
    for phase in before report; do
        start "blocked-report-$phase" producer
        waiting_launcher
        engine plan plan --config "$c/waiting.config" --workspace "$c/ws" --scratch "$c/scratch" \
            --emit-actions "$c/plan.actions" chain:other
        planned=$(key plan action chain:other)
        check 'plan supplies the old action key' test -n "$planned"
        check 'edit while stdout is full, then drain' perl "$here/block-report.pl" "$phase" "$c" "$planned" \
            "$engine" build --config "$c/waiting.config" --workspace "$c/ws" --store "$c/store" \
            --index "$c/index" --scratch "$c/scratch" --trace "$c/traces/b1.trace" --out "$c/b1.outdir" chain:other
        check 'build detects the edit' status b1 1
        check 'build reports inputs-changed' error b1 inputs-changed
        check 'the old action ran' requested b1 "$planned"
        check 'nothing restored' noout b1
        entry=$c/index/entries/$(echo "$planned" | cut -c1-2)/$planned
        if [ "$phase" = before ]; then
            check 'entry absent when edited during action' grep -qxF absent "$c/before-edit"
            check 'pre-commit change: action rejected' verb b1 rejected chain:other
            check 'pre-commit change: no entry installed after draining' test ! -e "$entry"
            check 'rejected staging file removed' test -z "$(ls -A "$c/index/tmp")"
        else
            # With the old ordering the edit was pre-commit even though the
            # engine was reporting executed, and the entry appeared on drain.
            check 'entry already committed when writing executed blocks' grep -qxF committed "$c/before-edit"
            if grep -qxF committed "$c/before-edit"; then
                check 'post-commit change: executed report survives' verb b1 executed chain:other
                check 'post-commit change: validated entry remains' test -f "$entry"
            else
                check 'pre-commit change: no entry installed on drain' test ! -e "$entry"
            fi
        fi
    done
}

case_index_size() {
    start index-size producer
    build seed chain:other
    check 'seed build succeeds' status seed 0
    k=$(key seed executed chain:other)
    entry=$c/index/entries/$(echo "$k" | cut -c1-2)/$k
    cp "$entry" "$c/valid"

    truncate -s 268435456 "$entry"
    (
        # Allow OCaml 5's minor heap reservation (256 MiB), but not a
        # further 256 MiB allocation to read the entire entry.
        ulimit -v 393216
        engine large build --config "$c/config" --workspace "$c/ws" --store "$c/store" \
            --index "$c/index" --scratch "$c/scratch" --trace "$c/traces/large.trace" \
            --out "$c/large.outdir" chain:other
    )
    check 'sparse oversized entry under a 384 MiB limit: build fails' status large 1
    check 'sparse oversized entry: index-corrupt names the file' \
        grep -qF "error index-corrupt $entry:" "$c/large.err"
    check 'sparse oversized entry: no request' test ! -s "$c/traces/large.trace"

    rm "$entry"
    ln -s "$c/valid" "$entry"
    build symlink chain:other
    check 'entry symlink to valid bytes is refused' status symlink 1
    check 'entry symlink: index-corrupt names the file' grep -qF "error index-corrupt $entry:" "$c/symlink.err"
    check 'entry symlink: no request' nreq symlink 0
}

case_crash() {
    for step in written synced renamed; do
        start "crash-$step" producer
        engine b1 build --config "$c/config" --workspace "$c/ws" --store "$c/store" \
            --index "$c/index" --scratch "$c/scratch" --trace "$c/traces/b1.trace" --out "$c/b1.outdir" \
            --test-fault "index-kill=$step:1" chain:other
        check "killed after $step" test "$(cat "$c/b1.status")" -gt 128
        check "after $step: the action ran" nreq b1 1
        check "after $step: no report before syncing directories" test ! -s "$c/b1.out"
        build b2 chain:other
        check "after $step: success" status b2 0
        reproduce "$c/ws/foundation/chain" other.rs -- --edition=2024 --crate-name=chain_other \
            --crate-type=staticlib "--target=$target" -Copt-level=2 other.rs -o ../out/libchain_other.a
        check "after $step: output matches an independent build" same \
            "$c/b2.outdir/chain/other/libchain_other.a" "$c/scratch/action/out/libchain_other.a"
        if [ "$step" = renamed ]; then
            check "after $step: published entry reused" verb b2 hit chain:other
        else
            check "after $step: unpublished entry is a miss" verb b2 executed chain:other
        fi
    done
}

# ---------------------------------------------------------------- evaluation limits and language
bad_build() { # BODY: a package "bad" declaring one target, then BODY
    mkdir -p "$c/ws/foundation/bad"
    {
        cat <<'EOF'
(ns build {:project "bad" :product "bad"}
  (:require [build.core :refer [deftarget glob]] [build.rust :refer [rust-staticlib]]))
(deftarget x
  (rust-staticlib {:edition "2024" :optimize "0" :crate "bad_x"
                  :flags [] :features [] :cfgs [] :root "x.rs" :srcs ["x.rs"] :links []}))
EOF
        printf '%s\n' "$1"
    } > "$c/ws/foundation/bad/build.sexp"
    printf 'pub fn x() {}\n' > "$c/ws/foundation/bad/x.rs"
}
evaluation_fails() { # TAG CODE
    build "$1" bad:x
    check "$2: build fails" status "$1" 1
    check "$2: error code" error "$1" "$2"
    check "$2: no request" nreq "$1" 0
    engine "$1-eval" evaluate --config "$c/config" --workspace "$c/ws" --emit "$c/$1.bundle"
    check "$2: evaluate fails" status "$1-eval" 1
    check "$2: evaluate error code" error "$1-eval" "$2"
    check "$2: no declarations emitted" test ! -e "$c/$1.bundle"
}
case_limits() {
    start limits
    bad_build ''
    config "$c/config" "$root/launcher-a" omit-time
    evaluation_fails no-time evaluation-limit-missing
    check 'missing configuration limit has no build file position' \
        diagnostic no-time 'error evaluation-limit-missing configuration requires every evaluation limit'
    config "$c/config" "$root/launcher-a" omit-memory
    evaluation_fails no-memory evaluation-limit-missing

    start limit-time
    bad_build '(loop* [n 0] (recur (+ n 1)))'
    config "$c/config" "$root/launcher-a" none 1000 1073741824
    evaluation_fails time evaluation-time-limit
    check 'time limit names the build file without a position' \
        grep -qxF "error evaluation-time-limit $c/ws/foundation/bad/build.sexp: evaluation exceeded its time limit" "$c/time.err"

    start limit-memory
    bad_build '(loop* [text "x"] (recur (str text text)))'
    config "$c/config" "$root/launcher-a" none 600000 134217728
    evaluation_fails memory evaluation-memory-limit

    start limit-source
    bad_build ''
    engine small evaluate --config "$c/config" --workspace "$c/ws" --emit "$c/small.bundle"
    check 'original manifest evaluates' status small 0
    {
        printf ';'
        dd if=/dev/zero bs=1048576 count=3 2>/dev/null | tr '\000' x
        printf '\n'
    } >> "$c/ws/foundation/bad/build.sexp"
    config "$c/config" "$root/launcher-a" none 60000 1048576
    evaluation_fails oversized evaluation-memory-limit

    config "$c/config" "$root/launcher-a" none 60000 67108864
    engine large evaluate --config "$c/config" --workspace "$c/ws" --emit "$c/large.bundle"
    check 'same manifest evaluates with a larger memory limit' status large 0
    check 'large comment does not change the bundle' same "$c/small.bundle" "$c/large.bundle"
}
case_language() {
    for form in '(require system)' '(open-input-file "x.rs")' '(current-seconds)' \
        '(eval (quote (+ 1 2)))'; do
        start "prohibited-$(echo "$form" | tr -cd 'a-z-' | cut -c1-24)"
        bad_build "$form"
        symbol=${form#\(}
        symbol=${symbol%%[ \)]*}
        case "$symbol" in
            require|eval) message="$symbol is not supported: code is loaded only by the ns form" ;;
            *) message="unresolved symbol: $symbol" ;;
        esac
        evaluation_fails b evaluation-analysis
        for attempt in b b-eval; do
            check "$attempt locates the unavailable $symbol" diagnostic "$attempt" \
                "error evaluation-analysis $c/ws/foundation/bad/build.sexp:6:2: $message"
        done
    done
    for form in '(count (glob "*.rs"))' '(map (fn [p] p) (glob "*.rs"))'; do
        start "glob-iteration-$(echo "$form" | cut -c2-4)"
        bad_build "$form"
        evaluation_fails b evaluation-runtime
    done
    start reader-extension
    bad_build '#reader base (+ 1 2)'
    evaluation_fails b evaluation-syntax
    for attempt in b b-eval; do
        check "$attempt syntax diagnostic names the path, line and column" \
            diagnostic "$attempt" "error evaluation-syntax $c/ws/foundation/bad/build.sexp:6:1: tagged literals are not supported: #reader"
    done
    start invalid-first-form
    bad_build ''
    sed -i '1,2c(ns other {:project "bad" :product "bad"})' "$c/ws/foundation/bad/build.sexp"
    evaluation_fails b evaluation-invalid
    for attempt in b b-eval; do
        check "$attempt locates the wrong first form" diagnostic "$attempt" \
            "error evaluation-invalid $c/ws/foundation/bad/build.sexp:1:1: a build file starts with (ns build {:project \"NAME\" :product \"NAME\"} ...)"
    done
    start missing-field
    bad_build ''
    sed -i 's/ :crate "bad_x"//' "$c/ws/foundation/bad/build.sexp"
    evaluation_fails b evaluation-invalid
    for attempt in b b-eval; do
        check "$attempt locates the missing field" diagnostic "$attempt" \
            "error evaluation-invalid $c/ws/foundation/bad/build.sexp:4:3: rust-staticlib: missing field :crate"
    done
}

case_exports() {
    start exports store
    header=$(store_dir)/include/hlab-cas.h
    manifest=$(store_dir)/build.sexp
    header_label=content-addressed-store:header
    archive_label=content-addressed-store:archive
    mv "$c/ws/toolchains.sexp" "$c/catalog"
    mv "$c/config" "$c/config-with-rust"
    sed '/^toolchain-root /d' "$c/config-with-rust" > "$c/config"
    engine header-plan plan --config "$c/config" --workspace "$c/ws" --scratch "$c/scratch" \
        --emit-actions "$c/header.actions" "$header_label"
    check 'header plan needs neither catalog nor toolchain root' status header-plan 0
    check 'header plan emits no actions' test -z "$(find "$c/header.actions" -mindepth 1 -print)"
    check 'planning does not publish the header' test ! -e "$(input_object "$header")"
    build original "$header_label"
    check 'header builds without any toolchain' status original 0
    check 'header builds without actions' nreq original 0
    check 'header is restored byte-identically as data' same \
        "$header" "$c/original.outdir/content-addressed-store/header/hlab-cas.h"
    check 'header export is published under its blob reference' test -f "$(input_object "$header")"
    old_header=$(ref_of original "$header_label" hlab-cas.h)
    check 'reported reference matches an independent hash' test "$old_header" = \
        "blob,$(wc -c < "$header"),$("$store_tool" hash-blob < "$header")"
    # A store that cannot accept new files proves the warm restoration publishes nothing.
    chmod -R a-w "$c/store/objects" "$c/store/tmp"
    build readonly-store "$header_label"
    chmod -R u+w "$c/store/objects" "$c/store/tmp"
    check 'warm header restoration does not republish the export' status readonly-store 0
    check 'warm header restoration is byte-identical' same \
        "$header" "$c/readonly-store.outdir/content-addressed-store/header/hlab-cas.h"

    mv "$c/catalog" "$c/ws/toolchains.sexp"
    mv "$c/config-with-rust" "$c/config"
    engine archive-before plan --config "$c/config" --workspace "$c/ws" --scratch "$c/scratch" \
        --emit-actions "$c/archive-before.actions" "$archive_label"
    check 'archive plan succeeds before the header edit' status archive-before 0
    # Change one byte, without changing its size.
    sed -i 's/^#define HLAB_CAS_ABI_VERSION 5u$/#define HLAB_CAS_ABI_VERSION 6u/' "$header"
    build edited "$header_label"
    check 'edited header is restored without any request' status edited 0
    check 'edited header makes no execution request' nreq edited 0
    check 'edited header is restored byte-identically' same \
        "$header" "$c/edited.outdir/content-addressed-store/header/hlab-cas.h"
    new_header=$(ref_of edited "$header_label" hlab-cas.h)
    check 'one changed byte changes the header reference' sh -c '[ -n "$1" ] && [ "$1" != "$2" ]' sh \
        "$new_header" "$old_header"
    engine archive-after plan --config "$c/config" --workspace "$c/ws" --scratch "$c/scratch" \
        --emit-actions "$c/archive-after.actions" "$archive_label"
    check 'archive plan succeeds after the header edit' status archive-after 0
    check 'header edit does not affect the archive key' test \
        "$(key archive-before action "$archive_label")" = "$(key archive-after action "$archive_label")"
    check 'header edit leaves the archive action bytes identical' same \
        "$c/archive-before.actions/content-addressed-store/archive/compile.action" \
        "$c/archive-after.actions/content-addressed-store/archive/compile.action"

    # The archived build product also consumes the store header. Isolate the
    # witness before breaking that contract, so only its diagnostic is tested.
    for member in "$c/ws/system"/*; do
        case "${member##*/}" in
            build-engine|build-rules-c|build-rules-ocaml|build-rules-rust)
                printf '(ns build {:project "%s" :product "build"})\n' "${member##*/}" > "$member/build.sexp" ;;
            *) rm -f -- "$member/build.sexp" ;;
        esac
    done
    consumer=$c/ws/system/header-consumer
    mkdir -p "$consumer"
    printf 'fn main() {}\n' > "$consumer/main.rs"
    cat > "$consumer/build.sexp" <<'EOF'
(ns build {:project "header-consumer" :product "header-consumer"}
  (:require [build.core :refer [deftarget]] [build.rust :refer [rust-binary]]))
(deftarget main
  (rust-binary {:edition "2024" :features [] :cfgs [] :optimize "0" :crate "header_consumer" :flags []
                :root "main.rs" :srcs ["main.rs"] :links ["content-addressed-store:header"] :output "main"}))
EOF
    engine incompatible plan --config "$c/config" --workspace "$c/ws" --scratch "$c/scratch" \
        --emit-actions "$c/incompatible.actions" header-consumer:main
    check 'Rust cannot consume a C header' status incompatible 1
    check 'the public export reached the Rust kind check' grep -qxF \
        'error graph header-consumer:main: (bin) cannot link content-addressed-store:header: incompatible artifact hlab-cas.h' \
        "$c/incompatible.err"
    sed -i 's/^(deftarget \^{:export :public} header$/(deftarget header/' "$manifest"
    engine missing-export plan --config "$c/config" --workspace "$c/ws" --scratch "$c/scratch" \
        --emit-actions "$c/missing-export.actions" header-consumer:main
    check 'a target name alone is not a cross-project export' status missing-export 1
    check 'a cross-project reference must target an export' grep -qxF \
        'error graph header-consumer:main: dependency content-addressed-store:header is not exported' \
        "$c/missing-export.err"
    sed -i 's/^(deftarget header$/(deftarget ^{:export :product} header/' "$manifest"
    engine product-header plan --config "$c/config" --workspace "$c/ws" --scratch "$c/scratch" \
        --emit-actions "$c/product-header.actions" header-consumer:main
    check 'a product export does not reach an outside consumer' status product-header 1
    check 'product visibility is checked before backend compatibility' grep -qxF \
        'error graph header-consumer:main: dependency content-addressed-store:header has product visibility (content-addressed-store, not header-consumer)' \
        "$c/product-header.err"
}

# ---------------------------------------------------------------- format vectors
case_vectors() {
    case=vectors
    if "$repo/system/build-engine/tests/vectors/check.sh" "$engine" "$root/vectors" > "$root/vectors.log" 2>&1; then
        pass 'known-answer action bytes and keys'
    else
        fail 'known-answer action bytes and keys'; cat "$root/vectors.log"
    fi
}

# -------------------------------------------------------------- toolchain identity and coverage
case_toolchain_scope() {
    start toolchain-scope producer toolchains
    cat >> "$c/ws/toolchains.sexp" <<'EOF'
(toolchain c (host "x86_64-linux") (target "x86_64-unknown-linux-gnu")
  (location bound) (launcher "launcher") (uses)
  (members (file "launcher") (file "link")) (pins) (libraries))
EOF
    build missing-root chain:other p:control
    check 'a covered target with no root fails the build' status missing-root 1
    check 'missing root is reported before either target requests execution' nreq missing-root 0
    check 'build names the toolchain with the missing root' grep -qxF \
        'error toolchain c: missing toolchain-root configuration' "$c/missing-root.err"
    engine missing-root-plan plan --config "$c/config" --workspace "$c/ws" --scratch "$c/scratch" \
        --emit-actions "$c/missing-root.actions" chain:other p:control
    check 'a covered target with no root fails the plan' status missing-root-plan 1
    check 'plan names the toolchain with the missing root' grep -qxF \
        'error toolchain c: missing toolchain-root configuration' "$c/missing-root-plan.err"
    check 'no action files are emitted when a root is missing' test ! -e "$c/missing-root.actions"
    engine one-tool-plan plan --config "$c/config" --workspace "$c/ws" --scratch "$c/scratch" \
        --emit-actions "$c/one-tool.actions" chain:other
    check 'plan succeeds without the unrelated root' status one-tool-plan 0
    build one-tool chain:other
    check 'build succeeds without the unrelated root' status one-tool 0
    check 'only the requested target executes' nreq one-tool 1
    check 'plan and build agree on the covered action key' test \
        "$(key one-tool-plan action chain:other)" = "$(key one-tool executed chain:other)"
}

case_toolchains() {
    start toolchains toolchains
    # Rust uses an instrumented private copy of the real toolchain. The C
    # control uses the untouched bootstrap root, with an independent closure.
    tc=$c/toolchain
    mkdir -p "$tc/rust/home" "$tc/rust/tmp" "$tc/zig/home" "$tc/zig/tmp" "$c/ws/bootstrap"
    cp -a --reflink=auto "$run/rust/distribution" "$tc/rust/"
    cp -a --reflink=auto "$run/zig/distribution" "$run/zig/run.sh" "$tc/zig/"
    cp -a "$run/glibc-runtime" "$run/pins" "$tc/"
    cp -R "$repo/bootstrap/pins" "$c/ws/bootstrap/"
    launchers=$tc/rust
    marker=$c/drivers-ran
    : > "$marker"
    {
        printf '#!/bin/sh\necho launch >> %s\n' "$launches_word"
        sed '1d' "$run/rust/run.sh"
    } > "$launchers/run.sh"
    install_driver() {
        {
            printf '#!/bin/sh\necho %s >> %s\n' "$(shell_quote "$1")" "$(shell_quote "$marker")"
            case "$1" in
                app-old|app-live)
                    printf ': > %s\n' "$(shell_quote "$c/$1-ready")"
                    printf 'n=0; while [ ! -e %s ]; do\n' "$(shell_quote "$c/$1-release")"
                    printf '  n=$((n + 1)); [ "$n" -lt 600 ] || exit 98; sleep .1\ndone\n'
                    ;;
            esac
            sed '1d' "$run/rust/driver.sh"
        } > "$launchers/driver.sh"
        chmod 700 "$launchers/driver.sh"
    }
    chmod 700 "$launchers/run.sh"
    install_driver app-old
    cp "$launchers/run.sh" "$c/launcher-baseline"
    cp "$repo/toolchains.sexp" "$c/ws/toolchains.sexp"
    cat > "$c/config" <<EOF
build-engine-config 3
eval-time-limit-ms 60000
eval-memory-limit-bytes 1073741824
eval-depth-limit 10000
toolchain-root rust $tc
toolchain-root c $run
environment PATH $root/observe:$root/host:$basepath
environment LC_ALL C
EOF
    fixture_namespaces >> "$c/config"
    # This file is inside an installed tree but is neither glue nor a compiler
    # input. Editing it must neither change a key nor abort an in-flight build.
    probe=$tc/rust/distribution/lib/identity-probe
    printf 'before\n' > "$probe"
    engine before-plan plan --config "$c/config" --workspace "$c/ws" --scratch "$c/scratch" \
        --emit-actions "$c/before.actions" p:app p:control
    check 'offline plan over the installed toolchain succeeds' status before-plan 0
    build initial p:app p:control &
    job=$!
    if wait_marker "$c/app-old-ready" 600; then
        printf 'after\n' >> "$probe"
    else
        fail 'link driver reached the initial execution barrier'
    fi
    : > "$c/app-old-release"
    wait "$job"
    check 'cold: both binaries link and the C test runs' status initial 0
    check 'cold: both compile/link actions and the control run are requested' nreq initial 3
    printf 'app-old\n' > "$c/initial-drivers"
    check 'cold: the declared Rust link driver was invoked' same "$marker" "$c/initial-drivers"
    old_app=$(key initial executed p:app)
    old_control=$(key initial executed p:control)
    old_run=$(key initial executed p:control run)
    check 'cold: control test run executes' test -n "$old_run"
    check 'installed tree edit during linking leaves both planned keys valid' test \
        "$old_app $old_control" = "$(key before-plan action p:app) $(key before-plan action p:control)"
    build warm p:app p:control
    check 'warm: app and both control actions hit under the original keys' test \
        "$(key warm hit p:app) $(key warm hit p:control) $(key warm hit p:control run)" = "$old_app $old_control $old_run"
    check 'warm: no launch' nreq warm 0

    install_driver app-new
    check 'driver edit leaves launcher bytes unchanged' cmp "$c/launcher-baseline" "$launchers/run.sh"
    before=$(wc -l < "$launches")
    engine offline plan --config "$c/config" --workspace "$c/ws" --scratch "$c/scratch" \
        --emit-actions "$c/offline.actions" p:app p:control
    check 'offline plan succeeds' status offline 0
    new_app=$(key offline action p:app)
    check 'offline plan changes only the app key' sh -c '[ -n "$1" ] && [ "$1" != "$2" ] && [ "$3" = "$4" ]' sh \
        "$new_app" "$old_app" "$(key offline action p:control)" "$old_control"
    check 'offline plan preserves the exact C compile/link action bytes' same \
        "$c/before.actions/p/control/compile.action" "$c/offline.actions/p/control/compile.action"
    check 'offline plan invokes no launcher' test "$(wc -l < "$launches")" = "$before"
    check 'offline plan invokes no driver' same "$marker" "$c/initial-drivers"
    build changed p:app p:control
    check 'driver edit: app executes the new key and both C actions retain their hits' test \
        "$(key changed executed p:app) $(key changed hit p:control) $(key changed hit p:control run)" = \
        "$new_app $old_control $old_run"
    check 'driver edit: exactly one execution request' nreq changed 1
    printf 'app-old\napp-new\n' > "$c/changed-drivers"
    check 'driver edit: only the new app driver ran' same "$marker" "$c/changed-drivers"
    check 'driver edit: runnable output' test "$("$c/changed.outdir/p/app/app")" = 'linked with the measured toolchain'
    zig_cache=$c/scratch/action/work/.zig-cache/global
    check 'driver edit: Zig global cache lives in the action' test -d "$zig_cache"
    check 'driver edit: no shared Zig global cache' test ! -e "$tc/zig/global-cache"
    : > "$zig_cache/previous-action"
    build again p:app p:control
    check 'after edit: all three keys hit' test \
        "$(key again hit p:app) $(key again hit p:control) $(key again hit p:control run)" = "$new_app $old_control $old_run"
    check 'after edit: no launcher or driver runs' nreq again 0
    check 'after edit: driver log unchanged' same "$marker" "$c/changed-drivers"

    install_driver app-live
    find "$c/index/entries" -type f | sort > "$c/index-before"
    build live-driver p:app p:control &
    job=$!
    if wait_marker "$c/app-live-ready" 600; then
        printf '# driver edited while linking\n' >> "$launchers/driver.sh"
    else
        fail 'link driver reached the execution barrier'
    fi
    : > "$c/app-live-release"
    wait "$job"
    check 'live driver change: build rejected' status live-driver 1
    check 'live driver change: inputs-changed' error live-driver inputs-changed
    check 'live driver change: provisional output reported as rejected' verb live-driver rejected p:app
    check 'live driver change: one request and one launch' nreq live-driver 1
    check 'the next action used a fresh Zig cache' test ! -e "$zig_cache/previous-action"
    check 'live driver change: launcher count' test "$(cat "$c/live-driver.launches")" = 1
    check 'live driver change: no restored build output' noout live-driver
    find "$c/index/entries" -type f | sort > "$c/index-after"
    check 'live driver change: nothing indexed' same "$c/index-before" "$c/index-after"
    check 'live driver change: launcher bytes still unchanged' cmp "$c/launcher-baseline" "$launchers/run.sh"
    check 'host rustc and cc never ran' test ! -e "$root/host-tool-ran"
}

case_catalog_errors() {
    start catalog-errors producer
    catalog=$c/ws/toolchains.sexp
    tc=$c/config.toolchain
    for problem in missing unknown duplicate escape tree overlap missing-member symlink directory special pin launcher target; do
        fixture_catalog > "$catalog"
        case "$problem" in
            missing) sed -i 's/(location bound) //' "$catalog"; expected='missing field location' ;;
            unknown) sed -i 's/(uses)/(uses) (extra)/' "$catalog"; expected='unknown field extra' ;;
            duplicate) sed -i 's/(uses)/(uses) (uses)/' "$catalog"; expected='duplicate field uses' ;;
            escape) sed -i 's@"link"@"../link"@' "$catalog"; expected='expected a relative path' ;;
            tree) sed -i 's@(file "link")@(tree "link")@' "$catalog"; expected='expected (file PATH)' ;;
            overlap) sed -i 's@(file "link")@(file "link") (file "link/child")@' "$catalog"; expected='overlapping members' ;;
            missing-member) sed -i 's@"link"@"missing"@' "$catalog"; expected='missing: No such file' ;;
            symlink|directory|special)
                case "$problem" in
                    symlink) ln -s link "$tc/alias" ;;
                    directory) mkdir "$tc/alias" ;;
                    special) mkfifo "$tc/alias" ;;
                esac
                sed -i 's@(file "link")@(file "link") (file "alias")@' "$catalog"
                expected='expected a regular glue file'
                ;;
            pin)
                mkdir -p "$c/ws/bootstrap/pins/sample"
                printf '%064d  archive.tar.xz\n' 0 > "$c/ws/bootstrap/pins/sample/archive.sha256"
                printf '%064d  archive.tar.xz\n' 1 > "$tc/snapshot"
                sed -i 's@(pins)@(pins (pin "bootstrap/pins/sample/archive.sha256" "snapshot"))@' "$catalog"
                expected='pin snapshot mismatch'
                ;;
            launcher) chmod 600 "$tc/launcher"; expected='launcher is not executable' ;;
            target) sed -i 's/ (target "[^"]*")//' "$catalog"; expected='missing field target' ;;
        esac
        build "$problem" chain:other
        check "$problem: error before any request" nreq "$problem" 0
        check "$problem: build fails" status "$problem" 1
        check "$problem: explicit catalog error" grep -q "^error toolchain .*${expected}" "$c/$problem.err"
        if [ "$problem" = directory ]; then rmdir "$tc/alias"; else rm -f -- "$tc/alias"; fi
        chmod 700 "$tc/launcher"
    done
    fixture_catalog > "$catalog"
    engine platform-before plan --config "$c/config" --workspace "$c/ws" --scratch "$c/scratch" \
        --emit-actions "$c/platform-before.actions" chain:other
    sed -i 's/x86_64-unknown-linux-gnu/another-target/' "$catalog"
    engine platform-after plan --config "$c/config" --workspace "$c/ws" --scratch "$c/scratch" \
        --emit-actions "$c/platform-after.actions" chain:other
    check 'catalog target is accepted without a matching build-file field' status platform-after 0
    check 'catalog target changes the action key' sh -c '[ -n "$1" ] && [ -n "$2" ] && [ "$1" != "$2" ]' sh \
        "$(key platform-before action chain:other)" "$(key platform-after action chain:other)"
    check 'catalog target is in the canonical platform field and rustc argv' perl -0777 -ne '
        $offset = 6 + 4 + length("rust") + 32 + 42;
        $target = "another-target";
        exit !(substr($_, $offset, 4 + length($target)) eq pack("V", length($target)) . $target
            && index($_, "--target=$target") >= 0);
    ' "$c/platform-after.actions/chain/other/compile.action"
}

start_ocaml() {
    start "$1" ocaml-discovery
    config "$c/config" "$run"
    printf 'toolchain-root ocaml %s\n' "$run" >> "$c/config"
    cp "$repo/toolchains.sexp" "$c/ws/toolchains.sexp"
    mkdir "$c/ws/bootstrap" "$c/oracle"
    cp -R "$repo/bootstrap/pins" "$c/ws/bootstrap/"
    package=$c/ws/system/ocaml-witness
    cp "$repo/system/build-engine/tests/fixtures/ocaml-discovery.sexp.in" "$package/build.sexp"
    label=ocaml-witness:library
    peer=ocaml-witness:peer
}

case_ocaml_discovery() {
    start_ocaml ocaml-discovery
    cp "$package/build.sexp" "$c/literal-sources.sexp"
    sed -i -e 's/:refer \[deftarget\]/:refer [deftarget glob]/' \
        -e 's/:srcs \["peer.ml"\]/:srcs (glob "peer.ml")/' "$package/build.sexp"
    build bare_glob "$label"
    check 'a bare glob is not a sources list' status bare_glob 1
    check 'bare glob is refused before execution' nreq bare_glob 0
    cp "$c/literal-sources.sexp" "$package/build.sexp"
    cp -R "$package" "$c/oracle/work"
    (
        cd "$c/oracle"
        "$run/ocaml/run.sh" -depend -modules work/a.ml work/a.mli work/b.ml work/c.ml work/internal/types.ml
    ) > "$c/oracle/report"
    # Parse the independent compiler invocation without using the OCaml backend.
    perl -ne '
        m{^work/(\S+?):(.*)$} or die "expected a dependency record";
        print join(" ", $1, sort grep { length } split /\s+/, $2), "\n";
    ' "$c/oracle/report" | LC_ALL=C sort > "$c/oracle/normalized"
    cat > "$c/expected-names" <<'EOF'
a.ml Types
a.mli Types
b.ml A Peer
c.ml B List Unix
internal/types.ml
EOF
    check 'independent parser sees the hand-written module names' same "$c/expected-names" "$c/oracle/normalized"

    before=$(wc -l < "$launches")
    engine pending plan --config "$c/config" --workspace "$c/ws" --scratch "$c/scratch" \
        --emit-actions "$c/pending.actions" "$label"
    check 'offline plan succeeds without invoking the compiler' status pending 0
    check 'offline plan does not invoke the compiler' test "$(wc -l < "$launches")" = "$before"
    check 'offline plan reports pending discovery' line pending "pending $label discover"
    build cold "$label"
    check 'cold build succeeds and runs both discoveries' status cold 0
    check 'cold build makes exactly two discovery requests' test \
        "$(grep -c '^request .* ocaml-depend$' "$c/traces/cold.trace")" = 2
    library_key=$(key cold executed "$label" discover)
    peer_key=$(key cold executed "$peer" discover)
    check 'offline plan and build compute the same discovery key' test "$library_key" = "$(key pending action "$label" discover)"
    ref=$(indexed_output "$library_key" modules.dep 0)
    peer_ref=$(indexed_output "$peer_key" modules.dep 0)
    "$store_tool" read "$c/store" "$ref" > "$c/cached-report"
    check 'independent pinned invocation matches the cached report byte for byte' same "$c/oracle/report" "$c/cached-report"
    check 'discovery report is internal' test ! -e "$c/cold.outdir/ocaml-witness/library/modules.dep"

    build warm "$label"
    check 'warm build succeeds with no request' status warm 0
    check 'warm build requests nothing' nreq warm 0
    check 'warm build hits the same key' test "$library_key" = "$(key warm hit "$label" discover)"
    before=$(wc -l < "$launches")
    engine assumed plan --config "$c/config" --workspace "$c/ws" --scratch "$c/scratch" \
        --store "$c/store" --assume-report "$label" discover "$ref" --assume-report "$peer" discover "$peer_ref" \
        --emit-actions "$c/assumed.actions" "$label"
    check 'offline plan expands explicitly assumed reports' status assumed 0
    check 'assumed report exposes the independent compilation key' verb assumed action "$peer" ml-peer
    check 'assumed report leaves a consumer pending without compiled inputs' line assumed "pending $label ml-b"
    check 'assumed plan does not invoke the compiler' test "$(wc -l < "$launches")" = "$before"

    cp "$package/build.sexp" "$c/declared-unix.sexp"
    sed -i 's/:stdlib-libraries \["unix"\]/:stdlib-libraries []/' "$package/build.sexp"
    engine undeclared_unix plan --config "$c/config" --workspace "$c/ws" --scratch "$c/scratch" \
        --store "$c/store" --assume-report "$label" discover "$ref" --assume-report "$peer" discover "$peer_ref" \
        --emit-actions "$c/undeclared-unix.actions" "$label"
    check 'offline plan rejects Unix without an explicit library' status undeclared_unix 1
    check 'offline plan names the missing library declaration' grep -qxF \
        "error discovery $label discover/modules.dep: c.ml: OCaml module Unix requires \"unix\" in #:stdlib-libraries" \
        "$c/undeclared_unix.err"
    check 'rejecting undeclared Unix requires no compiler invocation' test "$(wc -l < "$launches")" = "$before"
    cp "$c/declared-unix.sexp" "$package/build.sexp"

    sed -i 's/let x = 1/let x = 17/' "$package/a.ml"
    build body "$label"
    check 'body edit succeeds' status body 0
    check 'body edit reruns discovery once' test \
        "$(grep -c '^request .* ocaml-depend$' "$c/traces/body.trace")" = 1
    body_key=$(key body executed "$label" discover)
    check 'body edit changes the discovery key' test "$library_key" != "$body_key"
    check 'body edit yields the same report reference' test "$ref" = "$(indexed_output "$body_key" modules.dep 0)"

    # Install a validly checksummed entry and a valid CAS blob whose report is
    # incomplete. The engine must not treat a cache hit as a validation bypass.
    sed '/^work\/c\.ml:/d' "$c/cached-report" > "$c/incomplete"
    bad_ref=$("$store_tool" put-blob "$c/store" "$c/incomplete")
    perl -e '
        my ($key, $size, $digest) = @ARGV;
        print pack("a6 H64 V V a11 C C Q< C H64", "HBLD\x04\x01", $key, 1, 11,
                   "modules.dep", 0, 1, $size, 1, $digest);
    ' "$body_key" "$(wc -c < "$c/incomplete")" "${bad_ref##*b3:}" > "$c/entry-body"
    checksum=$("$store_tool" hash-blob < "$c/entry-body")
    entry=$c/index/entries/$(echo "$body_key" | cut -c1-2)/$body_key
    cat "$c/entry-body" > "$entry"
    perl -e 'print pack("H64", $ARGV[0])' "${checksum#b3:}" >> "$entry"
    build malformed "$label"
    check 'malformed cached report fails without rerunning the action' status malformed 1
    check 'malformed hit does not request any action' nreq malformed 0
    check 'malformed hit names the missing record' \
        grep -qx "error discovery $label discover/modules.dep: malformed OCaml report: missing record for c.ml" "$c/malformed.err"
    check 'malformed hit does not restore outputs' noout malformed

    engine oversized plan --config "$c/config" --workspace "$c/ws" --scratch "$c/scratch" \
        --store "$c/store" --assume-report "$label" discover "blob,18446744073709551615,${ref##*,}" \
        --assume-report "$peer" discover "$peer_ref" --emit-actions "$c/oversized.actions" "$label"
    check 'oversized unsigned size is rejected before materializing the report' \
        grep -qx "error discovery $label discover/modules.dep: report exceeds 1 MiB" "$c/oversized.err"
    check 'oversized report does not emit a plan' test ! -e "$c/oversized.actions"

    cp "$package/c.ml" "$c/c-original"
    printf 'let invalid = Unknown_module.x\n' >> "$package/c.ml"
    build unknown "$label"
    check 'unknown module rejects executed discovery' status unknown 1
    check 'unknown module names its source and name' \
        grep -qx "error discovery $label discover/modules.dep: c.ml: unknown OCaml module Unknown_module" "$c/unknown.err"
    cp "$c/c-original" "$package/c.ml"
    printf 'let cycle () = C.use ()\n' >> "$package/b.ml"
    build cycle "$label"
    check 'local cycle rejects executed discovery' status cycle 1
    check 'cycle names the dependency chain' \
        grep -qx "error discovery $label discover/modules.dep: OCaml module dependency cycle: b.ml -> c.ml -> b.ml" "$c/cycle.err"

    cp "$package/a.ml" "$package/internal/A.ml"
    sed -i 's/"a.ml" "b.ml"/"a.ml" "internal\/A.ml" "b.ml"/' "$package/build.sexp"
    build collision "$label"
    check 'module-name collision is refused before execution' nreq collision 0
    check 'collision names both declarations' \
        grep -qx "error graph $label: OCaml module A is defined by both a and internal/A" "$c/collision.err"
}

# Reproduce a single compile in the same absolute scratch and relative layout.
# The remaining arguments before -- are NAME:DEST mounts from the oracle's own
# previous compilations, not the engine's action descriptions or outputs.
ocaml_compile_oracle() (
    source=$1; shift
    dest=$c/scratch/action
    rm -rf -- "$dest"
    mkdir -p "$dest/work/$(dirname "$source")" "$dest/out"
    cp "$package/$source" "$dest/work/$source"
    while [ "$1" != -- ]; do
        out=${1#*:}
        mkdir -p "$dest/$(dirname "$out")"
        cp "$c/oracle/artifacts/${1%%:*}" "$dest/$out"
        shift
    done
    shift
    cd "$dest"
    "$run/ocaml/run.sh" "$@"
    # -S retains an intermediate the engine does not publish.
    for output in out/*.cmi out/*.cmx out/*.o; do
        [ -f "$output" ] || continue
        cp "$output" "$c/oracle/artifacts/"
    done
)

ocaml_witness_oracle() {
    mkdir "$c/oracle/artifacts"
    ocaml_compile_oracle peer.ml -- -c -S -o out/peer.cmx work/peer.ml
    ocaml_compile_oracle internal/types.ml -- -c -S -o out/types.cmx work/internal/types.ml
    ocaml_compile_oracle a.mli types.cmi:work/_outputs/Types/types.cmi -- \
        -c -I work/_outputs/Types -o out/a.cmi work/a.mli
    ocaml_compile_oracle a.ml a.cmi:work/a.cmi types.cmi:work/_outputs/Types/types.cmi \
        types.cmx:work/_outputs/Types/types.cmx -- \
        -c -S -intf-suffix .cmi -I work -I work/_outputs/Types -o out/a.cmx work/a.ml
    ocaml_compile_oracle b.ml a.cmi:work/_outputs/A/a.cmi a.cmx:work/_outputs/A/a.cmx \
        peer.cmi:work/_outputs/Peer/peer.cmi peer.cmx:work/_outputs/Peer/peer.cmx \
        types.cmi:work/_outputs/Types/types.cmi -- \
        -c -S -I work/_outputs/A -I work/_outputs/Peer -I work/_outputs/Types -o out/b.cmx work/b.ml
    ocaml_compile_oracle c.ml a.cmi:work/_outputs/A/a.cmi b.cmi:work/_outputs/B/b.cmi \
        b.cmx:work/_outputs/B/b.cmx peer.cmi:work/_outputs/Peer/peer.cmi \
        types.cmi:work/_outputs/Types/types.cmi -- \
        -c -S -I +unix -I work/_outputs/A -I work/_outputs/B -I work/_outputs/Peer \
        -I work/_outputs/Types -o out/c.cmx work/c.ml
}

ocaml_executed() {
    actual=$(awk -v label="$label" '$1 == "executed" && $2 == label {print $3}' "$c/$1.out" | paste -sd ' ' -)
    test "$actual" = "$2"
}

case_ocaml_compilation() {
    start_ocaml ocaml-compilation
    build cold "$label" "$peer"
    check 'cold native build succeeds' status cold 0
    check 'cold: two scans, six compilations and two archives' nreq cold 10
    check 'cold: independent launcher counter sees ten invocations' test "$(cat "$c/cold.launches")" = 10
    check 'cold: declared implementation and interface prerequisites run first' \
        ocaml_executed cold 'discover ml-types mli-a ml-a ml-b ml-c archive'
    if ! status cold 0; then cat "$c/cold.err" >&2; return 0; fi

    ocaml_witness_oracle > "$c/oracle/stdout" 2> "$c/oracle/stderr"
    for module in peer types a b c; do
        target=library
        [ "$module" != peer ] || target=peer
        for ext in cmi cmx o; do
            file=$module.$ext
            check "$file matches independent pinned compilation" same "$c/oracle/artifacts/$file" \
                "$c/cold.outdir/ocaml-witness/$target/$file"
        done
    done
    check 'the retained assembler source is not exported' test ! -e "$c/cold.outdir/ocaml-witness/library/a.s"

    build warm "$label" "$peer"
    check 'warm native build succeeds' status warm 0
    check 'warm: no launcher invocation' test "$(cat "$c/warm.launches")" = 0

    # Different code, same optimized definition: compiler bytes, not source
    # text changes or a producer's action key, determine consumer reuse.
    sed -i 's/(1+0)/(2-1)/' "$package/a.ml"
    build folded "$label"
    check 'folded body edit succeeds' status folded 0
    check 'folded: only discovery and A implementation execute' ocaml_executed folded 'discover ml-a'
    check 'folded: independent launcher counter sees two invocations' test "$(cat "$c/folded.launches")" = 2
    check 'folded: explicit A interface hits' verb folded hit "$label" mli-a
    check 'folded: different A implementation action key' test \
        "$(key folded executed "$label" ml-a)" != "$(key cold executed "$label" ml-a)"
    check 'folded: A CMX reference is unchanged' test \
        "$(ref_of folded "$label" a.cmx)" = "$(ref_of cold "$label" a.cmx)"
    check 'folded: A object reference is unchanged' test \
        "$(ref_of folded "$label" a.o)" = "$(ref_of cold "$label" a.o)"

    sed -i 's/(2-1)/(2+1)/' "$package/a.ml"
    build inline "$label"
    check 'inlinable body edit succeeds' status inline 0
    check 'inline: discovery and the native consumers execute' ocaml_executed inline 'discover ml-a ml-b ml-c archive'
    check 'inline: independent launcher counter sees five invocations' test "$(cat "$c/inline.launches")" = 5
    check 'inline: explicit A interface hits' verb inline hit "$label" mli-a
    check 'inline: A CMX reference changes' test "$(ref_of inline "$label" a.cmx)" != "$(ref_of folded "$label" a.cmx)"
    check 'inline: A object reference changes' test "$(ref_of inline "$label" a.o)" != "$(ref_of folded "$label" a.o)"
    check 'inline: B object reference changes' test "$(ref_of inline "$label" b.o)" != "$(ref_of folded "$label" b.o)"
    check 'inline: A interface reference does not change' test "$(ref_of inline "$label" a.cmi)" = "$(ref_of folded "$label" a.cmi)"

    printf 'val marker : int\n' >> "$package/a.mli"
    build interface "$label"
    check 'interface edit succeeds' status interface 0
    check 'interface: discovery, the new interface and its consumers execute' \
        ocaml_executed interface 'discover mli-a ml-a ml-b ml-c archive'
    check 'interface: independent launcher counter sees six invocations' test "$(cat "$c/interface.launches")" = 6
    check 'interface: A CMI reference changes' test "$(ref_of interface "$label" a.cmi)" != "$(ref_of inline "$label" a.cmi)"
    check 'interface: unrelated inferred Types interface and implementation hit' verb interface hit "$label" ml-types

    printf '\n(* Trailing comment; no signature locations change. *)\n' >> "$package/a.mli"
    build comment "$label"
    check 'interface comment succeeds' status comment 0
    check 'comment: discovery and A interface execute; implementations hit' ocaml_executed comment 'discover mli-a'
    check 'comment: independent launcher counter sees two invocations' test "$(cat "$c/comment.launches")" = 2
    check 'comment: A CMI reference stays identical' test "$(ref_of comment "$label" a.cmi)" = "$(ref_of interface "$label" a.cmi)"

    sed -i '/:links \[peer\]/s/:flags \[\]/:flags ["-opaque"]/' "$package/build.sexp"
    build opaque "$label"
    check 'explicit opaque build succeeds' status opaque 0
    sed -i 's/(2+1)/(2+2)/' "$package/a.ml"
    build opaque_body "$label"
    check 'opaque body edit succeeds' status opaque_body 0
    check 'opaque body: only discovery, A implementation and archive execute' ocaml_executed opaque_body 'discover ml-a archive'
    check 'opaque body: independent launcher counter sees three invocations' test "$(cat "$c/opaque_body.launches")" = 3
    check 'opaque body: A object changes while B reuses its result' test \
        "$(ref_of opaque_body "$label" a.o)" != "$(ref_of opaque "$label" a.o)"

    sed -i 's/let x = 2/let x = 3/' "$package/peer.ml"
    build external_native "$label"
    check 'an opaque consumer still uses a linked native producer CMX' status external_native 0
    check 'native link edit reexecutes B despite its own opaque flag' ocaml_executed external_native 'ml-b archive'
    check 'native link edit: independent launcher counter sees five invocations' test \
        "$(cat "$c/external_native.launches")" = 5
    sed -i '/:srcs \["peer\.ml"\]/s/:flags \[\]/:flags ["-opaque"]/' "$package/build.sexp"
    build external_opaque "$label"
    check 'a linked opaque producer builds' status external_opaque 0
    sed -i 's/let x = 3/let x = 4/' "$package/peer.ml"
    build external_opaque_body "$label"
    check 'an opaque linked body edit succeeds' status external_opaque_body 0
    check 'opaque linked body edit does not rerun dependent actions' ocaml_executed external_opaque_body ''
    check 'opaque link edit: independent launcher counter sees three invocations' test \
        "$(cat "$c/external_opaque_body.launches")" = 3

    sed -i 's/let marker = 7/let marker = false/' "$package/a.ml"
    build incompatible "$label"
    check 'implementation still must match its separately compiled interface' status incompatible 1
    check 'the compiler names the mismatching interface declaration' \
        grep -q 'does not match the interface "work/a.cmi"' "$c/incompatible.err"
    check 'incompatible implementation does not restore outputs' noout incompatible

    cat > "$package/build.sexp" <<'EOF'
(ns build {:project "ocaml-witness" :product "ocaml-witness"}
  (:require [build.core :refer [deftarget]] [build.ocaml :refer [ocaml-library]]))
(deftarget library
  (ocaml-library {:archive "library" :c-stubs [] :c-flags []
                  :srcs ["b.ml" "b.mli" "c.ml" "c.mli"] :links [] :flags [] :stdlib-libraries []}))
EOF
    printf 'val x : unit -> int\n' > "$package/b.mli"
    cp "$package/b.mli" "$package/c.mli"
    printf 'let x () = C.x ()\n' > "$package/b.ml"
    printf 'let x () = B.x ()\n' > "$package/c.ml"
    build native_cycle "$label"
    check 'interface-only ordering cannot hide a native CMX cycle' status native_cycle 1
    check 'native cycle names both implementations' \
        grep -qx "error discovery $label discover/modules.dep: OCaml module dependency cycle: b.ml -> c.ml -> b.ml" \
        "$c/native_cycle.err"
    check 'native cycle is found before any compiler action' ocaml_executed native_cycle 'discover'
}

# These oracles spell out the inputs and order independently of the engine's
# plan. Reuse accepted unit outputs from the library targets, then reproduce
# the C stub, each archive, each entry unit and both native links.
ocaml_native_scratch() {
    dest=$c/scratch/action
    rm -rf -- "$dest"
    mkdir -p "$dest/work" "$dest/out"
}

ocaml_native_mount() {
    mkdir -p "$dest/$(dirname "$2")"
    cp "$1" "$dest/$2"
}

ocaml_pack_oracle() (
    target=$1 role=$2 stem=$3
    shift 3
    ocaml_native_scratch
    for ext in cmx o; do
        ocaml_native_mount "$units/$target/$stem.$ext" "work/_units/$role/$stem.$ext"
    done
    cd "$dest"
    "$run/ocaml/run.sh" -a -o "out/$target.cmxa" "work/_units/$role/$stem.cmx"
    if [ "$#" -gt 0 ]; then
        ocaml_native_mount "$c/oracle/$1" "work/_stubs/$1"
        "$run/zig/run.sh" ar r "out/$target.a" "work/_stubs/$1"
    fi
    cp out/* "$c/oracle/"
)

ocaml_stub_oracle() (
    ocaml_native_scratch
    ocaml_native_mount "$package/stub.c" work/stub.c
    ocaml_native_mount "$native_inputs/content-addressed-store/header/hlab-cas.h" \
        work/_outputs/content_addressed_store/hlab-cas.h
    cd "$dest"
    GLIBC_RUNTIME_DIR=$run/glibc-runtime
    . "$GLIBC_RUNTIME_DIR/env.sh"
    "$run/zig/run.sh" cc -target "$GLIBC_TARGET" "-I$run/ocaml/distribution/lib" \
        -c -O2 -g0 -Wall -Wextra -Werror -I work/_outputs/content_addressed_store \
        -o out/c-stub-stub.o work/stub.c
    cp out/c-stub-stub.o "$c/oracle/"
)

ocaml_link_oracle() (
    stem=$1 role=$2 exe=$3
    ocaml_native_scratch
    ocaml_native_mount "$package/$stem.ml" "work/$stem.ml"
    ocaml_native_mount "$units/bridge/bridge.cmi" work/_outputs/Bridge/bridge.cmi
    ocaml_native_mount "$units/bridge/bridge.cmx" work/_outputs/Bridge/bridge.cmx
    ocaml_native_mount "$units/clock/clock.cmi" work/_outputs/Clock/clock.cmi
    ocaml_native_mount "$units/support/types.cmi" work/_outputs/Types/types.cmi
    (
        cd "$dest"
        "$run/ocaml/run.sh" -c -S -I work/_outputs/Bridge -I work/_outputs/Clock \
            -I work/_outputs/Types -o "out/$stem.cmx" "work/$stem.ml"
        cp "out/$stem.cmx" "out/$stem.o" "$c/oracle/"
    )
    ocaml_native_scratch
    for archive in support clock bridge; do
        for ext in cmxa a; do
            ocaml_native_mount "$c/oracle/$archive.$ext" "work/_outputs/$archive/$archive.$ext"
        done
    done
    ocaml_native_mount "$native_inputs/content-addressed-store/archive/libcontent_addressed_store.a" \
        work/_outputs/content_addressed_store/libcontent_addressed_store.a
    ocaml_native_mount "$c/oracle/$stem.cmx" "work/_units/$role/$stem.cmx"
    ocaml_native_mount "$c/oracle/$stem.o" "work/_units/$role/$stem.o"
    cd "$dest"
    set --
    if [ "$exe" = test ]; then set -- -ccopt -Wl,--wrap=hlab_cas_abi_version; fi
    "$run/ocaml/run.sh" -ccopt -s -o "out/$exe" -I +unix unix.cmxa \
        work/_outputs/support/support.cmxa work/_outputs/clock/clock.cmxa work/_outputs/bridge/bridge.cmxa \
        work/_outputs/content_addressed_store/libcontent_addressed_store.a \
        "work/_units/$role/$stem.cmx" \
        -cclib -lunwind -cclib -lutil -cclib -lrt -cclib -pthread -cclib -lm -cclib -ldl "$@"
    cp "out/$exe" "$c/oracle/"
)

case_ocaml_native() {
    # Install the fixture first so only its manifest template is renamed; the
    # later git archive must not rename its own nested acceptance fixtures.
    start ocaml-native ocaml-native store
    printf 'toolchain-root ocaml %s\n' "$run" >> "$c/config"
    package=$c/ws/system/ocaml-witness
    app=ocaml-witness:program test_label=ocaml-witness:test
    header_label=content-addressed-store:header rust_archive=content-addressed-store:archive
    support=ocaml-witness:support clock=ocaml-witness:clock bridge=ocaml-witness:bridge
    header=$c/ws/foundation/content-addressed-store/include/hlab-cas.h

    started_ns=$(date +%s%N)
    build cold "$app" "$test_label" "$support" "$clock" "$bridge" "$header_label" "$rust_archive"
    elapsed_ms=$(( ($(date +%s%N) - started_ns) / 1000000 ))
    links=$(grep -c '^request .* ocaml-link$' "$c/traces/cold.trace" || true)
    echo "MEASURE ocaml-native cold ${elapsed_ms}ms; OCaml executable links: $links"
    check 'cold: native executables and archives build' status cold 0
    check 'cold: one executable link per binary/test target' test "$links" = 2
    check 'cold: three OCaml libraries archive separately' test \
        "$(grep -c '^request .* ocaml-archive$' "$c/traces/cold.trace")" = 3
    check 'cold: forwarded Types interface lets Bridge compile through Clock' verb cold executed "$bridge" ml-bridge
    if ! status cold 0; then cat "$c/cold.err" >&2; return 0; fi

    if [ -n "${HLAB_ACCEPTANCE_STRACE:-}" ]; then
        file_trace=$root/c-stub.files
        check 'trace: every successful store header open uses the declared mount' awk '
            /(open|openat)\(.*hlab-cas\.h".* = [0-9]+$/ {
                found = 1
                if ($0 !~ /work\/_outputs\/content_addressed_store\/hlab-cas\.h"/) outside = 1
            }
            END { exit (!found || outside) }
        ' "$file_trace"
        check 'trace: OCaml header comes from the pinned toolchain' grep -Eq \
            '(open|openat)\(.*ocaml/distribution/lib/caml/mlvalues\.h".* = [0-9]+' "$file_trace"
        check 'trace: the stub compiler does not access the workspace or checkout' sh -c \
            '! grep -F "$2/" "$1" && ! grep -F "$3/" "$1"' sh "$file_trace" "$c/ws" "$repo"
        grep -E '(open|openat)\(.*(hlab-cas|caml/mlvalues)\.h".* = [0-9]+' "$file_trace"
    fi

    native_inputs=$c/cold.outdir
    units=$native_inputs/ocaml-witness
    mkdir "$c/oracle"
    ocaml_stub_oracle
    ocaml_pack_oracle support Types types
    ocaml_pack_oracle clock Clock clock
    ocaml_pack_oracle bridge Bridge bridge c-stub-stub.o
    for lib in support clock bridge; do
        check "$lib.cmxa matches independent ocamlopt -a" same "$units/$lib/$lib.cmxa" "$c/oracle/$lib.cmxa"
        check "$lib.a matches the independent Zig archive" same "$units/$lib/$lib.a" "$c/oracle/$lib.a"
    done
    check 'stub object is internal to the library' test ! -e "$units/bridge/c-stub-stub.o"
    ocaml_link_oracle program Program witness
    check 'witness matches the independent native link byte for byte' same "$units/program/witness" "$c/oracle/witness"
    check 'witness prints the C ABI value and the library result' test \
        "$("$units/program/witness")" = 'ABI 5 (header 5); clock 42'

    ocaml_link_oracle witness_test Witness_test test
    test_ref=$(test_executable "$(key cold executed "$test_label" link)")
    "$store_tool" read "$c/store" "$test_ref" > "$c/engine-test"
    check 'internal test executable matches the independent native link' same "$c/engine-test" "$c/oracle/test"
    mkdir "$c/oracle/run"
    cp "$package/expected.txt" "$c/oracle/run/"
    (
        cd "$c/oracle/run"
        action_env "$c/oracle/test" < /dev/null > "$c/oracle/stdout" 2> "$c/oracle/stderr"
    )
    check 'test stdout matches the independent run' same "$units/test/stdout" "$c/oracle/stdout"
    check 'test stderr matches the independent run' same "$units/test/stderr" "$c/oracle/stderr"
    check 'test executable is not exported' test ! -f "$units/test/test"

    build warm "$app" "$test_label"
    check 'warm: no requests' nreq warm 0
    sed -i 's/:executable :internal/:executable :restorable/' "$package/build.sexp"
    build restored "$test_label"
    check 'exporting the test executable succeeds' status restored 0
    check 'changing test export policy requests no action' nreq restored 0
    restored=$c/restored.outdir/ocaml-witness/test
    check 'restored test executable matches the independent native link' same "$restored/test" "$c/oracle/test"
    check 'restored test file is executable' test -x "$restored/test"
    check 'restoring the test also restores the same logs' sh -c \
        'cmp -s "$1/stdout" "$2/stdout" && cmp -s "$1/stderr" "$2/stderr"' sh "$restored" "$c/oracle"
    printf '05\n' > "$package/expected.txt"
    build test_input "$test_label"
    check 'test runtime input edit succeeds' status test_input 0
    check 'test runtime input edit reuses native link' verb test_input hit "$test_label" link
    check 'test runtime input edit requests only the run' nreq test_input 1
    check 'test runtime input edit invokes no launcher' test "$(cat "$c/test_input.launches")" = 0

    printf '\n/* This comment does not affect the native object. */\n' >> "$header"
    build header_comment "$app" "$bridge"
    check 'header comment edit succeeds' status header_comment 0
    check 'header comment edit recompiles only the stub' nreq header_comment 1
    check 'header comment reuses the native archive' verb header_comment hit "$bridge" archive
    check 'header comment reuses the link' verb header_comment hit "$app" link
    sed -i 's/^#define HLAB_CAS_ABI_VERSION 5u$/#define HLAB_CAS_ABI_VERSION 6u/' "$header"
    build header_byte "$app" "$bridge"
    check 'ABI macro edit succeeds' status header_byte 0
    check 'ABI macro edit requests exactly the stub compile, archive and native link' nreq header_byte 3
    check 'ABI macro edit recompiles the stub' verb header_byte executed "$bridge" stub-0
    check 'ABI macro edit rebuilds the native archive' verb header_byte executed "$bridge" archive
    check 'ABI macro edit re-links the program' verb header_byte executed "$app" link
    check 'new program still calls the same Rust archive but uses the new header byte' test \
        "$("$c/header_byte.outdir/ocaml-witness/program/witness")" = 'ABI 5 (header 6); clock 42'

    sed -i 's/\[support clock bridge /[clock support bridge /' "$package/build.sexp"
    build order "$app"
    check 'archive order edit requests only a link' nreq order 1
    check 'reversed OCaml archive order is rejected by the pinned linker' status order 1
    check 'archive order alone changes the link key' sh -c '[ -n "$1" ] && [ "$1" != "$2" ]' sh \
        "$(key order failed "$app" link)" "$(key header_byte executed "$app" link)"
    check 'compiler identifies the Types implementation needed before Clock' \
        grep -Fq '"Types" referenced from "Clock"' "$c/order.err"

    cp "$package/build.sexp" "$c/declared-header.sexp"
    sed -i 's/\[clock "content-addressed-store:header"\]/[clock]/' "$package/build.sexp"
    build undeclared_header "$bridge"
    check 'without its header declaration, the stub cannot fall back to the checkout' status undeclared_header 1
    check 'compiler diagnosis identifies the absent hlab-cas.h' grep -Fq 'hlab-cas.h' "$c/undeclared_header.err"
    cp "$c/declared-header.sexp" "$package/build.sexp"

    printf '\nlet undeclared = Types.answer\n' >> "$package/bridge.ml"
    build inherited_name "$bridge"
    check 'an inherited CMI is available for signatures but not as a direct source name' status inherited_name 1
    check 'discovery rejects an inherited reference without an explicit link' grep -Fq \
        'bridge.ml: unknown OCaml module Types' "$c/inherited_name.err"

    cp "$package/build.sexp" "$c/wrap-valid"
    for bad in missing duplicate punctuation; do
        case "$bad" in
            missing) field='' ;;
            duplicate) field=':wrap-symbols ["symbol" "symbol"]' ;;
            punctuation) field=':wrap-symbols ["symbol,--other-option" "symbol;exit"]' ;;
        esac
        sed "s/^     :wrap-symbols .*$/     $field/" "$c/wrap-valid" > "$package/build.sexp"
        build "wrap_$bad" "$test_label"
        check "reject $bad wrap-symbols before execution" error "wrap_$bad" evaluation-invalid
        check "no execution with $bad wrap-symbols" nreq "wrap_$bad" 0
    done
}

start_distribution() {
    start "$1" ocaml-native store
    case=distribution
    printf 'toolchain-root ocaml %s\n' "$run" >> "$c/config"
    package=$c/ws/system/ocaml-witness
    app=ocaml-witness:program
    sed -i 's/:distribution :none/:distribution :relocatable/' \
        "$package/build.sexp"
    cat >> "$package/program.ml" <<'EOF'

let () =
  if Sys.argv.(1) <> "two words" || Sys.argv.(2) <> "" then failwith "incorrect arguments";
  Printf.printf "argv0: %s\n" Sys.argv.(0)
EOF
}

no_distribution_path() {
    grep -aFl -- "$1" "$bundle"/* "$second_bundle"/*
    [ "$?" -eq 1 ]
}

run_relocated() {
    unshare -Urm --propagation private sh -eu -c '
        moved=$1 empty=$2
        shift 2
        cd /
        for dir do
            mount --bind "$empty" "$dir"
            [ -z "$(ls -A -- "$dir")" ]
            printf "masked: %s\n" "$dir" >&2
        done
        export LD_DEBUG=libs
        exec "$moved/witness" "two words" ""
    ' sh "$moved" "$empty" "$@" > "$c/relocated.out" 2> "$c/relocated.err"
}

case_distribution() {
    start_distribution distribution-first
    first=$c
    sed -i 's/ :distribution :relocatable//' "$package/build.sexp"
    build missing "$app"
    check 'distribution must be explicit' error missing evaluation-invalid
    check 'missing distribution makes no execution request' nreq missing 0
    sed -i 's/:output "witness"/:output "witness" :distribution :relocatable/' "$package/build.sexp"
    build cold "$app"
    check 'first cold build succeeds' status cold 0
    check 'first cold build executes the link' verb cold executed "$app" link
    if ! status cold 0; then cat "$c/cold.err" >&2; return 0; fi
    first_link=$(key cold executed "$app" link)
    build restored "$app"
    check 'fresh out restores the cached distribution' status restored 0
    check 'restoring the distribution makes no request' nreq restored 0
    bundle=$c/restored.outdir/ocaml-witness/program

    start_distribution distribution-second
    second=$c
    build cold "$app"
    check 'second cold build succeeds' status cold 0
    check 'different scratch and empty store execute the link' verb cold executed "$app" link
    check 'link action keys differ between the scratch roots' test \
        "$(key cold executed "$app" link)" != "$first_link"
    if ! status cold 0; then cat "$c/cold.err" >&2; return 0; fi
    second_bundle=$c/cold.outdir/ocaml-witness/program
    files='ld-linux-x86-64.so.2 libc.so.6 libm.so.6 witness witness-real'
    for dir in "$bundle" "$second_bundle"; do
        check 'the distribution has exactly the five expected siblings' test \
            "$(find "$dir" -mindepth 1 -maxdepth 1 -printf '%f\n' | LC_ALL=C sort | paste -sd ' ' -)" = "$files"
        for file in $files; do
            check "$file is a regular file" test -f "$dir/$file"
            check "$file is not a symlink" test ! -L "$dir/$file"
            case "$file" in
                witness|ld-linux-x86-64.so.2) check "$file is executable" test -x "$dir/$file" ;;
                *) check "$file is not executable" test ! -x "$dir/$file" ;;
            esac
        done
    done
    for file in $files; do
        check "$file is byte-identical across cold builds" same "$bundle/$file" "$second_bundle/$file"
    done
    for file in ld-linux-x86-64.so.2 libc.so.6 libm.so.6; do
        check "$file matches the pinned toolchain byte for byte" same "$bundle/$file" "$run/glibc-runtime/lib/$file"
    done
    check 'stripped ELF has dynamic dependencies but no interpreter or search path' \
        perl "$here/check-distribution-elf.pl" "$bundle/witness-real"
    for path in "$first/scratch" "$second/scratch" "$first/ws" "$second/ws" "$run" "$repo"; do
        check "no restored file embeds $path" no_distribution_path "$path"
    done

    # Test glibc's $ORIGIN expansion beyond spaces: ':' and ';' are library
    # search-list separators and must be part of the directory, not delimiters.
    moved="$root/moved bundle :;"
    empty="$root/empty"
    mkdir "$moved" "$empty"
    cp -p "$bundle/"* "$moved/"
    check 'launcher runs with the original build paths masked' \
        run_relocated "$run" "$repo" "$first/ws" "$second/ws" \
        "$first/scratch" "$second/scratch" "$first/store" "$second/store" \
        "$first/cold.outdir" "$first/restored.outdir" "$second/cold.outdir"
    printf 'ABI 5 (header 5); clock 42\nargv0: %s/witness\n' "$moved" > "$c/relocated.expected"
    check 'relocated witness prints the expected result and receives argv unchanged' \
        same "$c/relocated.expected" "$c/relocated.out"
    for file in libc.so.6 libm.so.6; do
        check "loader initializes relocated $file rather than a host library" \
            grep -Fq "calling init: $moved/$file" "$c/relocated.err"
    done

    mv "$moved/libm.so.6" "$moved/libm.removed"
    if "$moved/witness" "two words" "" > "$c/missing-runtime.out" 2> "$c/missing-runtime.err"; then
        fail 'launcher refuses to run without its bundled libm'
    else
        check 'launcher names missing bundled libm instead of falling back' \
            grep -qxF "$moved/witness: missing distribution file: libm.so.6" "$c/missing-runtime.err"
    fi
}

case_read_only_toolchains() {
    case=read-only-toolchains
    if ! command -v unshare >/dev/null; then
        fail 'unshare is required to check a read-only toolchain root'
        return
    fi
    if ! unshare -Ur true; then
        echo "SKIP $case: unprivileged user namespaces are unavailable"
        return
    fi
    start "$case" store
    printf 'toolchain-root ocaml %s\n' "$run" >> "$c/config"
    if ! unshare -Urm --propagation private sh -eu -c '
        run=$1
        shift
        mount --bind "$run" "$run"
        mount -o remount,bind,ro "$run"
        test ! -w "$run"
        printf "read-only: %s\n" "$run" >&2
        exec "$@"
    ' sh "$run" "$engine" build --config "$c/config" --workspace "$c/ws" --store "$c/store" \
        --index "$c/index" --scratch "$c/scratch" --trace "$c/traces/cold.trace" --out "$c/cold.outdir" \
        sexp-lang:eval content-addressed-store-testkit:tool > "$c/cold.out" 2> "$c/cold.err"; then
        cat "$c/cold.err" >&2
        fail 'cold build under a read-only toolchain root'
        return
    fi
    check 'OCaml link executed with the root mounted read-only' verb cold executed sexp-lang:eval link
    check 'Rust link executed with the root mounted read-only' verb cold executed content-addressed-store-testkit:tool compile
}

# ---------------------------------------------------------------- graph summaries
summarize_workspace() {
    summary_tag=$1 summary_workspace=$2
    shift 2
    engine "$summary_tag" summarize --config "$c/config" --workspace "$summary_workspace" \
        --emit "$c/$summary_tag.summary" "$@"
}

summary_refusal() { # TAG WORKSPACE EXIT CODE
    summarize_workspace "$1" "$2"
    check "$1: exit status $3" status "$1" "$3"
    check "$1: $4 error" error "$1" "$4"
    check "$1: no summary emitted" test ! -e "$c/$1.summary"
}

case_summarize() {
    start_without_store summarize crate-chain
    package=$c/ws/foundation/crate-chain
    mkdir "$package/extras"
    printf '// original glob match\n' > "$package/extras/first.rs"
    sed -i -e 's/:refer \[deftarget\]/:refer [deftarget glob]/' \
        -e 's@:srcs \["b.rs"\]@:srcs ["b.rs" (glob "extras/*.rs")]@' "$package/build.sexp"
    # Keep length and mode the same in the bytes-only edit below.
    printf '\n// base\n' >> "$package/b.rs"
    chmod 644 "$package/b.rs"
    printf 'unreadable as a toolchain catalog\n' > "$c/ws/toolchains.sexp"

    summarize_workspace base "$c/ws"
    check 'build files summarize without a valid toolchain catalog' status base 0
    cp -pR "$c/ws" "$c/second workspace"
    summarize_workspace relocated "$c/second workspace"
    check 'second workspace summarizes' status relocated 0
    check 'summary bytes do not depend on workspace path' same "$c/base.summary" "$c/relocated.summary"

    engine declarations evaluate --config "$c/config" --workspace "$c/ws" --emit "$c/declarations.bundle"
    check 'evaluate emits a declaration bundle' status declarations 0
    printf 'not a build file\n' > "$c/second workspace/foundation/crate-chain/build.sexp"
    summarize_workspace from-bundle "$c/second workspace" --declarations "$c/declarations.bundle"
    check 'bundle summarizes without evaluating build files' status from-bundle 0
    check 'summaries from declarations and from build files match' same "$c/base.summary" "$c/from-bundle.summary"

    # b has direct consumers c and test, and app depends indirectly through c.
    for edit in bytes executable glob declaration; do
        head=$c/ws-$edit
        cp -pR "$c/ws" "$head"
        head_package=$head/foundation/crate-chain
        changed=b
        set -- app b c test
        case "$edit" in
            bytes) sed -i 's@// base@// head@' "$head_package/b.rs" ;;
            executable) chmod u+x "$head_package/b.rs" ;;
            glob) printf '// added glob match\n' > "$head_package/extras/second.rs" ;;
            declaration)
                sed -i '/^(deftarget c$/,/^$/s/:optimize "0"/:optimize "1"/' \
                    "$head_package/build.sexp"
                changed=c
                set -- app c
                ;;
        esac
        summarize_workspace "$edit" "$head"
        check "$edit: edited workspace summarizes" status "$edit" 0
        if perl "$here/decode-summary.pl" "$c/base.summary" "$c/$edit.summary" > "$c/$edit.comparison"; then
            pass "$edit: independently decode and compare summaries"
        else
            fail "$edit: independently decode and compare summaries"
        fi
        sed -n '/^changed /p' "$c/$edit.comparison" > "$c/$edit.changed"
        sed -n '/^affected /p' "$c/$edit.comparison" > "$c/$edit.closure"
        printf 'changed crate-chain:%s\n' "$changed" > "$c/$edit.expected-changed"
        printf 'affected crate-chain:%s\n' "$@" > "$c/$edit.expected-closure"
        check "$edit: only crate-chain:$changed has different entry bytes" \
            same "$c/$edit.expected-changed" "$c/$edit.changed"
        check "$edit: summary edges give the expected dependent closure" \
            same "$c/$edit.expected-closure" "$c/$edit.closure"
        engine "affected-$edit" affected --config "$c/config" --base "$c/ws" --head "$head"
        check "$edit: workspace affected succeeds" status "affected-$edit" 0
        check "$edit: dependent closure equals affected on the workspaces" \
            same "$c/$edit.closure" "$c/affected-$edit.out"
    done

    # A build file can also be an ordinary source when a target selects it.
    mkdir -p "$c/self-base/foundation/self"
    cat > "$c/self-base/foundation/self/build.sexp" <<'EOF'
(ns build {:project "self" :product "self"}
  (:require [build.core :refer [deftarget glob]] [build.rust :refer [rust-library]]))
(deftarget source
  (rust-library {:edition "2024" :optimize "0" :crate "self_source"
                 :flags [] :features [] :cfgs [] :root "lib.rs"
                 :srcs ["lib.rs" (glob "*.sexp")] :links []}))
EOF
    printf '// crate root\n' > "$c/self-base/foundation/self/lib.rs"
    cp -pR "$c/self-base" "$c/self-head"
    printf '\n; comment-only edit\n' >> "$c/self-head/foundation/self/build.sexp"
    for version in base head; do
        engine "self-$version-bundle" evaluate --config "$c/config" \
            --workspace "$c/self-$version" --emit "$c/self-$version.bundle"
        check "self-$version: evaluates" status "self-$version-bundle" 0
        summarize_workspace "self-$version" "$c/self-$version"
        check "self-$version: summarizes" status "self-$version" 0
    done
    check 'comment in the selected build file leaves declaration bytes unchanged' \
        same "$c/self-base.bundle" "$c/self-head.bundle"
    if perl "$here/decode-summary.pl" "$c/self-base.summary" "$c/self-head.summary" > "$c/self.comparison"; then
        pass 'independently decode and compare summaries with a selected build file'
    else
        fail 'independently decode and compare summaries with a selected build file'
    fi
    check 'comment in the selected build file changes the summary entry' \
        grep -qxF 'changed self:source' "$c/self.comparison"
    printf 'build.sexp\nlib.rs\n' > "$c/self.expected-inputs"
    for version in base head; do
        if perl "$here/decode-summary.pl" --inputs self:source "$c/self-$version.summary" > "$c/self-$version.inputs"; then
            pass "self-$version: decode the selected inputs"
        else
            fail "self-$version: decode the selected inputs"
        fi
        check "self-$version: summary lists build.sexp and lib.rs" \
            same "$c/self.expected-inputs" "$c/self-$version.inputs"
    done

    printf 'existing data\n' > "$c/existing.expected"
    cp "$c/existing.expected" "$c/existing.summary"
    summarize_workspace existing "$c/ws"
    check 'existing emit file: exit status 2' status existing 2
    check 'existing emit file: usage error' error existing usage
    check 'existing emit file is preserved' same "$c/existing.expected" "$c/existing.summary"

    for invalid in unknown-dependency cycle missing-input; do
        head=$c/ws-$invalid
        cp -pR "$c/ws" "$head"
        head_package=$head/foundation/crate-chain
        case "$invalid" in
            unknown-dependency) sed -i 's/:links \[\]/:links ["crate-chain:unknown"]/' "$head_package/build.sexp" ;;
            cycle) sed -i 's/:links \[\]/:links ["crate-chain:b"]/' "$head_package/build.sexp" ;;
            missing-input) mv "$head_package/b.rs" "$c/missing-input.rs" ;;
        esac
        summary_refusal "$invalid" "$head" 1 graph
    done
    for limit in time memory; do
        config "$c/config" "$root/launcher-a" "omit-$limit"
        summary_refusal "no-$limit" "$c/ws" 1 evaluation-limit-missing
        check "no-$limit: diagnostic names the missing limits" \
            diagnostic "no-$limit" 'error evaluation-limit-missing configuration requires every evaluation limit'
    done
    summarize_bundle_exports
    summarize_repository_implementations
}

summarize_repository_implementations() {
    start_without_store summarize-implementations store
    summarize_workspace repository "$c/ws"
    check 'repository graph summarizes' status repository 0
    check 'every repository target records its backend implementation identity' \
        perl "$here/decode-summary.pl" --check-implementations "$c/repository.summary"
    engine repository-declarations evaluate --config "$c/config" --workspace "$c/ws" \
        --emit "$c/repository.bundle"
    check 'repository declarations evaluate' status repository-declarations 0
    check 'repository summary contains exactly the normalized rules and declared fields' \
        perl "$here/decode-summary.pl" --check-declarations "$c/repository.bundle" "$c/repository.summary"
}

summarize_bundle_exports() {
    start_without_store summarize-bundle-exports
    mkdir -p "$c/ws/foundation/p"
    printf '/* exported header */\n' > "$c/ws/foundation/p/header.h"
    for exports in valid unknown duplicate; do
        # formats.md: a version 4 bundle of one package. Only the export list varies.
        perl -e '
            use strict; use warnings;
            binmode STDOUT;
            sub text { pack("V/a*", $_[0]) }
            sub value { pack("C", $_[0]) . text($_[1]) }
            my $mode = shift;
            my @names = $mode eq "unknown" ? ("y") : $mode eq "duplicate" ? ("x", "x") : ("x");
            my $target = text("files") . text("x") . pack("V", 3)
                . text("kind") . value(2, "c-header")
                . text("role") . value(1, "header")
                . text("srcs") . pack("CV", 4, 1) . value(1, "header.h");
            my $set = "HBLD\x01\x04" . text("p") . text("p") . pack("V", 1) . $target
                . pack("V", scalar @names) . join("", map { text($_) . pack("C", 2) } @names);
            print "HBLD\x02\x04", pack("V", 1), text("foundation/p"), pack("V", length($set)), $set;
        ' "$exports" > "$c/$exports.bundle"
        summarize_workspace "$exports" "$c/ws" --declarations "$c/$exports.bundle"
        if [ "$exports" = valid ]; then
            check 'valid hand-encoded bundle summarizes' status valid 0
            check 'valid hand-encoded bundle emits a summary' test -s "$c/valid.summary"
        else
            check "$exports export: summarize fails" status "$exports" 1
            check "$exports export: graph error" error "$exports" graph
            check "$exports export: no summary emitted" test ! -e "$c/$exports.summary"
        fi
    done
}

# ---------------------------------------------------------------- common language
case_common_config() {
    start_without_store common-config producer
    cp "$c/config" "$c/valid"
    for problem in version-2 no-depth no-library relative-project missing-project inside-workspace; do
        cp "$c/valid" "$c/config"
        expected_status=2
        case "$problem" in
            version-2)
                sed -i '1s/3$/2/' "$c/config"
                expected="error config $c/config: malformed or duplicate line 1" ;;
            no-depth)
                sed -i '/^eval-depth-limit /d' "$c/config"
                expected_status=1
                expected='error evaluation-limit-missing configuration requires every evaluation limit' ;;
            no-library)
                sed -i '/^language-library /d' "$c/config"
                expected="error config $c/config: missing language-library" ;;
            relative-project)
                printf 'namespace-project system/extra\n' >> "$c/config"
                expected="error config $c/config: malformed or duplicate line $(wc -l < "$c/config")" ;;
            missing-project)
                printf 'namespace-project %s/system/missing\n' "$c" >> "$c/config"
                expected_status=1
                expected="error graph $c/system/missing: No such file or directory" ;;
            inside-workspace)
                mkdir -p "$c/ws/system/extra"
                printf 'namespace-project %s/ws/system/extra\n' "$c" >> "$c/config"
                expected_status=1
                expected="error graph $c/ws/system/extra: external project inside the workspace" ;;
        esac
        engine "$problem" evaluate --config "$c/config" --workspace "$c/ws" --emit "$c/$problem.bundle"
        check "$problem: exit status $expected_status" status "$problem" "$expected_status"
        check "$problem: configuration diagnostic" diagnostic "$problem" "$expected"
        check "$problem: no bundle emitted" test ! -e "$c/$problem.bundle"
    done

    cp "$c/valid" "$c/config"
    engine absolute plan --config "$c/config" --workspace "$c/ws" --scratch "$c/scratch" \
        --emit-actions "$c/absolute.actions" chain:other
    check 'absolute language library: planning succeeds' status absolute 0
    library=$c/ws/foundation/sexp-lang
    mkdir "$library"
    cp -R "$repo/foundation/sexp-lang/modules" "$library/"
    printf '(ns build {:project "sexp-lang" :product "sexp-lang"})\n' > "$library/build.sexp"
    sed -i 's|^language-library .*|language-library foundation/sexp-lang|' "$c/config"
    engine relative plan --config "$c/config" --workspace "$c/ws" --scratch "$c/scratch" \
        --emit-actions "$c/relative.actions" chain:other
    check 'relative language library: planning succeeds' status relative 0
    check 'same action keys with the library inside or outside the workspace' same "$c/absolute.out" "$c/relative.out"
    check 'same action bytes with the library inside or outside the workspace' same \
        "$c/absolute.actions/chain/other/compile.action" "$c/relative.actions/chain/other/compile.action"
}

# Each refusal starts with an empty store and a missing index. Build's trace check
# also compares the independently counted launcher invocations.
no_index_entries() {
    [ ! -e "$c/index/entries" ] || [ -z "$(find "$c/index/entries" -type f -print)" ]
}

refused_build() { # TAG LABEL
    build "$1" "$2"
    check "$1: build fails" status "$1" 1
    check "$1: no trace line" test ! -s "$c/traces/$1.trace"
    check "$1: no index entry" no_index_entries
    check "$1: nothing stored" test -z "$(find "$c/store/objects" -type f -print)"
    check "$1: no build report" test ! -s "$c/$1.out"
    check "$1: nothing restored" noout "$1"
}

case_common_imports() {
    for problem in higher-layer hidden-namespace private-name import-cycle; do
        start "common-$problem" producer
        client=$c/ws/system/client
        provider_layer=system
        [ "$problem" != higher-layer ] || provider_layer=infrastructure
        provider=$c/ws/$provider_layer/provider
        mkdir -p "$client" "$provider/modules"
        printf '(ns build {:project "provider" :product "bench"})\n' > "$provider/build.sexp"
        printf '(ns build {:project "client" :product "client"}\n' > "$client/build.sexp"
        location=$client/build.sexp:2:13
        code=evaluation-load
        case "$problem" in
            higher-layer)
                printf '(ns bench.api {:export :public})\n' > "$provider/modules/api.sexp"
                expected='namespace bench.api cannot be required from build: bench.api is in layer infrastructure, above what project client in system may require'
                ;;
            hidden-namespace)
                printf '(ns bench.api)\n' > "$provider/modules/api.sexp"
                expected='namespace bench.api cannot be required from build: bench.api is private to project provider'
                ;;
            private-name)
                printf '(ns bench.api {:export :public})\n(def ^:private secret 1)\n' > "$provider/modules/api.sexp"
                printf '  (:require [bench.api :refer [secret]]))\n' >> "$client/build.sexp"
                code=evaluation-analysis
                location=$client/build.sexp:2:32
                expected='secret is private to bench.api'
                ;;
            import-cycle)
                printf '(ns bench.api {:export :public}\n  (:require [bench.middle]))\n' > "$provider/modules/api.sexp"
                printf '(ns bench.middle\n  (:require [bench.api]))\n' > "$provider/modules/middle.sexp"
                location=$provider/modules/middle.sexp:2:13
                expected='cyclic require: bench.api -> bench.middle -> bench.api'
                ;;
        esac
        if [ "$problem" != private-name ]; then
            printf '  (:require [bench.api]))\n' >> "$client/build.sexp"
        fi

        # A valid independent target is requested; the invalid workspace still executes nothing.
        refused_build "$problem" chain:other
        check "$problem: located diagnostic" diagnostic "$problem" "error $code $location: $expected"
    done

    start common-artifact-cycle crate-chain
    sed -i '/^(deftarget a$/,/^$/s/:links \[\]/:links ["crate-chain:b"]/' \
        "$c/ws/foundation/crate-chain/build.sexp"
    refused_build artifact-cycle crate-chain:a
    check 'artifact cycle is a graph error' diagnostic artifact-cycle 'error graph cycle in target graph'
}

case_common_library_error() {
    start common-library-error producer
    client=$c/ws/system/client
    provider=$c/ws/system/provider
    mkdir -p "$client" "$provider/modules"
    printf '(ns build {:project "provider" :product "bench"})\n' > "$provider/build.sexp"
    cat > "$client/build.sexp" <<'EOF'
(ns build {:project "client" :product "client"}
  (:require [bench.middle]))
EOF
    cat > "$provider/modules/middle.sexp" <<'EOF'
(ns bench.middle {:export :public}
  (:require [bench.leaf]))
EOF
    cat > "$provider/modules/leaf.sexp" <<'EOF'
(ns bench.leaf)
(def ^:macro fail-now (fn* [] `(first 42)))
(def fail (fn* fail [] (fail-now)))
(fail)
EOF
    leaf=$provider/modules/leaf.sexp
    cat > "$c/expected.err" <<EOF
error evaluation-runtime $leaf:2:32: first: argument 1: expected a sequence, got integer
  in first ($leaf:2:32)
  expanding fail-now ($leaf:3:24)
  in fail ($leaf:4:1)
  required by bench.middle ($provider/modules/middle.sexp:2:13)
  required by build ($client/build.sexp:2:13)
  evaluating $client/build.sexp
EOF
    engine library-eval evaluate --config "$c/config" --workspace "$c/ws" --emit "$c/library.bundle"
    check 'library error: evaluate fails' status library-eval 1
    check 'library error: no bundle, even with an earlier valid package' test ! -e "$c/library.bundle"
    check 'evaluate locates the error and gives the full chain' same "$c/expected.err" "$c/library-eval.err"
    refused_build library-build chain:other
    check 'build reports the same error and chain' same "$c/expected.err" "$c/library-build.err"
}

case_common_catalog() {
    start common-catalog producer
    catalog=$c/ws/toolchains.sexp
    engine plain plan --config "$c/config" --workspace "$c/ws" --scratch "$c/scratch" \
        --emit-actions "$c/plain.actions" chain:other
    check 'plain catalog: planning succeeds' status plain 0
    {
        printf '; catalog comments do not contribute to the toolchain identity\n'
        printf '#_ (ignored symbol)\n'
        fixture_catalog
        printf '; after the catalog forms\n'
    } > "$catalog"
    engine commented plan --config "$c/config" --workspace "$c/ws" --scratch "$c/scratch" \
        --emit-actions "$c/commented.actions" chain:other
    check 'catalog with comments and symbols: planning succeeds' status commented 0
    check 'comments leave the action key unchanged' same "$c/plain.out" "$c/commented.out"
    check 'comments leave the action bytes unchanged' same \
        "$c/plain.actions/chain/other/compile.action" "$c/commented.actions/chain/other/compile.action"

    for problem in quote wrong-header unclosed; do
        fixture_catalog > "$catalog"
        case "$problem" in
            quote)
                printf "'(toolchain rust)\n" >> "$catalog"
                expected='5:1: not a data value: quote' ;;
            wrong-header)
                sed -i '1s/catalog 2/catalog 3/' "$catalog"
                expected='1:1: expected (toolchain-catalog 2) as the first form' ;;
            unclosed)
                printf '(toolchain rust\n' >> "$catalog"
                expected='5:1: unexpected end of input: unclosed ( opened here' ;;
        esac
        refused_build "$problem" chain:other
        check "$problem: located catalog diagnostic" diagnostic "$problem" "error toolchain $catalog:$expected"
    done

    fixture_catalog > "$catalog"
    client=$c/ws/system/client
    mkdir -p "$client"
    cat > "$client/build.sexp" <<'EOF'
(ns build {:project "client" :product "client"}
  (:require [client.toolchains]))
EOF
    refused_build catalog-require chain:other
    check 'no namespace resolves to the workspace catalog' diagnostic catalog-require \
        "error evaluation-load $client/build.sexp:2:13: namespace client.toolchains cannot be found: no project of product client has modules/toolchains.sexp"
}

case_common_catalog_validation() {
    start common-catalog-budget producer
    catalog=$c/ws/toolchains.sexp
    config "$c/config" "$root/launcher-a" none 60000 2097152
    # 40,000 one-byte segments plus separators give 79,999 bytes. The first
    # path charge alone is 3,199,960 bytes, more than the whole 2 MiB budget.
    long_member=$(perl -e 'print "a/" x 39_999, "z"')
    {
        fixture_catalog
        printf '#_ "%s"\n' "$long_member"
        printf '(component later (members) (pins) (extra))\n'
    } > "$catalog"
    refused_build discarded chain:other
    check 'the reader can read the long string and reach the later invalid form' \
        grep -Fq "error toolchain $catalog:6:" "$c/discarded.err"
    {
        fixture_catalog
        printf '(component unused (members (file "%s")) (pins))\n' "$long_member"
        printf '(component later (members) (pins) (extra))\n'
    } > "$catalog"
    refused_build charged chain:other
    check 'path work in an unused component exceeds memory before the later form is refused' diagnostic charged \
        "error toolchain $catalog: reading the catalog exceeded its memory limit"

    start common-catalog-locations producer
    catalog=$c/ws/toolchains.sexp
    for form in keyword boolean nil integer string symbol; do
        location=5:1
        case "$form" in
            keyword) token=:bad ;;
            boolean) token=false ;;
            nil) token=nil ;;
            integer) token=42 ;;
            string) token='"bad"' ;;
            symbol) token=Bad; location=6:4 ;;
        esac
        {
            fixture_catalog
            printf '(component\n   %s\n   (members)\n   (pins))\n' "$token"
        } > "$catalog"
        refused_build "$form" chain:other
        check "invalid component name ($form) is refused at $location" \
            grep -Fq "error toolchain $catalog:$location: " "$c/$form.err"
    done
}

case_common_native() {
    for problem in unregistered-namespace unregistered-rule; do
        start "common-$problem" producer
        client=$c/ws/system/client
        mkdir -p "$client"
        case "$problem" in
            unregistered-namespace)
                cat > "$client/build.sexp" <<'EOF'
(ns build {:project "client" :product "client"}
  (:require [build.unregistered-native]))
EOF
                expected="error evaluation-load $client/build.sexp:2:13: namespace build.unregistered-native cannot be found: no project of product build has modules/unregistered-native.sexp"
                ;;
            unregistered-rule)
                cat > "$client/build.sexp" <<'EOF'
(ns build {:project "client" :product "client"}
  (:require [build.native :as native]))
(native/unregistered-rule {})
EOF
                expected="error evaluation-analysis $client/build.sexp:3:2: unresolved symbol: native/unregistered-rule"
                ;;
        esac
        refused_build "$problem" chain:other
        check "$problem: located diagnostic" diagnostic "$problem" "$expected"
    done
}

case_common_targets() {
    start common-targets
    package=$c/ws/foundation/equal
    mkdir -p "$package"
    printf 'pub fn witness() {}\n' > "$package/same.rs"
    cat > "$package/build.sexp" <<'EOF'
(ns build {:project "equal" :product "equal"}
  (:require [build.core :refer [deftarget]]
            [build.rust :refer [rust-library]]
            [build.native :as native]))
(def shared
  (rust-library {:edition "2024" :optimize "0" :crate "same" :flags []
                 :features [] :cfgs [] :root "same.rs" :srcs ["same.rs"] :links []}))
(deftarget alpha shared)
(deftarget beta shared)
EOF
    engine equal-plan plan --config "$c/config" --workspace "$c/ws" --scratch "$c/scratch" \
        --emit-actions "$c/equal.actions" --product equal
    check 'equal fields: planning succeeds' status equal-plan 0
    check 'equal fields: plan contains alpha' verb equal-plan action equal:alpha
    check 'equal fields: plan contains beta' verb equal-plan action equal:beta
    check 'equal fields: both labels have the same compile action bytes' same \
        "$c/equal.actions/equal/alpha/compile.action" "$c/equal.actions/equal/beta/compile.action"
    summarize_workspace equal "$c/ws"
    check 'equal fields: summarizing succeeds' status equal 0
    printf 'same.rs\n' > "$c/expected-inputs"
    for name in alpha beta; do
        if perl "$here/decode-summary.pl" --inputs "equal:$name" "$c/equal.summary" > "$c/$name.inputs"; then
            check "equal fields: summary records equal:$name with its input" same "$c/expected-inputs" "$c/$name.inputs"
        else
            fail "equal fields: decode summary entry equal:$name"
        fi
    done

    cp "$package/build.sexp" "$c/valid"
    link_target consumer rust-library same.rs shared >> "$package/build.sexp"
    refused_build unnamed-target equal:alpha
    check 'a rule refuses an unnamed target value' diagnostic unnamed-target \
        "error evaluation-invalid $package/build.sexp:11:3: rust-library: field :links: a target value that deftarget has not named cannot be referenced"

    cp "$c/valid" "$package/build.sexp"
    printf '(def ghost (native/target "ghost" shared))\n' >> "$package/build.sexp"
    link_target consumer rust-library same.rs ghost >> "$package/build.sexp"
    refused_build unbound-target equal:alpha
    check 'collection refuses a named value that no deftarget binds' diagnostic unbound-target \
        "error evaluation-invalid $package/build.sexp:11:12: consumer references the target value ghost, which no deftarget of this build file binds"

    cp "$c/valid" "$package/build.sexp"
    printf '(deftarget ^{:export :private} private-export shared)\n' >> "$package/build.sexp"
    refused_build invalid-export equal:alpha
    check 'collection requires product or public export metadata' diagnostic invalid-export \
        "error evaluation-invalid $package/build.sexp:10:32: private-export: :export must be :product or :public"
}

case_common_watch() {
    start common-watch producer
    external=$c/external/system/conventions
    mkdir -p "$external/modules"
    printf '(ns build {:project "conventions" :product "conventions"})\n' > "$external/build.sexp"
    module=$external/modules/options.sexp
    printf '(ns conventions.options {:export :public})\n(def flags [])\n' > "$module"
    manifest=$c/ws/foundation/chain/build.sexp
    sed -i -e '/\[build\.rust /s/))$/\n            [conventions.options :as options]))/' \
        -e '/^(deftarget other$/,$s/:flags \[\]/:flags options\/flags/' "$manifest"
    mutating_launcher "$module" '; changed by the compiler launcher'
    printf 'namespace-project %s\n' "$external" >> "$c/config"

    engine before plan --config "$c/config" --workspace "$c/ws" --scratch "$c/scratch" \
        --emit-actions "$c/before.actions" chain:other
    check 'external library: plan succeeds' status before 0
    planned=$(key before action chain:other)
    check 'external library: action key known before the change' test -n "$planned"
    build changed chain:other
    check 'external library was edited during the action' grep -qxF '; changed by the compiler launcher' "$module"
    check 'external library edit: build fails' status changed 1
    check 'external library edit: inputs-changed' error changed inputs-changed
    check 'external library edit: provisional result rejected under the planned key' \
        test "$(key changed rejected chain:other)" = "$planned"
    check 'external library edit: nothing indexed' no_index_entries
    check 'external library edit: nothing restored' noout changed
    build stable chain:other
    check 'external library stable after the edit: retry succeeds' status stable 0
    check 'comment-only edit: retry executes under the original key' line stable "executed chain:other compile $planned"
}

case_common_external_candidate() {
    start common-external-candidate producer
    provider=$c/external/system/provider
    alternate=$c/external/system/alternate
    mkdir -p "$provider/modules"
    printf '(ns build {:project "provider" :product "conventions"})\n' > "$provider/build.sexp"
    printf '(ns conventions.options {:export :public})\n(def flags [])\n' > "$provider/modules/options.sexp"
    manifest=$c/ws/foundation/chain/build.sexp
    sed -i -e '/\[build\.rust /s/))$/\n            [conventions.options :as options]))/' \
        -e '/^(deftarget other$/,$s/:flags \[\]/:flags options\/flags/' "$manifest"
    candidate=$alternate/modules/options.sexp
    mutating_launcher "$candidate" '(ns conventions.options {:export :public}) (def flags [])'
    printf 'namespace-project %s\n' "$provider" "$alternate" >> "$c/config"

    # The launcher can synchronize an edit during the first action, not an edit before indexing.
    # Check the absent directory's refusal, then create the directory before the second command.
    refused_build missing-project chain:other
    check 'missing directory is refused by the index' diagnostic missing-project \
        "error graph $alternate: No such file or directory"

    mkdir -p "$alternate/modules"
    printf '(ns build {:project "alternate" :product "conventions"})\n' > "$alternate/build.sexp"
    engine before plan --config "$c/config" --workspace "$c/ws" --scratch "$c/scratch" \
        --emit-actions "$c/before.actions" chain:other
    check 'the sole existing namespace provider can be used' status before 0
    planned=$(key before action chain:other)
    check 'the fixture has a known action key' test -n "$planned"
    build appeared chain:other
    check 'second external candidate was created during the action' test -s "$candidate"
    check 'candidate appearance reports inputs-changed' error appeared inputs-changed
    check_rejected_attempt appeared chain:other "$planned"
    engine after plan --config "$c/config" --workspace "$c/ws" --scratch "$c/scratch" \
        --emit-actions "$c/after.actions" chain:other
    check 'the new candidate makes the require ambiguous' diagnostic after \
        "error evaluation-load $manifest:5:13: namespace conventions.options cannot be found: modules/options.sexp is in projects alternate and provider of product conventions"
}

case_common_language() {
    case_common_config
    case_common_imports
    case_common_library_error
    case_common_catalog
    case_common_catalog_validation
    case_common_native
    case_common_targets
    case_common_watch
    case_common_external_candidate
}

compare_summaries() ( # TAG BASE HEAD [OPTIONS...]
    comparison_tag=$1 comparison_base=$2 comparison_head=$3
    shift 3
    # Neither a workspace nor an inherited configuration is needed.
    cd "$c/empty"
    comparison_status=0
    env -i "$engine" affected --base-summary "$comparison_base" --head-summary "$comparison_head" "$@" \
        > "$c/$comparison_tag.out" 2> "$c/$comparison_tag.err" < /dev/null || comparison_status=$?
    printf '%s\n' "$comparison_status" > "$c/$comparison_tag.status"
)

affected_transitive_convention() {
    start affected-transitive-convention
    library=foundation/convention-library
    mkdir -p "$c/empty" "$c/ws/$library/modules" "$c/ws/foundation/convention-user"
    cat > "$c/ws/$library/build.sexp" <<'EOF'
(ns build {:project "convention-library" :product "convention"})
EOF
    cat > "$c/ws/$library/modules/shared.sexp" <<'EOF'
(ns convention.shared {:export :product}
  (:require [convention.options :refer [settings]]))
(def shared-fields settings)
EOF
    cat > "$c/ws/$library/modules/options.sexp" <<'EOF'
(ns convention.options)
(def settings {:cfgs []})
EOF
    user=$c/ws/foundation/convention-user
    cat > "$user/build.sexp" <<'EOF'
(ns build {:project "convention-user" :product "convention"}
  (:require [build.core :refer [deftarget]]
            [build.rust :refer [rust-library]]
            [convention.shared :refer [shared-fields]]))
(def library-fields
  {:edition "2024" :optimize "0" :flags [] :features [] :links []
   :root "value.rs" :srcs ["value.rs"]})
(deftarget alpha
  (rust-library (merge library-fields shared-fields {:crate "alpha"})))
(deftarget beta
  (rust-library (merge library-fields shared-fields {:crate "beta"})))
(deftarget dependent
  (rust-library (merge library-fields
    {:crate "dependent" :cfgs [] :root "dependent.rs" :srcs ["dependent.rs"] :links [alpha]})))
(deftarget unrelated
  (rust-library (merge library-fields {:crate "unrelated" :cfgs []})))
EOF
    cat > "$user/value.rs" <<'EOF'
pub const VALUE: u8 = if cfg!(changed) { 2 } else { 1 };
EOF
    printf 'pub const VALUE: u8 = alpha::VALUE;\n' > "$user/dependent.rs"

    cat > "$c/field.expected-diff" <<'EOF'
changed convention-user:alpha
changed convention-user:beta
declared convention-user:alpha
declared convention-user:beta
affected convention-user:alpha
affected convention-user:beta
affected convention-user:dependent
EOF
    # Each rust-library has one compile. The changed cfg alters both users'
    # rlibs; dependent consumes the new alpha rlib. Unrelated has the old key.
    printf 'convention-user:%s compile\n' alpha beta dependent > "$c/field.expected-actions"
    printf 'convention-user:%s compile\n' alpha beta dependent unrelated > "$c/base.expected-actions"
    : > "$c/comment.expected-diff"
    : > "$c/comment.expected-actions"

    for version in base field comment; do
        module=$c/ws/$library/modules/options.sexp
        case "$version" in
            field) sed -i 's/:cfgs \[\]/:cfgs ["changed"]/' "$module" ;;
            comment) printf '; unchanged convention\n' >> "$module" ;;
        esac
        cp -pR "$c/ws" "$c/ws-$version"
        engine "bundle-$version" evaluate --config "$c/config" --workspace "$c/ws" --emit "$c/$version.bundle"
        check "$version: evaluate emits a declaration bundle" status "bundle-$version" 0
        summarize_workspace "$version" "$c/ws" --declarations "$c/$version.bundle"
        check "$version: summarize resolves the declaration bundle" status "$version" 0
        summarize_workspace "workspace-$version" "$c/ws"
        check "$version: summarize evaluates the workspace" status "workspace-$version" 0
        check "$version: bundle and workspace summaries match" same "$c/$version.summary" "$c/workspace-$version.summary"
        if [ "$version" != base ]; then
            record_command "decoded-$version" perl "$here/decode-summary.pl" \
                "$c/$previous.summary" "$c/$version.summary"
            check "$version: independently decode and compare summaries" status "decoded-$version" 0
            check "$version: exact declaration changes and dependent closure" \
                same "$c/$version.expected-diff" "$c/decoded-$version.out"
            sed -n '/^affected /p' "$c/$version.expected-diff" > "$c/$version.expected-affected"
            engine "affected-$version" affected --config "$c/config" --base "$c/ws-$previous" --head "$c/ws-$version"
            compare_summaries "summary-$version" "$c/$previous.summary" "$c/$version.summary"
            check "$version: workspace affected succeeds" status "affected-$version" 0
            check "$version: summary affected succeeds" status "summary-$version" 0
            check "$version: workspace affected is exact" same "$c/$version.expected-affected" "$c/affected-$version.out"
            check "$version: summary affected is exact" same "$c/$version.expected-affected" "$c/summary-$version.out"
        fi
        build "build-$version" --product convention
        check "$version: build succeeds" status "build-$version" 0
        awk '$1 == "executed" { print $2, $3 }' "$c/build-$version.out" | sort > "$c/$version.executed"
        check "$version: build executes the exact expected actions" same "$c/$version.expected-actions" "$c/$version.executed"
        previous=$version
    done
    check 'comment: declaration bundle is byte-identical' same "$c/field.bundle" "$c/comment.bundle"
    check 'comment: graph summary is byte-identical' same "$c/field.summary" "$c/comment.summary"
}

case_affected_summary() {
    start_without_store affected-summary crate-chain producer
    mkdir "$c/empty"
    package=$c/ws/foundation/crate-chain
    mkdir "$package/extras" "$package/modules"
    printf '// initial glob match\n' > "$package/extras/initial.rs"
    printf '(ns crate-chain.options)\n(def optimize "0")\n' > "$package/modules/options.sexp"
    sed -i -e 's/:refer \[deftarget\]/:refer [deftarget glob]/' \
        -e '/\[build\.rust /s/))$/ [crate-chain.options :as options]))/' \
        -e 's@:srcs \["b.rs"\]@:srcs ["b.rs" (glob "extras/*.rs")]@' \
        -e '/^(deftarget c$/,/^$/s/:optimize "0"/:optimize options\/optimize/' "$package/build.sexp"
    summarize_workspace base "$c/ws"
    check 'base workspace summarizes' status base 0
    printf 'affected crate-chain:app\naffected crate-chain:b\naffected crate-chain:c\naffected crate-chain:test\n' > "$c/through-b"
    printf 'affected crate-chain:app\naffected crate-chain:c\n' > "$c/through-c"
    : > "$c/unchanged"
    for edit in bytes executable glob declaration module comment; do
        head=$c/ws-$edit
        cp -pR "$c/ws" "$head"
        p=$head/foundation/crate-chain
        expected=through-b
        case "$edit" in
            bytes) printf '// different bytes\n' >> "$p/b.rs" ;;
            executable) chmod u+x "$p/b.rs" ;;
            glob) printf '// new glob match\n' > "$p/extras/new.rs" ;;
            declaration)
                sed -i 's/:optimize options\/optimize/:optimize "1"/' "$p/build.sexp"
                expected=through-c ;;
            module) sed -i 's/"0"/"1"/' "$p/modules/options.sexp"; expected=through-c ;;
            comment) printf '; unchanged convention\n' >> "$p/modules/options.sexp"; expected=unchanged ;;
        esac
        summarize_workspace "$edit" "$head"
        check "$edit: head workspace summarizes" status "$edit" 0
        engine "workspace-$edit" affected --config "$c/config" --base "$c/ws" --head "$head"
        compare_summaries "summary-$edit" "$c/base.summary" "$c/$edit.summary"
        check "$edit: workspace comparison succeeds" status "workspace-$edit" 0
        check "$edit: isolated summary comparison succeeds" status "summary-$edit" 0
        check "$edit: summary and workspace comparisons agree" same "$c/summary-$edit.out" "$c/workspace-$edit.out"
        check "$edit: comparison gives the expected affected closure" same "$c/$expected" "$c/summary-$edit.out"
    done
    for product in crate-chain chain; do
        compare_summaries "product-$product" "$c/base.summary" "$c/module.summary" --product "$product"
        check "$product: product filter succeeds" status "product-$product" 0
        expected=unchanged
        [ "$product" != crate-chain ] || expected=through-c
        check "$product: only selected product is reported" same "$c/$expected" "$c/product-$product.out"
    done
    compare_summaries unknown "$c/base.summary" "$c/module.summary" --product absent
    check 'unknown product fails' status unknown 1
    check 'unknown product is a graph error' diagnostic unknown 'error graph unknown product absent'
    check 'unknown product emits nothing' test ! -s "$c/unknown.out"

    perl "$here/decode-summary.pl" --implementation crate-chain:b 'rust 99' \
        "$c/base.summary" > "$c/implementation.summary"
    compare_summaries implementation "$c/base.summary" "$c/implementation.summary"
    check 'a changed implementation identity is valid' status implementation 0
    check 'an implementation change affects the target and its consumers' same "$c/through-b" "$c/implementation.out"

    # Version 37 has a valid project table and a deliberately unreadable tail.
    perl -e '
        sub text { pack("V/a*", $_[0]) }
        print "HBLD\x06\x25", pack("V", 1), text("retired"), text("chain"),
              pack("V", 1), text("old"), "\xff";
    ' > "$c/foreign.summary"
    for side in base head; do
        case "$side" in
            base) base=$c/foreign.summary head=$c/base.summary; reason='37 1' ;;
            head) base=$c/base.summary head=$c/foreign.summary; reason='1 37' ;;
        esac
        {
            printf 'reason summary-format %s\n' "$reason"
            printf 'affected %s\n' chain:app chain:gen chain:other crate-chain:a crate-chain:app \
                crate-chain:b crate-chain:c crate-chain:test retired:old
        } > "$c/foreign-all.expected"
        {
            printf 'reason summary-format %s\n' "$reason"
            printf 'affected %s\n' chain:app chain:gen chain:other retired:old
        } > "$c/foreign-product.expected"
        compare_summaries "foreign-$side" "$base" "$head"
        check "foreign $side: succeeds" status "foreign-$side" 0
        check "foreign $side: reports the reason then both sets" same "$c/foreign-all.expected" "$c/foreign-$side.out"
        compare_summaries "foreign-$side-product" "$base" "$head" --product chain
        check "foreign $side: filtered comparison succeeds" status "foreign-$side-product" 0
        check "foreign $side: filter keeps matching labels from both summaries" \
            same "$c/foreign-product.expected" "$c/foreign-$side-product.out"
    done

    printf 'not a summary\n' > "$c/not-summary"
    dd if="$c/base.summary" of="$c/truncated" bs=1 count=10 2>/dev/null
    for invalid in not-summary truncated absent; do
        for side in base head; do
            case "$side" in
                base) base=$c/$invalid head=$c/base.summary ;;
                head) base=$c/base.summary head=$c/$invalid ;;
            esac
            tag=$invalid-$side
            compare_summaries "$tag" "$base" "$head"
            check "$tag: fails" status "$tag" 1
            check "$tag: graph error names the refused file" grep -Fq "error graph $c/$invalid: " "$c/$tag.err"
            check "$tag: no affected report" test ! -s "$c/$tag.out"
        done
    done
    compare_summaries both-bad "$c/not-summary" "$c/absent"
    check 'the invalid base is reported before the missing head' grep -Fq "error graph $c/not-summary: " "$c/both-bad.err"

    mask=0
    while [ "$mask" -lt 32 ]; do
        set --
        [ "$((mask & 1))" -eq 0 ] || set -- "$@" --config "$c/config"
        [ "$((mask & 2))" -eq 0 ] || set -- "$@" --base "$c/ws"
        [ "$((mask & 4))" -eq 0 ] || set -- "$@" --head "$c/ws"
        [ "$((mask & 8))" -eq 0 ] || set -- "$@" --base-summary "$c/base.summary"
        [ "$((mask & 16))" -eq 0 ] || set -- "$@" --head-summary "$c/base.summary"
        case "$mask" in
            7|24) ;; # The two complete, mutually exclusive calling forms.
            *)
                engine "usage-$mask" affected "$@"
                check "option combination $mask: usage status" status "usage-$mask" 2
                check "option combination $mask: usage code" error "usage-$mask" usage ;;
        esac
        mask=$((mask + 1))
    done
    for option in base-summary head-summary product; do
        compare_summaries "duplicate-$option" "$c/base.summary" "$c/base.summary" \
            --product chain "--$option" "$c/base.summary"
        check "duplicate --$option: usage status" status "duplicate-$option" 2
        check "duplicate --$option: usage code" error "duplicate-$option" usage
    done
    for side in base head; do
        case "$side" in
            base) base=base.summary head=$c/base.summary ;;
            head) base=$c/base.summary head=base.summary ;;
        esac
        compare_summaries "relative-$side" "$base" "$head"
        check "relative $side path: usage status" status "relative-$side" 2
        check "relative $side path: usage code" error "relative-$side" usage
    done
    affected_transitive_convention
}

reader_memory_cases() {
    # 1.6 million empty names (6.4 MB), or empty export names plus their
    # visibility bytes (8 MB). Either encoded file fits under 64 MiB;
    # constructing an OCaml list of that many decoded elements does not.
    for size in small bulk; do
        count=2
        [ "$size" != bulk ] || count=1600000
        perl -e '
            sub text { pack("V/a*", $_[0]) }
            my $count = shift;
            print "HBLD\x06\x01", pack("V", 1), text("p"), text("p"),
                  pack("V", $count), pack("V", 0) x $count, pack("V", 0);
        ' "$count" > "$c/$size.summary"
        perl -e '
            sub text { pack("V/a*", $_[0]) }
            my $count = shift;
            my $set = "HBLD\x01\x04" . text("p") . text("p") . pack("V", 0)
                . pack("V", $count) . (text("missing") . "\x02") . (text("") . "\x02") x ($count - 1);
            print "HBLD\x02\x04", pack("V", 1), text("foundation/p"), pack("V", length($set)), $set;
        ' "$count" > "$c/$size.bundle"
    done
    (
        ulimit -d 65536
        for size in small bulk; do
            engine "$size-summary" affected --base-summary "$c/current.summary" --head-summary "$c/$size.summary"
            engine "$size-bundle" summarize --config "$c/config" --workspace "$c/ws" \
                --declarations "$c/$size.bundle" --emit "$c/$size-result.summary"
        done
    )
    for format in summary bundle; do
        check "$format: early refusal under 64 MiB" status "bulk-$format" 1
        check "$format: graph error names the malformed file" grep -Fq "error graph $c/bulk.$format: " "$c/bulk-$format.err"
        sed 's/bulk\./small./' "$c/bulk-$format.err" > "$c/normalized-$format.err"
        check "$format: bulk does not change the first diagnostic" same \
            "$c/small-$format.err" "$c/normalized-$format.err"
        check "$format: refusal leaves stdout empty" test ! -s "$c/bulk-$format.out"
    done
    check 'refused bundle emits no summary' test ! -e "$c/bulk-result.summary"

    (
        ulimit -d 65536
        engine foreign affected --base-summary "$c/foreign.summary" --head-summary "$c/current.summary"
    )
    check '256 MiB foreign summary under 64 MiB: succeeds' status foreign 0
    check '256 MiB foreign summary reports the format reason' same "$c/foreign.expected" "$c/foreign.out"
}

case_reader_limits() {
    start_without_store reader-limits
    printf 'HBLD\006\001\000\000\000\000\000\000\000\000' > "$c/current.summary"
    # The complete foreign summary prefix is ten bytes. Its sparse tail
    # should never be allocated or read, including through an I/O fault.
    printf 'HBLD\006\002\000\000\000\000' > "$c/foreign.summary"
    truncate -s 256M "$c/foreign.summary"
    printf 'reason summary-format 2 1\n' > "$c/foreign.expected"
    if (ulimit -d 65536 && [ "$(ulimit -d)" = 65536 ]) 2>/dev/null; then
        reader_memory_cases
    else
        echo "SKIP $case: the shell cannot set a 64 MiB data limit"
    fi
    if ! command -v strace > /dev/null; then
        echo "SKIP $case: strace is not on PATH for the foreign-summary read fault"
        return
    fi
    for attempt in 1 2; do
        record_command "fault-$attempt" strace -f -qq -e trace=read -P "$c/foreign.summary" \
            -e "inject=read:error=EIO:when=$attempt" -o "$c/fault-$attempt.trace" \
            "$engine" affected --base-summary "$c/foreign.summary" --head-summary "$c/current.summary"
    done
    check 'first-read I/O fault is injected' grep -q 'EIO .*INJECTED' "$c/fault-1.trace"
    check 'first-read I/O fault fails' status fault-1 1
    check 'first-read I/O fault names the foreign file' grep -Fq "error graph $c/foreign.summary: " "$c/fault-1.err"
    check 'a fault scheduled after the projects does not fail the comparison' status fault-2 0
    check 'an unreadable tail does not change the report' same "$c/foreign.expected" "$c/fault-2.out"
    check 'the foreign file trace reads exactly the ten-byte prefix' awk '
        /read\(/ {if ($NF !~ /^[0-9]+$/) bad = 1; bytes += $NF}
        END {exit (bad || bytes != 10)}
    ' "$c/fault-2.trace"
}

describe_checker_mutations() {
    for mutation in arity-list definition-order binary-field-type locations extra-rule extra-field edition missing-distribution; do
        cp "$reference" "$c/$mutation.md"
        cp "$c/local.out" "$c/$mutation.data"
        record_command "$mutation-control" perl "$here/check-description.pl" \
            "$c/$mutation.md" "$c/$mutation.data" "$c/ws"
        check "$mutation: checker accepts the unmutated input" status "$mutation-control" 0
        status "$mutation-control" 0 || continue

        case "$mutation" in
            arity-list)
                sed -i '1s/:arities \[1\]/:arities (1)/' "$c/$mutation.data"
                reason='native interface:' ;;
            definition-order)
                perl -pi -e 'if (/:namespace "build.c"/) {
                    s/(\{:arglists .*?\}) (\{:column .*?\})/$2 $1/ or die "missing build.c definitions";
                }' "$c/$mutation.data"
                reason='build.c definition order:' ;;
            binary-field-type)
                sed -i '/:rule "ocaml-binary"/s/:type :keyword/:type :string/' "$c/$mutation.data"
                reason='ocaml-binary :distribution schema:' ;;
            locations)
                sed -i 's/:line [0-9][0-9]*/:line 999999/g' "$c/$mutation.data"
                reason='build.c/c-test definition location:' ;;
            extra-rule)
                sed -i '/^| `c-test` |/a| `c-library` | `:srcs` |' "$c/$mutation.md"
                reason='unexpected documented rule c-library' ;;
            extra-field)
                sed -i '/^| `ocaml-binary` |/s/ |$/ `:other1` |/' "$c/$mutation.md"
                reason='ocaml-binary fields in the reference:' ;;
            edition)
                sed -i '/^| `:edition` |/s/"2024"/"2025"/' "$c/$mutation.md"
                reason='rust-binary :edition schema:' ;;
            missing-distribution)
                sed -i '/^| `:distribution` |/d' "$c/$mutation.md"
                reason='missing field description for :distribution' ;;
        esac
        if same "$reference" "$c/$mutation.md" && same "$c/local.out" "$c/$mutation.data"; then
            fail "$mutation: self-test must change the description or reference"
        else
            record_command "$mutation" perl "$here/check-description.pl" \
                "$c/$mutation.md" "$c/$mutation.data" "$c/ws"
            if status "$mutation" 0; then
                fail "$mutation: checker accepted the mutation"
            else
                check "$mutation: checker identifies the mutated fact" diagnostic "$mutation" "$reason"
            fi
        fi
    done
}

case_describe() {
    start_without_store describe store
    sed -i '/^toolchain-root /d' "$c/config"
    cp "$c/config" "$c/valid"
    printf 'not a catalog\n' > "$c/ws/toolchains.sexp"
    printf ']\n' >> "$c/ws/system/build-cli/build.sexp"
    engine local describe --config "$c/config" --workspace "$c/ws"
    check 'describe does not evaluate build file bodies or read the catalog' status local 0
    reference=$repo/system/build-engine/docs/build-files.md
    check 'canonical description matches the reference, source locations and all rule schemas' \
        perl "$here/check-description.pl" "$reference" "$c/local.out" "$c/ws"
    describe_checker_mutations

    cp -pR "$c/ws" "$c/relocated checkout"
    engine relocated describe --config "$c/config" --workspace "$c/relocated checkout"
    check 'the relocated checkout describes successfully' status relocated 0
    check 'description bytes are independent of workspace path' same "$c/local.out" "$c/relocated.out"
    mkdir "$c/empty"
    sed '/^language-library /d' "$c/valid" > "$c/external.config"
    fixture_namespaces >> "$c/external.config"
    engine external describe --config "$c/external.config" --workspace "$c/empty"
    check 'external vocabulary describes successfully' status external 0
    check 'description bytes also match with external namespace projects' same "$c/local.out" "$c/external.out"

    module=$c/ws/system/build-engine/modules/zzz.sexp
    cat > "$module" <<'EOF'
(ns build.zzz
  (:require [build]))
EOF
    engine load describe --config "$c/config" --workspace "$c/ws"
    check 'a vocabulary module is loaded without a build file context' status load 1
    printf '%s\n' "error evaluation-load $module:2:13: namespace build cannot be found: a namespace is PRODUCT.NAME" \
        "  evaluating $module" > "$c/load.expected"
    check 'the diagnostic names the failing module as the evaluation root' same "$c/load.expected" "$c/load.err"
    check 'failure in the last namespace prints no partial description' test ! -s "$c/load.out"

    for metadata in doc arglists; do
        prefix="(def ^{:$metadata (fn [] nil)} "
        printf '(ns build.zzz)\n%sbroken 0)\n' "$prefix" > "$module"
        engine "$metadata" describe --config "$c/config" --workspace "$c/ws"
        check "non-data :$metadata fails" status "$metadata" 1
        printf '%s\n' "error evaluation-invalid $module:2:$((${#prefix} + 1)): broken: :$metadata must be data" \
            "  evaluating $module" > "$c/$metadata.expected"
        check "non-data :$metadata names the definition" same "$c/$metadata.expected" "$c/$metadata.err"
        check "non-data :$metadata prints nothing" test ! -s "$c/$metadata.out"
    done
    for limit in time-limit-ms memory-limit-bytes depth-limit; do
        sed "/^eval-$limit /d" "$c/valid" > "$c/config"
        engine "$limit" describe --config "$c/config" --workspace "$c/ws"
        check "missing $limit: exit status 1" status "$limit" 1
        check "missing $limit: explicit limit diagnostic" diagnostic "$limit" \
            'error evaluation-limit-missing configuration requires every evaluation limit'
        check "missing $limit: no output" test ! -s "$c/$limit.out"
    done
}

trace_reads() { # TAG COMMAND OPTIONS...
    trace_tag=$1
    shift
    record_command "$trace_tag" env -i "$(command -v strace)" -f -qq -yy -s 4096 \
        -e trace=open,openat,openat2,creat,execve,execveat,clone,clone3,fork,vfork \
        -o "$c/$trace_tag.trace" "$engine" "$@"
}

case_evaluate_effects() {
    case=evaluate-effects
    if ! command -v strace > /dev/null; then
        echo "SKIP $case: strace is not on PATH"
        return
    fi
    start_without_store evaluate-effects store
    # Resolve exact dependency files from the trusted /bin/sh loader, not
    # from anything the engine or the workspace touched in its trace.
    env -i LD_TRACE_LOADED_OBJECTS=1 /bin/sh -c ':' > "$c/shell.loader"
    awk '$2 == "=>" && $3 ~ /^\// {print $3} $1 ~ /^\// {print $1}' \
        "$c/shell.loader" > "$c/shell-libraries"
    checker=$here/check-read-effects.pl
    bundle=$c/repository.bundle
    trace_reads evaluate evaluate --config "$c/config" --workspace "$c/ws" --emit "$bundle"
    check 'traced evaluation succeeds' status evaluate 0
    check 'evaluation emits a bundle' test -s "$c/repository.bundle"
    check 'evaluation opens only allowed paths and starts no process' \
        perl "$checker" "$c/evaluate.trace" "$c/shell-libraries" "$engine" "$c/ws" "$c/config" "$bundle"

    trace_reads describe describe --config "$c/config" --workspace "$c/ws"
    check 'traced description succeeds' status describe 0
    check 'describe opens only allowed paths, without the catalog' \
        perl "$checker" "$c/describe.trace" "$c/shell-libraries" "$engine" "$c/ws" "$c/config"

    printf 'HBLD\006\001\000\000\000\000\000\000\000\000' > "$c/base.summary"
    cp "$c/base.summary" "$c/head.summary"
    trace_reads affected affected --base-summary "$c/base.summary" --head-summary "$c/head.summary"
    check 'traced summary comparison succeeds' status affected 0
    check 'summary comparison opens only the two inputs and runtime files' \
        perl "$checker" "$c/affected.trace" "$c/shell-libraries" "$engine" - "$c/base.summary" "$c/head.summary"

    for side in inside outside; do
        case "$side" in
            inside) unrelated=$c/ws/unrelated.txt; syscall=open ;;
            outside) unrelated=$c/unrelated.txt; syscall=openat2 ;;
        esac
        : > "$unrelated"
        cp "$c/evaluate.trace" "$c/$side.trace"
        trace_pid=$(awk '$2 ~ /^execve\(/ {print $1; exit}' "$c/evaluate.trace")
        case "$syscall" in
            open) printf '%s open("%s", O_RDONLY) = 8<%s>\n' "$trace_pid" "$unrelated" "$unrelated" ;;
            openat2) printf '%s openat2(AT_FDCWD, "%s", {flags=O_RDONLY}, 24) = 8<%s>\n' \
                "$trace_pid" "$unrelated" "$unrelated" ;;
        esac >> "$c/$side.trace"
        if perl "$checker" "$c/$side.trace" "$c/shell-libraries" "$engine" "$c/ws" "$c/config" "$bundle" \
            > "$c/$side.out" 2> "$c/$side.err"; then
            fail "checker accepted an unrelated $side open"
        else
            check "checker rejects the unrelated $side open" \
                grep -qxF "unexpected opened path: $unrelated" "$c/$side.err"
        fi
    done
}

artifact_command() (
    artifact_tag=$1; omission=$2; requested_by=$3; shift 3
    for pair in "emit:$c/$artifact_tag.report" "consumer:$requested_by" \
        "trace:$c/traces/$artifact_tag.trace" "scratch:$c/scratch" "index:$c/index" \
        "store:$c/store" "workspace:$c/ws" "config:$c/config"; do
        flag=${pair%%:*}
        [ "$flag" = "$omission" ] || set -- "--$flag" "${pair#*:}" "$@"
    done
    : > "$c/traces/$artifact_tag.trace"
    engine "$artifact_tag" artifacts "$@"
)

report_refusal() {
    refusal=$1 code=$2
    status "$refusal" "$code" && test ! -e "$c/$refusal.report" &&
        test ! -L "$c/$refusal.report" && nreq "$refusal" 0
}

artifact_distribution() {
    start artifacts-distribution store
    printf 'toolchain-root ocaml %s\n' "$run" >> "$c/config"
    artifact_command first none build-cli build-cli:hlab-build
    check 'artifacts builds a cold distribution' status first 0
    if ! status first 0; then cat "$c/first.err" >&2; return 0; fi
    check 'the distribution link was executed' verb first executed build-cli:hlab-build link
    check 'artifacts has no output lines' test -z "$(grep '^output ' "$c/first.out")"
    check 'distribution report is canonical' sh -c 'perl "$1" "$2" > "$3"' sh \
        "$here/decode-artifacts.pl" "$c/first.report" "$c/first.decoded"

    artifact_command second none build-cli build-cli:hlab-build
    check 'repeating artifacts succeeds' status second 0
    check 'repeating artifacts executes nothing' nreq second 0
    check 'repeating artifacts writes identical bytes' same "$c/first.report" "$c/second.report"

    build restored build-cli:hlab-build
    check 'build restores the same target' status restored 0
    check 'artifacts leaves action keys unchanged' nreq restored 0
    awk '$1 == "executed" {print $2,$3,$4}' "$c/first.out" | LC_ALL=C sort > "$c/cold.keys"
    awk '$1 == "hit" {print $2,$3,$4}' "$c/restored.out" | LC_ALL=C sort > "$c/restored.keys"
    check 'build hits the very same keys' same "$c/cold.keys" "$c/restored.keys"

    # Hash the restored files independently; the new report is the only subject
    # of the comparison. rules.md specifies every distribution export.
    {
        printf 'consumer\tbuild-cli\ntarget\tbuild-cli:hlab-build\tocaml\tx86_64-unknown-linux-gnu\n'
        for file in hlab-build hlab-build-real ld-linux-x86-64.so.2 libc.so.6 libm.so.6; do
            restored_file="$c/restored.outdir/build-cli/hlab-build/$file"
            [ -f "$restored_file" ] || { fail "missing restored file $file"; continue; }
            role=$file
            case "$file" in
                hlab-build) kind=executable; flag=1;;
                hlab-build-real) kind='specific "ocaml" "distribution-elf"'; role=hlab-build; flag=0;;
                ld-linux-x86-64.so.2) kind='specific "ocaml" "distribution-runtime"'; flag=1;;
                libc.so.6|libm.so.6) kind='specific "ocaml" "distribution-runtime"'; flag=0;;
            esac
            reference="blob,$(wc -c < "$restored_file"),$("$store_tool" hash-blob < "$restored_file")"
            printf 'artifact\tbuild-cli:hlab-build\t"%s"\t%s\t"%s"\t-\t%s\t%s\n' "$file" "$kind" "$role" "$flag" "$reference"
            if [ "$file" = hlab-build ]; then
                printf 'beside\t"%s"\n' hlab-build-real ld-linux-x86-64.so.2 libc.so.6 libm.so.6
                printf 'capability\t"posix-shell"\t"/bin/sh"\n'
            fi
        done
    } > "$c/expected"
    check 'exactly five files with the specified kind, role, ABI, flag, restored ref and requirements' \
        diff -u "$c/expected" "$c/first.decoded"
}

artifact_emit_paths() {
    # Use the index of the successful source request as the existing instance.
    test -f "$c/index/format" || { fail 'existing index fixture is missing'; return 0; }
    ln -s "$c/index" "$c/index-link"
    ln -s "$c/store" "$c/store-link"
    printf 'kept\n' > "$c/occupied"
    ln -s "$c/occupied" "$c/occupied-link"
    cp "$c/index/format" "$c/before-index-format"
    find "$c/index" "$c/store" -printf '%y %p\n' | LC_ALL=C sort > "$c/before-emit-refusals"
    for problem in absent-index present-index store index-alias store-before-index trace-before-store \
        absent-store store-alias contains-absent-index workspace existing-file existing-symlink; do
        store=$c/store index=$c/index
        scratch=$c/$problem.scratch trace=$c/traces/$problem.trace
        case "$problem" in
            absent-index) index=$c/index-that-does-not-exist; emit=$index/format
                message="--emit $emit overlaps --index $index";;
            present-index) emit=$index/format; message="--emit $emit overlaps --index $index";;
            store) emit=$store/new-report; message="--emit $emit overlaps --store $store";;
            index-alias) emit=$c/index-link/aliased-report
                message="--emit $index/aliased-report overlaps --index $index";;
            store-before-index) index=$store; emit=$store/conflicting-report
                message="--emit $emit overlaps --store $store";;
            trace-before-store) trace=$store/trace-report; emit=$trace
                message="--emit $emit is the file of --trace";;
            absent-store) store=$c/store-that-does-not-exist; emit=$store/new-report
                message="--emit $emit overlaps --store $store";;
            store-alias) store=$c/store-link; emit=$c/store/report-behind-alias
                message="--emit $emit overlaps --store $c/store";;
            contains-absent-index) emit=$c/outer; index=$emit/index
                message="--emit $emit overlaps --index $index";;
            workspace) emit=$c/ws/report; message="$emit must lie outside the workspace";;
            existing-file) emit=$c/occupied; message="$emit already exists";;
            existing-symlink) emit=$c/occupied-link; message="$c/occupied already exists";;
        esac
        engine "$problem" artifacts --config "$c/config" --workspace "$c/ws" --store "$store" \
            --index "$index" --scratch "$scratch" --trace "$trace" --consumer artifact-reader \
            --emit "$emit" artifact-owner:alpha
        check "$problem: protected report path is a usage error" status "$problem" 2
        check "$problem: exact diagnostic and precedence" diagnostic "$problem" "error usage $message"
        check "$problem: no scratch or trace created" sh -c 'test ! -e "$1" && test ! -e "$2"' sh "$scratch" "$trace"
    done
    check 'an absent index remains absent' test ! -e "$c/index-that-does-not-exist"
    check 'an absent store and the parent of an absent index remain absent' \
        sh -c 'test ! -e "$1" && test ! -e "$2"' sh "$c/store-that-does-not-exist" "$c/outer"
    check 'no report appeared in the workspace and an occupied path kept its content' \
        sh -c 'test ! -e "$1" && test "$(cat "$2")" = kept' sh "$c/ws/report" "$c/occupied"
    find "$c/index" "$c/store" -printf '%y %p\n' | LC_ALL=C sort > "$c/after-emit-refusals"
    check 'refused report paths did not change the existing store or index' \
        sh -c 'cmp -s "$1" "$2" && cmp -s "$3" "$4"' sh \
        "$c/before-emit-refusals" "$c/after-emit-refusals" "$c/before-index-format" "$c/index/format"
}

artifact_consumer() {
    start artifacts-consumer
    mkdir -p "$c/ws/system/artifact-owner/headers" "$c/ws/system/artifact-reader" \
        "$c/ws/foundation/lower-reader"
    cat > "$c/ws/system/artifact-owner/build.sexp" <<'EOF'
(ns build {:project "artifact-owner" :product "sample"}
  (:require [build.core :refer [deftarget]] [build.files :refer [files]]))
(deftarget ^{:export :public} zeta
  (files {:kind :c-header :role "headers" :srcs ["headers/z.h" "headers/a \"é.h"]}))
(deftarget ^{:export :public} alpha
  (files {:kind :c-header :role "headers" :srcs ["headers/a \"é.h"]}))
(deftarget ^{:export :product} sibling
  (files {:kind :c-header :role "headers" :srcs ["headers/z.h"]}))
(deftarget private
  (files {:kind :c-header :role "headers" :srcs ["headers/z.h"]}))
EOF
    printf '(ns build {:project "artifact-reader" :product "sample"})\n' \
        > "$c/ws/system/artifact-reader/build.sexp"
    printf '(ns build {:project "lower-reader" :product "reader"})\n' \
        > "$c/ws/foundation/lower-reader/build.sexp"
    mkdir "$c/ws/system/other-reader"
    printf '(ns build {:project "other-reader" :product "reader-system"})\n' \
        > "$c/ws/system/other-reader/build.sexp"
    printf 'A\n' > "$c/ws/system/artifact-owner/headers/a \"é.h"
    printf 'Z\n' > "$c/ws/system/artifact-owner/headers/z.h"
    a=$("$store_tool" hash-blob < "$c/ws/system/artifact-owner/headers/a \"é.h")
    z=$("$store_tool" hash-blob < "$c/ws/system/artifact-owner/headers/z.h")
    artifact_command sorted none artifact-reader artifact-owner:zeta artifact-owner:sibling \
        artifact-owner:alpha artifact-owner:zeta
    check 'visible sources succeed with no toolchain or action' status sorted 0
    check 'source report needs no execution' nreq sorted 0
    if status sorted 0; then
        printf '%s\n' \
            "consumer	artifact-reader" \
            "target	artifact-owner:alpha	-" \
            "artifact	artifact-owner:alpha	\"a \\x22\\xc3\\xa9.h\"	specific \"c\" \"header\"	\"headers\"	\"c\"	0	blob,2,$a" \
            "target	artifact-owner:sibling	-" \
            "artifact	artifact-owner:sibling	\"z.h\"	specific \"c\" \"header\"	\"headers\"	\"c\"	0	blob,2,$z" \
            "target	artifact-owner:zeta	-" \
            "artifact	artifact-owner:zeta	\"a \\x22\\xc3\\xa9.h\"	specific \"c\" \"header\"	\"headers\"	\"c\"	0	blob,2,$a" \
            "artifact	artifact-owner:zeta	\"z.h\"	specific \"c\" \"header\"	\"headers\"	\"c\"	0	blob,2,$z" \
            > "$c/sorted.expected"
        check 'source report is canonical' sh -c 'perl "$1" "$2" > "$3"' sh \
            "$here/decode-artifacts.pl" "$c/sorted.report" "$c/sorted.decoded"
        check 'targets and artifacts are sorted, deduplicated and preserve their original names and metadata' \
            diff -u "$c/sorted.expected" "$c/sorted.decoded"
        for reference in "$a" "$z"; do
            check "reported source $reference is already in the store" \
                "$store_tool" read "$c/store" "blob,2,$reference"
        done
    else
        cat "$c/sorted.err" >&2
    fi

    artifact_emit_paths

    for problem in unknown-consumer unknown-project unknown-target private product layer first-label; do
        case "$problem" in
            unknown-consumer) by=absent; set -- artifact-owner:alpha
                message='unknown consumer project absent';;
            unknown-project) by=artifact-reader; set -- absent:alpha
                message='consumer artifact-reader: unknown project absent in absent:alpha';;
            unknown-target) by=artifact-reader; set -- artifact-owner:absent
                message='consumer artifact-reader: unknown target artifact-owner:absent';;
            private) by=artifact-reader; set -- artifact-owner:private
                message='consumer artifact-reader: dependency artifact-owner:private is not exported';;
            product) by=other-reader; set -- artifact-owner:sibling
                message='consumer other-reader: dependency artifact-owner:sibling has product visibility (sample, not reader-system)';;
            layer) by=lower-reader; set -- artifact-owner:alpha
                message='consumer lower-reader: dependency artifact-owner:alpha is in a higher layer (system/artifact-owner)';;
            first-label) by=artifact-reader; set -- artifact-owner:private absent:alpha
                message='consumer artifact-reader: unknown project absent in absent:alpha';;
        esac
        artifact_command "$problem" none "$by" "$@"
        check "$problem: refused without a report or request" report_refusal "$problem" 1
        check "$problem: exact diagnostic" diagnostic "$problem" "error graph $message"
    done

    for flag in config workspace store index scratch trace consumer emit labels; do
        set -- artifact-owner:alpha
        [ "$flag" != labels ] || set --
        artifact_command "omit-$flag" "$flag" artifact-reader "$@"
        check "--$flag omission: refused without a report or request" report_refusal "omit-$flag" 2
        check "--$flag omission: usage error" error "omit-$flag" usage
    done
    artifact_command invalid-consumer none Bad artifact-owner:alpha
    check 'invalid consumer: refused without a report or request' report_refusal invalid-consumer 2
    check 'invalid consumer: exact diagnostic' diagnostic invalid-consumer 'error usage invalid consumer name'
    check 'no label: exact diagnostic' diagnostic omit-labels 'error usage expected a target label'

    # Neither alias has the same spelling as the protected path.
    ln -s "$c/scratch" "$c/scratch-alias"
    ln -s "$c/traces" "$c/traces-alias"
    for problem in scratch-emit trace-emit scratch-alias trace-alias; do
        trace="$c/traces/$problem.trace"
        case "$problem" in
            scratch-emit) emit="$c/scratch/report";;
            trace-emit) emit=$trace;;
            scratch-alias) emit="$c/scratch-alias/report";;
            trace-alias) emit="$c/traces-alias/$problem.trace";;
        esac
        engine "$problem" artifacts --config "$c/config" --workspace "$c/ws" --store "$c/store" \
            --index "$c/index" --scratch "$c/scratch" --trace "$trace" --consumer artifact-reader \
            --emit "$emit" artifact-owner:alpha
        check "$problem: usage refusal" status "$problem" 2
        case "$problem" in
            scratch-emit)
                check "$problem: exact diagnostic" diagnostic "$problem" \
                    "error usage --scratch $c/scratch overlaps --emit $c/scratch/report" ;;
            trace-emit)
                check "$problem: exact diagnostic" diagnostic "$problem" \
                    "error usage --emit $emit is the file of --trace" ;;
            scratch-alias|trace-alias)
                check "$problem: resolved alias is a usage error" error "$problem" usage ;;
        esac
        check "$problem: no report" test ! -e "$emit"
        check "$problem: no trace" test ! -e "$trace"
    done

    # Graph resolution is for the whole workspace, before any consumer check.
    mkdir "$c/ws/foundation/graph-fault"
    cat > "$c/ws/foundation/graph-fault/build.sexp" <<'EOF'
(ns build {:project "graph-fault" :product "graph-fault"}
  (:require [build.core :refer [deftarget]] [build.rust :refer [rust-binary]]))
(deftarget broken
  (rust-binary {:edition "2024" :features [] :cfgs [] :optimize "0" :crate "broken"
                :flags [] :root "main.rs" :srcs ["main.rs"] :links ["absent:target"]
                :output "broken"}))
EOF
    printf 'fn main() {}\n' > "$c/ws/foundation/graph-fault/main.rs"
    artifact_command graph-before-consumer none absent artifact-owner:alpha
    check 'workspace graph fault: refused without a report or request' report_refusal graph-before-consumer 1
    check 'workspace graph fault takes precedence over an unknown consumer' diagnostic graph-before-consumer \
        'error graph graph-fault:broken: unknown project absent in absent:target'
}

data_artifact_line() (
    label=$1 role=$2 source=$3
    digest=$("$store_tool" hash-blob < "$source")
    size=$(wc -c < "$source")
    printf 'artifact\t%s\t"%s"\tspecific "files" "data"\t"%s"\t-\t0\tblob,%s,%s\n' \
        "$label" "${source##*/}" "$role" "$size" "$digest"
)

case_data_files() {
    start data-files
    fixture=$c/ws/foundation/payload
    mkdir -p "$fixture/a" "$fixture/b"
    cat > "$fixture/build.sexp" <<'EOF'
(ns build {:project "payload" :product "payload"}
  (:require [build.core :refer [deftarget]] [build.files :refer [files]]))
(deftarget fixture
  (files {:kind :data :role "fixtures" :srcs ["a/z" "b/B.h"]}))
EOF
    printf 'A\000\377\n' > "$fixture/b/B.h"
    printf 'unchanged\n' > "$fixture/a/z"
    chmod 700 "$fixture/b/B.h"
    printf 'B.h\tf\nz\tf\n' > "$c/names.expected"
    for version in cold warm edited; do
        if [ "$version" = edited ]; then printf 'B\000\377\n' > "$fixture/b/B.h"; fi
        build "$version" payload:fixture
        check "$version: building the data target succeeds" status "$version" 0
        check "$version: building the data target executes nothing" nreq "$version" 0
        if ! status "$version" 0; then cat "$c/$version.err" >&2; return 0; fi
        restored=$c/$version.outdir/payload/fixture
        find "$restored" -mindepth 1 -maxdepth 1 -printf '%f\t%y\n' > "$c/$version.names"
        LC_ALL=C sort "$c/$version.names" > "$c/$version.sorted"
        check "$version: exactly the two regular files are restored under their base names" \
            same "$c/names.expected" "$c/$version.sorted"
        check "$version: B.h is restored byte for byte" same "$fixture/b/B.h" "$restored/B.h"
        check "$version: z is restored byte for byte" same "$fixture/a/z" "$restored/z"
        find "$restored" -type f -perm /111 -print > "$c/$version.executable"
        check "$version: restored files have no execute bits" test ! -s "$c/$version.executable"

        [ "$version" != warm ] || continue
        {
            printf 'consumer\tpayload\ntarget\tpayload:fixture\t-\n'
            data_artifact_line payload:fixture fixtures "$fixture/b/B.h"
            data_artifact_line payload:fixture fixtures "$fixture/a/z"
        } > "$c/$version.expected"
        artifact_command "$version-artifacts" none payload payload:fixture
        check "$version: artifacts succeeds" status "$version-artifacts" 0
        check "$version: artifacts executes nothing" nreq "$version-artifacts" 0
        record_command "$version-decoded" perl "$here/decode-artifacts.pl" "$c/$version-artifacts.report"
        check "$version: artifact report is canonical" status "$version-decoded" 0
        check "$version: report matches the expected data metadata and source references" \
            diff -u "$c/$version.expected" "$c/$version-decoded.out"
    done
    summarize_workspace graph "$c/ws"
    check 'data workspace summarizes' status graph 0
    record_command graph-identity perl "$here/decode-summary.pl" \
        --implementation payload:fixture 'files 2' "$c/graph.summary"
    check 'data target has a decodable summary entry' status graph-identity 0
    check 'writing the documented files 2 identity leaves that entry unchanged' \
        same "$c/graph.summary" "$c/graph-identity.out"

    # Read the live module trees independently of the explicit source lists in build.sexp.
    namespace_location=workspace
    config "$c/repository.config" "$run"
    engine repository artifacts --config "$c/repository.config" --workspace "$repo" --store "$c/store" \
        --index "$c/index" --scratch "$c/scratch" --trace "$c/traces/repository.trace" \
        --consumer build-cli --emit "$c/repository.report" \
        sexp-lang:library-modules build-engine:vocabulary-modules
    check 'repository module exports are visible to build-cli' status repository 0
    record_command repository-decoded perl "$here/decode-artifacts.pl" "$c/repository.report"
    check 'repository module artifact report is canonical' status repository-decoded 0
    printf 'consumer\tbuild-cli\n' > "$c/repository.expected"
    for module_target in build-engine:vocabulary-modules sexp-lang:library-modules; do
        project_name=${module_target%:*}
        case "$project_name" in
            build-engine) module_root=$repo/system/build-engine/modules ;;
            sexp-lang) module_root=$repo/foundation/sexp-lang/modules ;;
        esac
        find "$module_root" -type f -name '*.sexp' > "$c/$project_name.paths"
        check "$module_target: found modules to compare" test -s "$c/$project_name.paths"
        while IFS= read -r module; do
            data_artifact_line "$module_target" modules "$module"
        done < "$c/$project_name.paths" > "$c/$project_name.expected"
        printf 'target\t%s\t-\n' "$module_target" >> "$c/repository.expected"
        LC_ALL=C sort "$c/$project_name.expected" >> "$c/repository.expected"
    done
    check 'repository module targets export exactly the .sexp modules of their projects as data' \
        diff -u "$c/repository.expected" "$c/repository-decoded.out"
}

case_artifacts() {
    artifact_distribution
    artifact_consumer
    start artifacts-action-failure
    mkdir -p "$c/ws/system/broken"
    cat > "$c/ws/system/broken/build.sexp" <<'EOF'
(ns build {:project "broken" :product "broken"}
  (:require [build.core :refer [deftarget]] [build.rust :refer [rust-binary]]))
(deftarget bad
  (rust-binary {:edition "2024" :features [] :cfgs [] :optimize "0" :crate "broken"
                :flags [] :root "main.rs" :srcs ["main.rs"] :links [] :output "broken"}))
EOF
    printf 'compile_error!("intentional failure");\nfn main() {}\n' > "$c/ws/system/broken/main.rs"
    artifact_command compile-failure none broken broken:bad
    check 'failed action causes command failure' status compile-failure 1
    check 'failed action was requested' nreq compile-failure 1
    check 'failed action leaves no emit file' test ! -e "$c/compile-failure.report"
}

all='vectors store c-abi exports store-create store-layout neighbours manifest-name manifest-kind producer nested links products crate-chain test-stages failure live live-mmap write-paths directory-listing-errors scratch blocked-report index-size crash limits language toolchain-scope toolchains catalog-errors ocaml-discovery ocaml-compilation ocaml-native distribution read-only-toolchains summarize common-language affected-summary reader-limits describe evaluate-effects artifacts data-files'
[ "$#" -gt 0 ] || set -- $all
for name do
    case " $all " in
        *" $name "*) "case_$(printf '%s' "$name" | tr '-' '_')";;
        *) echo "unknown case: $name" >&2; exit 2;;
    esac
done
echo "failures: $failures"
[ "$failures" -eq 0 ]
