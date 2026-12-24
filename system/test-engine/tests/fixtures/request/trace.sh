#!/bin/sh
set -eu
LC_ALL=C
export LC_ALL

if [ "$#" -ne 3 ]; then
    printf 'usage: %s REQUEST-TEST FIXTURES-DIRECTORY SCRATCH-DIRECTORY\n' "$0" >&2
    exit 2
fi
for path do
    case "$path" in
        /*) ;;
        *) printf 'all three paths must be absolute\n' >&2; exit 2 ;;
    esac
done
test_program=$1
fixtures=$2
scratch=$3

if ! command -v strace >/dev/null 2>&1; then
    printf 'FAIL request trace: strace is required\n0 passed, 1 failed\n'
    exit 1
fi

work=$(mktemp -d "$scratch/request-trace.XXXXXXXX")
mkdir -p "$work/runtime/tests/fixtures/sexp-lang" "$work/runtime/tests/fixtures/request" "$work/runtime/modules"
for path in tests/fixtures/sexp-lang/core.sexp tests/fixtures/sexp-lang/test.sexp \
    tests/fixtures/request/runner.sh modules/core.sexp; do
    cp "$fixtures/$path" "$work/runtime/$path"
done
cd "$work/runtime"

trace() {
    name=$1
    calls=$2
    mode=$3
    shift 3
    strace -f -qq -yy -s 256 -o "$work/$name.trace" -e "trace=execve,$calls" \
        "$@" "$test_program" "$mode" >"$work/$name.report" 2>&1
}

# Count entries to the named syscall in the request process, including any
# unfinished call, and ignore resumed calls and syscalls from its children.
site() {
    awk -v call="$2" -v path="$3" '
        NR == 1 { request = $1 }
        $1 == request && index($2, call "(") == 1 {
            ++ordinal
            if ($0 ~ path) { print ordinal; exit }
        }
    ' "$work/$1.trace"
}

injected_at() {
    awk -v call="$2" -v path="$3" -v count="$4" '
        NR == 1 { request = $1 }
        $1 == request && index($2, call "(") == 1 && /EIO .*[(]INJECTED[)]/ {
            ++injected
            if ($0 ~ path) ++expected
        }
        END { exit !(injected == count && expected == count) }
    ' "$work/$1.trace"
}

shard='/passes/entries/[0-9a-f][0-9a-f]>'
entry='/passes/entries/[0-9a-f][0-9a-f]/[0-9a-f]+>'
run_input='/work/run>, "in",'
run_directory='/work>, "run", AT_REMOVEDIR'

publication() {
    trace publication-baseline fsync,renameat2 --publication-baseline || return 1
    ordinal=$(site publication-baseline fsync "$shard")
    [ -n "$ordinal" ] || return 1
    trace publication-fault fsync,renameat2 --publication-fsync-error \
        -e "inject=fsync:error=EIO:when=$ordinal" || return 1
    injected_at publication-fault fsync "$shard" 1
}

lookup() {
    trace lookup-baseline close,openat2 --lookup-close-baseline || return 1
    ordinal=$(site lookup-baseline close "$entry")
    [ -n "$ordinal" ] || return 1
    trace lookup-fault close,openat2 --lookup-close-error \
        -e "inject=close:error=EIO:when=$ordinal" || return 1
    injected_at lookup-fault close "$entry" 1
}

prepare() {
    trace prepare-baseline mkdirat,unlinkat --prepare-cleanup-baseline || return 1
    setup=$(site prepare-baseline mkdirat "$run_input")
    [ -n "$setup" ] || return 1
    trace prepare-error mkdirat,unlinkat --prepare-error -e "inject=mkdirat:error=EIO:when=$setup" || return 1
    injected_at prepare-error mkdirat "$run_input" 1 || return 1
    removal=$(site prepare-error unlinkat "$run_directory")
    [ -n "$removal" ] || return 1
    status=0
    trace prepare-fault mkdirat,unlinkat --prepare-cleanup-error \
        -e "inject=mkdirat:error=EIO:when=$setup" \
        -e "inject=unlinkat:error=EIO:when=$removal+" || status=$?
    injected_at prepare-fault mkdirat "$run_input" 1 || return 1
    if ! injected_at prepare-fault unlinkat "$run_directory" 2; then
        printf '  expected two failed removals of WORK/run after partial prepare\n'
        return 1
    fi
    [ "$status" -eq 0 ]
}

materialization() {
    trace materialization-baseline unlinkat --materialization-cleanup-baseline || return 1
    ordinal=$(site materialization-baseline unlinkat "$run_directory")
    [ -n "$ordinal" ] || return 1
    trace materialization-fault unlinkat --materialization-cleanup-error \
        -e "inject=unlinkat:error=EIO:when=$ordinal" || return 1
    injected_at materialization-fault unlinkat "$run_directory" 1
}

roots() {
    "$test_program" --root-preflight >"$work/roots.report" 2>&1
}

passed=0
failed=0
check() {
    title=$1
    check_function=$2
    if "$check_function"; then
        passed=$((passed + 1))
        printf 'PASS %s\n' "$title"
    else
        failed=$((failed + 1))
        printf 'FAIL %s\n' "$title"
        for report in "$work"/"$check_function"*.report; do
            [ -f "$report" ] || continue
            sed -n 's/^FAIL /  /p' "$report"
        done
    fi
}

check "post-commit publication error stops request; retry hits" publication
check "failed close of a lookup is pass-index" lookup
check "partial prepare retries removal and retains the work lock" prepare
check "materialization error is followed by the cleanup diagnostic" materialization
check "root paths are refused under the guarded tracer" roots

printf '%s passed, %s failed\n' "$passed" "$failed"
if [ "$failed" -ne 0 ]; then
    printf 'trace and reports: %s\n' "$work" >&2
    exit 1
fi
cd "$scratch"
rm -rf -- "$work"
