#!/bin/sh
set -eu
LC_ALL=C
export LC_ALL

if [ "$#" -ne 3 ]; then
    printf 'Usage: %s ENGINE CONFIG WORK\n' "$0" >&2
    exit 2
fi

here=$(CDPATH= cd -- "$(dirname "$0")" && pwd -P)
repo=$(git -C "$here" rev-parse --show-toplevel)
engine=$(realpath "$1")
config=$(realpath "$2")
mkdir "$3"
work=$(realpath "$3")
die() { printf 'FAIL %s (evidence: %s)\n' "$*" "$work" >&2; exit 1; }
for tool in strace perl timeout; do command -v "$tool" >/dev/null || die "$tool is required"; done

mkdir "$work/ws" "$work/traces"
git -C "$repo" archive HEAD > "$work/workspace.tar" || die 'archive HEAD'
tar -x -C "$work/ws" -f "$work/workspace.tar" || die 'extract HEAD'
rm "$work/workspace.tar"
env -i "$engine" store-create --store "$work/S" --layout-version 1 --algorithm b3 --encoding none \
    > "$work/store.log" 2>&1 || die 'create the build store'
env -i "$engine" build --config "$config" --workspace "$work/ws" --store "$work/S" --index "$work/I" \
    --scratch "$work/X" --trace "$work/traces/t" --out "$work/O" \
    test-backend-process:isolation test-backend-process:relocatable-probe \
    > "$work/build.log" 2>&1 || die 'build and restore the test and relocatable probe'
exe=$work/O/test-backend-process/isolation/test
[ -x "$exe" ] || die "restored executable missing: $exe"
printf 'PASS build and restore isolation executable\n'

toolchain=$(awk '/^toolchain-root ocaml / { sub(/^toolchain-root ocaml /, ""); print }' "$config")
[ -d "$toolchain" ] || die 'the configuration must name one absolute OCaml toolchain root'
mkdir "$work/relocation"
env -i "$exe" --relocate "$work/relocation" "$work/O/test-backend-process/relocatable-probe" \
    "$(realpath "$toolchain")" "$work/ws" "$work/S" > "$work/relocation.log" 2>&1 ||
    die 'relocatable probe with hidden toolchain'
grep -Fx 'PASS process.relocatable-with-hidden-toolchain' "$work/relocation.log" ||
    die 'relocatable probe did not run'
grep -Fx 'PASS process.relocatable-visibility-control' "$work/relocation.log" ||
    die 'relocatable visibility control did not run'

failures=0
check() {
    name=$1
    shift
    if "$@"; then printf 'PASS %s\n' "$name"
    else
        printf 'FAIL %s (evidence: %s/%s)\n' "$name" "$work" "$name" >&2
        failures=$((failures + 1))
    fi
}

setup() {
    case_dir=$work/$1
    run=$case_dir/work/run
    fixtures=$case_dir/fixtures
    mkdir "$case_dir" "$case_dir/work" "$fixtures" \
        "$fixtures/hidden-directory" "$fixtures/outside" || return 1
    printf 'hidden directory\n' > "$fixtures/hidden-directory/marker"
    printf 'hidden file\n' > "$fixtures/hidden-file"
    printf 'outside the run\n' > "$fixtures/outside/sentinel"
    cat /proc/self/mountinfo > "$case_dir/mountinfo.before" || return 1
    fixture_state > "$case_dir/fixtures.before"
}

fixture_state() (
    cd "$fixtures" || return 1
    find . -printf '%P\t%m\t%T@\t%C@\n' | sort
    find . -type f -exec cksum {} \; | sort
)

trace_run() {
    operation=$1 variant=$2
    shift 2
    timeout -k 5s 45s strace -f -qq --always-show-pid --kill-on-exit -yy -s 4096 \
        -o "$case_dir/trace" "$@" \
        "$exe" --drive "$case_dir/work" "$operation" "$variant" "$fixtures" \
        > "$case_dir/output" 2> "$case_dir/error"
}

clean() {
    if [ -f "$case_dir/processes.before" ]; then
        perl "$here/processes.pl" gone "$run/supervision" "$case_dir/processes.before" || return 1
    else
        perl "$here/processes.pl" gone "$run/supervision" || return 1
    fi
    cat /proc/self/mountinfo > "$case_dir/mountinfo.after" &&
        cmp "$case_dir/mountinfo.before" "$case_dir/mountinfo.after" &&
        test "$(ls -A "$case_dir/work")" = run &&
        fixture_state > "$case_dir/fixtures.after" &&
        cmp "$case_dir/fixtures.before" "$case_dir/fixtures.after"
}

audit() {
    perl "$here/trace.pl" audit "$case_dir/trace" "$run" "$case_dir"
}

normal() (
    label=$1 operation=$2 expected=$3 variant=${4-normal}
    setup "$label" || exit 1
    trace_run "$operation" "$variant" || exit 1
    grep -Fx "$expected" "$run/stdout" &&
        grep -Fx 'supervised class: pass' "$case_dir/output" &&
        clean && audit &&
        perl "$here/trace.pl" compare "$case_dir/trace" "$run" "$operation" "$here/sites.tsv" "$fixtures"
)

for operation in start run read export; do
    check "trace-$operation" normal "trace-$operation" "$operation" 'result Ok'
done
check refused-exec normal refused-exec run 'result Refused Not_started No such file or directory' missing

# Test flags and file existence only while the whole run is traced. The
# supervisor and timeout bound the wait even if a milestone was not reached.
has_line() { [ -f "$1" ] && grep -Fxq "$2" "$1"; }
wait_for() {
    attempt=0
    while ! "$@"; do
        attempt=$((attempt + 1))
        [ "$attempt" -le 240 ] || return 1
        sleep 0.05
    done
}

death() (
    label=$1 operation=$2 role=$3
    setup "$label" || exit 1
    case $operation in
        start)
            trace_run start normal -e 'inject=rename:delay_exit=10s:when=1' &
            ready=$run/work/backend/environments/1/incoming/staged/marker
            ;;
        export)
            trace_run export normal -e 'inject=symlinkat:delay_exit=10s:when=1' &
            ready=$run/work/exported/link
            ;;
        run)
            trace_run run hold &
            ready=$run/out/environment-sample.stdout
            ;;
    esac
    tracer=$!
    if [ "$operation" = run ]; then
        wait_for has_line "$ready" ready || { wait "$tracer" || :; exit 1; }
    else
        wait_for test -e "$ready" || { wait "$tracer" || :; exit 1; }
    fi
    if grep -q '^result ' "$run/stdout"; then
        printf 'operation returned before the kill\n' >&2
        wait "$tracer" || :
        exit 1
    fi
    expected=3
    if [ "$operation" = run ]; then expected=7; fi
    perl "$here/processes.pl" list "$run/supervision" > "$case_dir/processes.before" &&
        test "$(wc -l < "$case_dir/processes.before")" -eq "$expected" &&
        perl "$here/processes.pl" kill "$run/supervision" "$role" ||
        { wait "$tracer" || :; exit 1; }
    if [ "$role" != runner ]; then
        wait_for has_line "$run/stdout" "result Lost the command's helper was killed by signal 9" &&
            perl "$here/processes.pl" idle "$run/supervision" &&
            touch "$run/work/acknowledged" || { wait "$tracer" || :; exit 1; }
    fi
    wait "$tracer" || exit 1
    if [ "$role" = runner ]; then
        ! grep -q '^result ' "$run/stdout" &&
            grep -Fx 'supervised outcome: signaled 9' "$case_dir/output" &&
            grep -Fx 'supervised class: infrastructure-error' "$case_dir/output" || exit 1
    else
        grep -Fx 'supervised class: pass' "$case_dir/output" || exit 1
    fi
    clean && audit
)

check kill-start-runner death kill-start-runner start runner
check kill-run-helper death kill-run-helper run helper
check kill-run-first death kill-run-first run first
check kill-run-runner death kill-run-runner run runner
check kill-export-runner death kill-export-runner export runner

inject() (
    label=$1 operation=$2 role=$3 call=$4 diagnostic=$5 path=$6 nth=$7 expected=$8
    setup "$label" || exit 1
    case $path in
        -)
            # A test-local wrapper spends the holder's first unshare count
            # without changing the holder's actual setup syscall.
            PROCESS_TEST_UNSHARE_INJECTION=1 trace_run "$operation" normal -e "trace=$call" \
                -e "inject=$call:error=EIO:when=$nth" || exit 1
            perl "$here/trace.pl" injected-unshare "$case_dir/trace" "$run" &&
                grep -Fx 'supervised class: pass' "$case_dir/output" && clean
            exit $?
            ;;
        @/*) path=$fixtures/${path#@/} ;;
        /*) ;;
        .) path=$run ;;
        *) path=$run/$path ;;
    esac
    # -P limits both the displayed calls and the injection counter to the
    # documented path; counters otherwise apply independently to all tracees.
    trace_run "$operation" normal -P "$path" -e "trace=$call" \
        -e "inject=$call:error=EIO:when=$nth" || exit 1
    runner_pid=$(cat "$run/work/driver.pid") || exit 1
    perl "$here/trace.pl" injected "$case_dir/trace" "$run" \
        "$call" "$diagnostic" "$expected" "$runner_pid" "$role" &&
        grep -Fx 'supervised class: pass' "$case_dir/output" && clean
)

while read -r label operation role call diagnostic path nth expected; do
    case $label in ''|\#*) continue ;; esac
    check "inject-$label" inject "inject-$label" "$operation" "$role" "$call" "$diagnostic" "$path" "$nth" "$expected"
done < "$here/sites.tsv"

[ "$failures" -eq 0 ] || die "$failures isolation checks failed"
rm -rf "$work"
