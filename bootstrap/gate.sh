#!/bin/sh
set -eu
export LC_ALL=C
unset CDPATH

refuse() { printf '%s\n' "$*" >&2; exit 2; }
[ "$#" -eq 1 ] || refuse 'usage: gate.sh WORK'
case "$1" in /*) ;; *) refuse 'WORK must be an absolute path';; esac

bootstrap_tools='sh dirname realpath mkdir mktemp curl sha256sum mv rm cp cat chmod tar xz env uname'
for tool in $bootstrap_tools git ln unshare newuidmap newgidmap flock; do
    command -v "$tool" >/dev/null || refuse "missing prerequisite: $tool"
done
repo=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
work=$(realpath -m -- "$1" 2>/dev/null) || refuse 'cannot resolve WORK'
case "$work/" in "$repo/"*) refuse 'WORK must be outside the checkout';; esac
status=$(git -C "$repo" status --porcelain --untracked-files=all 2>/dev/null) ||
    refuse 'cannot read checkout status'
[ -z "$status" ] || refuse 'start with a clean checkout'
revision=$(git -C "$repo" rev-parse HEAD 2>/dev/null) || refuse 'cannot resolve HEAD'
umask 077
mkdir -p -- "$work" 2>/dev/null || refuse 'cannot create WORK'

step() {
    name=$1
    shift
    log=$work/$name.log
    # Keep errexit active inside a step, even when it runs several commands.
    set +e
    (set -e; "$@") 2>/dev/null > "$log" 2>&1
    result=$?
    set -e
    if [ "$result" -ne 0 ]; then
        printf '%s failed: see %s\n' "$name" "$log" >&2
        exit 1
    fi
    printf '%s passed\n' "$name"
}

workspace=$work/workspace
config=$work/build-config
store=$work/store
index=$work/index
scratch=$work/scratch
path=$work/path

archive() {
    mkdir "$workspace"
    git -C "$repo" archive --format=tar "$revision" -o "$work/checkout.tar"
    tar -xf "$work/checkout.tar" -C "$workspace"
    rm "$work/checkout.tar"
}

limits() {
    printf '%s\n' 'eval-time-limit-ms 60000' 'eval-memory-limit-bytes 1073741824' \
        'eval-depth-limit 10000' 'language-library foundation/sexp-lang'
}

bootstrap_run() {
    # A fresh WORK has only the run directory made by this bootstrap.
    printf '%s\n' "$work/bootstrap"/run.????????
}

bootstrap() {
    mkdir "$path" "$work/home" "$work/tmp" "$work/traces"
    for tool in $bootstrap_tools; do
        program=$(command -v "$tool")
        case "$program" in /*) ;; *) program=$PWD/$program;; esac
        ln -s "$program" "$path/$tool"
    done
    for tool in zig rustc ocamlopt cc gcc; do
        printf '#!/bin/sh\nprintf "host %s executed\\n" >&2\nexit 99\n' "$tool" > "$path/$tool"
        chmod +x "$path/$tool"
    done
    env -i HOME="$work/home" TMPDIR="$work/tmp" LC_ALL=C PATH="$path" \
        "$workspace/bootstrap/tools/build.sh" "$work/bootstrap" \
        zig-x86_64-linux rust-x86_64-linux ocaml-x86_64-linux
    run=$(bootstrap_run)
    {
        printf '%s\n' 'build-engine-config 3'
        limits
        printf 'toolchain-root %s %s\n' rust "$run" ocaml "$run" c "$run"
        printf 'environment PATH %s\nenvironment LC_ALL C\n' "$path"
    } > "$config"
}

build() {
    env -i "$1" build --config "$config" --workspace "$workspace" \
        --store "$store" --index "$index" --scratch "$scratch" \
        --trace "$work/traces/$2" --out "$work/$2.out" --product "$2"
}

language() {
    env -i "$engine0" store-create --store "$store" --layout-version 1 --algorithm b3 --encoding none
    build "$engine0" sexp-lang
}

store_tests() {
    build "$engine0" content-addressed-store
    mkdir "$work/ownership"
    cd "$work/ownership"
    env -i PATH="$PATH" LC_ALL=C "$store_out/ownership/ownership"
}

package_and_test() {
    build "$engine1" package
    build "$engine1" test
}

suites() {
    mkdir "$work/checks"
    sources=$workspace/system
    tables=$sources/test-testkit/tables
    tracer=$test_out/test-testkit/tracer/tracer
    tests=$test_out/test-engine
    backend=$test_out/test-backend-process
    cas_tool=$store_out/tool/cas-test-tool
    checks acceptance "$engine1" "$package" "$test_command" "$run" "$cas_tool" "$tracer" "$workspace"
    checks supervision "$tracer" "$tables" "$tests/supervision/test"
    checks passes "$tracer" "$tables" "$tests/passes-probe/passes-probe" "$cas_tool"
    checks small "$tracer" "$tests/projects/test" "$tests/request/test" "$tests/plan/test" "$sources/test-engine"
    checks runner "$tracer" "$test_out/test-runner/runner/test"
    checks isolation "$tracer" "$tables" "$backend/isolation/test" "$backend/relocatable-probe" \
        "$run" "$workspace" "$store"
    checks vectors "$cas_tool" "$sources"
    checks formats "$cas_tool" "$sources"
    checks tracer "$tracer"
    checks labels "$workspace" "$workspace/bootstrap/gate.labels" "$workspace/bootstrap/on-demand.labels"
}

checks() {
    suite=$1
    shift
    "$test_out/test-testkit/checks/checks" "$suite" "$@" "$work/checks/$suite"
}

request() {
    request_dir=$work/$1
    labels=$(cat "$workspace/bootstrap/$2.labels")
    mkdir -p "$request_dir/work"
    set -f
    env -i "$test_command" run --config "$request_dir/test-config" \
        --workspace "$workspace" --revision "$revision" --hlab-build "$engine1" --build-config "$config" \
        --hlab-package "$package" --package-config "$work/package-manager-config" \
        --store "$store" --index "$index" --passes "$request_dir/passes" --scratch "$scratch" \
        --trace "$work/traces/$1" --work "$request_dir/work" --out "$request_dir/out" $labels
}

scenarios() {
    mkdir "$work/scenarios"
    { printf '%s\n' 'package-manager-config 1'; limits; } > "$work/package-manager-config"
    {
        printf '%s\n' 'test-config 1'
        limits
        printf '%s\n' 'capability unprivileged-namespaces present'
    } > "$work/scenarios/test-config"
    request scenarios gate
}

hidden() {
    mkdir "$work/hidden"
    {
        cat "$work/scenarios/test-config"
        # In C order, initial bytes from 1 through '-' precede the dot entries.
        first_byte=$(printf '\001')
        set -- "$run"/.*
        for entry in "$run"/*; do
            case ${entry##*/} in
                ["$first_byte"-\-]*) printf 'hidden-path %s\n' "$entry";;
                *) set -- "$@" "$entry";;
            esac
        done
        for entry do
            case ${entry##*/} in .|..|build-engine) continue;; esac
            [ -e "$entry" ] || [ -L "$entry" ] || continue
            printf 'hidden-path %s\n' "$entry"
        done
    } > "$work/hidden/test-config"
    request hidden hidden
}

step workspace archive
step bootstrap bootstrap
run=$(bootstrap_run)
engine0=$run/build-engine/hlab-build
store_out=$work/content-addressed-store.out/content-addressed-store-testkit
step language language
step store store_tests
step build build "$engine0" build
engine1=$work/build.out/build-cli/hlab-build/hlab-build
step package-and-test package_and_test
test_out=$work/test.out
package=$work/package.out/package-cli/hlab-package/hlab-package
test_command=$test_out/test-cli/command/test-command
step checks suites
step scenarios scenarios
step hidden hidden
