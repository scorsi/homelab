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
    find . -printf '%P\t%m\t%T@\t%C@\n' > "$case_dir/entries" &&
        sort "$case_dir/entries" &&
        find . -type f -exec cksum {} + > "$case_dir/checksums" &&
        sort "$case_dir/checksums"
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
    if [ -f "$run/work/child-left-after-run" ]; then
        cat "$run/work/child-left-after-run" >&2
        return 1
    fi
    if [ -f "$case_dir/processes.before" ]; then
        perl "$here/processes.pl" gone "$run/supervision" "$case_dir/processes.before" || return 1
    else
        perl "$here/processes.pl" gone "$run/supervision" || return 1
    fi
    cat /proc/self/mountinfo > "$case_dir/mountinfo.after" &&
        cmp "$case_dir/mountinfo.before" "$case_dir/mountinfo.after" &&
        ls -A "$case_dir/work" > "$case_dir/entries" &&
        printf 'run\n' > "$case_dir/expected-entries" &&
        cmp "$case_dir/expected-entries" "$case_dir/entries" &&
        fixture_state > "$case_dir/fixtures.after" &&
        cmp "$case_dir/fixtures.before" "$case_dir/fixtures.after"
}

audit() {
    perl "$here/trace.pl" audit "$case_dir/trace" "$run" "$case_dir"
}

result_is() {
    operation=$1 expected=$2
    {
        printf 'begin open\nend open\n'
        if [ "$operation" != open ]; then printf 'begin %s\nend %s\n' "$operation" "$operation"; fi
        printf '%s\n' "$expected"
    } > "$case_dir/expected"
    cmp "$case_dir/expected" "$run/stdout" &&
        grep -Fxq 'supervised class: pass' "$case_dir/output"
}

normal() (
    label=$1 operation=$2 expected=$3 variant=${4-normal}
    setup "$label" || exit 1
    status=0
    trace_run "$operation" "$variant" || status=1
    result_is "$operation" "$expected" || status=1
    clean || status=1
    audit || status=1
    exit "$status"
)

for operation in open start run read export; do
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
        case $role in helper) subject=helper ;; first) subject='first process' ;; esac
        expected="result Lost the command's $subject was killed by signal 9"
        wait_for has_line "$run/stdout" "$expected" &&
            perl "$here/processes.pl" idle "$run/supervision" &&
            touch "$run/work/acknowledged" || { wait "$tracer" || :; exit 1; }
    fi
    wait "$tracer" || exit 1
    if [ "$role" = runner ]; then
        ! grep -q '^result ' "$run/stdout" &&
            grep -Fx 'supervised outcome: signaled 9' "$case_dir/output" &&
            grep -Fx 'supervised class: infrastructure-error' "$case_dir/output" || exit 1
    else
        result_is run "$expected" || exit 1
    fi
    clean && audit
)

check kill-start-runner death kill-start-runner start runner
check kill-run-helper death kill-run-helper run helper
check kill-run-first death kill-run-first run first
check kill-run-runner death kill-run-runner run runner
check kill-export-runner death kill-export-runner export runner

role_trace() {
    operation=$1 variant=$2 selection=$3
    drain='' unkillable=''
    if [ "$variant" = drain ] || [ "$operation:$variant" = run:late ]; then drain=1; fi
    case $variant in unkillable|unkillable-timeout) unkillable=1 ;; esac
    PROCESS_TRACE_DRAIN=$drain PROCESS_TRACE_UNKILLABLE=$unkillable PROCESS_TRACE_RUN=$run \
        perl "$here/trace-call.pl" "$operation" "$case_dir/calls" "$selection" \
        "$exe" --drive "$case_dir/work" "$operation" "$variant" "$fixtures" \
        > "$case_dir/output" 2> "$case_dir/error"
}

drained_streams() {
    printf '\000\377\rO' > "$case_dir/expected.stdout"
    printf '\376\000E\n' > "$case_dir/expected.stderr"
    cmp "$case_dir/expected.stdout" "$run/out/environment-sample.stdout" &&
        cmp "$case_dir/expected.stderr" "$run/out/environment-sample.stderr"
}

baseline() (
    label=$1 operation=$2 variant=$3 selection=$4 expected=$5
    setup "$label" || exit 1
    status=0
    role_trace "$operation" "$variant" "$selection" || status=1
    result_is "$operation" "$expected" || status=1
    if [ "$variant" = drain ]; then drained_streams || status=1; fi
    clean || status=1
    exit "$status"
)

compare() (
    label=$1 operation=$2 variant=$3
    D=$work/$label
    perl "$here/trace-plan.pl" "$operation" "$variant" "$D/work/run" "$D/fixtures" "$D/calls" \
        > "$D/sites" 2> "$D/differences" || { cat "$D/differences"; exit 1; }
)

fault() (
    label=$1 operation=$2 variant=$3 baseline_dir=$4 selection=$5 call=$6 path=$7 policy=$8 channel=$9
    setup "$label" || exit 1
    case $path in "$baseline_dir"/*) path=$case_dir/${path#"$baseline_dir/"} ;; esac
    diagnostic=$call
    if [ "$path" != - ]; then diagnostic="$diagnostic $path"; fi
    case $policy in
        lost) expected="result Lost $diagnostic: Input/output error" ;;
        open_error) expected="result Open_error $diagnostic: Input/output error" ;;
        no_access) expected="result Refused No_access $path" ;;
        not_started) expected='result Refused Not_started Input/output error' ;;
        expired) expected='result Expired' ;;
        helper_status_0) expected="result Lost the command's helper exited with status 0" ;;
        helper_status_1) expected="result Lost the command's helper exited with status 1" ;;
        *) exit 2 ;;
    esac
    case $variant in first-killed) selection=F:mount:1:kill,$selection; variant=normal ;; esac
    if [ "$variant" = drain ]; then
        selection=R:pselect6:2:EIO,$selection
        expected='result Lost pselect6: Input/output error'
    fi
    status=0
    case $variant:$call:$selection in
        normal:mount:F:mount:*:EIO|normal:mount_setattr:F:mount_setattr:*:EIO)
            rank=${selection#F:"$call":}
            rank=${rank%:EIO}
            trace_run "$operation" "$variant" -e "inject=$call:error=EIO:when=$rank" || status=1
            perl "$here/trace.pl" injected-first "$case_dir/trace" "$run" "$call" || status=1
            audit || status=1
            ;;
        *)
            role_trace "$operation" "$variant" "$selection" || status=1
            if [ "$channel" != - ]; then
                awk -F '\t' -v channel="$channel" '
                    $1 == "selected" && $6 != "kill" { found = $8 == channel }
                    END { exit !found }' "$case_dir/calls" || status=1
            fi
            case $label in
                *-R13-close-*) perl "$here/trace-special.pl" close "$case_dir/calls" || status=1 ;;
            esac
            ;;
    esac
    result_is "$operation" "$expected" || status=1
    if [ "$variant" = drain ]; then drained_streams || status=1; fi
    clean || status=1
    exit "$status"
)

matrix() {
    base=$1 phase=$2 mode=$3 gate=$4 ending=$5
    check "$base" baseline "$base" "$phase" "$mode" "$gate" "$ending"
    check "compare-$base" compare "$base" "$phase" "$mode"
    [ -s "$work/$base/sites" ] || return 0
    tab=$(printf '\t')
    while IFS="$tab" read -r row selector syscall path policy channel; do
        case "$mode:$row" in
            empty:F-F4-openat-1|timeout:R-cleanup-*|timeout:H-H8-*|first-killed:H-H8-*|drain:R-R12.*|normal:*) ;;
            *) continue ;;
        esac
        check "inject-$base-$row" fault "inject-$base-$row" "$phase" "$mode" "$work/$base" \
            "$selector" "$syscall" "$path" "$policy" "$channel"
    done < "$work/$base/sites"
}

for operation in open start read export run; do
    matrix "calls-$operation" "$operation" normal - 'result Ok'
done
matrix calls-empty-input run empty - 'result Ok'
matrix calls-empty-read read empty - 'result Ok'
matrix calls-drain run drain R:pselect6:2:EIO 'result Lost pselect6: Input/output error'
matrix calls-expired run timeout - 'result Expired'
matrix calls-first-killed run first-killed F:mount:1:kill "result Lost the command's first process was killed by signal 9"
check helper-killed-before-report baseline helper-killed-before-report run normal H:write:4:kill \
    "result Lost the command's helper was killed by signal 9"
check helper-exits-before-report baseline helper-exits-before-report run normal H:write:4:exit37 \
    "result Lost the command's helper exited with status 37"
check helper-cannot-report-failure baseline helper-cannot-report-failure run normal H:write:4:EIO,H:write:5:EIO \
    "result Lost the command's helper exited with status 1"
check command-reports-failed-not-started baseline command-reports-failed-not-started run missing K:write:1:EIO \
    'result Lost write: Input/output error'
check command-cannot-report-not-started baseline command-cannot-report-not-started run missing-report \
    K:execve:1:EIO,K:write:1:EIO,K:write:2:EIO 'result Ok'
check stream-write-names-file baseline stream-write-names-file run normal \
    R:write:1:EIO:R10.output \
    "result Lost write $work/stream-write-names-file/work/run/out/environment-sample.stdout: Input/output error"
check stream-write-without-file-name baseline stream-write-without-file-name run normal \
    R:write:1:EIO:R10.output,R:readlink:1:EIO 'result Lost write: Input/output error'
check compare-stream-write-name perl "$here/trace-special.pl" stream "$work/stream-write-names-file/calls"
check compare-stream-write-no-name perl "$here/trace-special.pl" stream "$work/stream-write-without-file-name/calls"
check calls-deep-export baseline calls-deep-export export deep - 'result Ok'
check compare-deep-export perl "$here/trace-special.pl" deep "$work/calls-deep-export/calls" \
    "$work/calls-deep-export/work/run"
check export-unsearchable-root baseline export-unsearchable-root export closed-root - 'result Refused No_access .'
check compare-unsearchable-root perl "$here/trace-special.pl" closed-root \
    "$work/export-unsearchable-root/calls" "$work/export-unsearchable-root/work/run/work/backend/environments/1"
check retry-close-before-go baseline retry-close-before-go run normal R:pidfd_open:2:EIO,R:close:5:EIO \
    'result Lost pidfd_open: Input/output error'
check fallback-kill-helper baseline fallback-kill-helper run timeout R:pidfd_send_signal:1:EIO,R:pidfd_send_signal:2:EIO \
    'result Lost pidfd_send_signal: Input/output error'

cannot_end() (
    label=$1 variant=$2 trigger=$3
    setup "$label" || exit 1
    status=0
    role_trace run "$variant" "${trigger}R:pidfd_send_signal:1:EIO,R:pidfd_send_signal:*:EACCES,R:kill:*:EACCES" || status=1
    result_is run 'result Lost the command could not be ended: pidfd_send_signal: Input/output error' || status=1
    printf 'ready\n' > "$case_dir/ready"
    cmp "$case_dir/ready" "$run/out/environment-sample.stdout" || status=1
    perl "$here/trace-special.pl" "$variant" "$case_dir/calls" || status=1
    clean || status=1
    exit "$status"
)
check cannot-end-after-fault cannot_end cannot-end-after-fault unkillable R:pselect6:3:EIO,
check cannot-end-after-until cannot_end cannot-end-after-until unkillable-timeout ''

strace_helper_unshare() (
    setup strace-helper-unshare || exit 1
    # The only collateral injection is a test-only unshare(0) in the holder.
    PROCESS_TEST_UNSHARE_INJECTION=1 trace_run run normal -e trace=unshare \
        -e inject=unshare:error=EIO:when=1 || exit 1
    perl "$here/trace.pl" injected-unshare "$case_dir/trace" "$run" &&
        result_is run 'result Lost unshare: Input/output error' && clean
)
check strace-helper-unshare strace_helper_unshare

# Delay the last piece of useful work across until, rather than starting
# with a deadline already in the past.
check start-work-past-until baseline start-work-past-until start late R:getdents64:1:delay 'result Expired'
check read-work-past-until baseline read-work-past-until read late R:pread64:1:delay 'result Expired'
check export-work-past-until baseline export-work-past-until export late R:getdents64:1:delay 'result Expired'
check run-work-past-until baseline run-work-past-until run late R:pselect6:1:delay:R10.poll 'result Expired'
# A missing executable has already been reported when the helper is
# collected. Hold that wait across until: expiration precedes Not_started.
check run-not-started-past-until baseline run-not-started-past-until run late-missing \
    R:wait4:1:delay 'result Expired'
check reap-helper-after-two-failed-waits baseline reap-helper-after-two-failed-waits run normal \
    R:wait4:1:EIO,R:wait4:2:EIO 'result Lost wait4: Input/output error'
check reap-helper-after-one-failed-wait baseline reap-helper-after-one-failed-wait run normal \
    R:wait4:1:EIO 'result Lost wait4: Input/output error'

interrupted_stream_name() (
    label=retry-interrupted-stream-name
    status=0
    baseline "$label" run normal R:write:1:EIO:R10.output,R:readlink:1:EINTR \
        "result Lost write $work/$label/work/run/out/environment-sample.stdout: Input/output error" || status=1
    perl "$here/trace-special.pl" stream-interrupted "$work/$label/calls" || status=1
    exit "$status"
)
check retry-interrupted-stream-name interrupted_stream_name

mode_is() {
    actual=$(stat -c '%a' "$1") || return 1
    [ "$actual" = "$2" ] || {
        printf 'mode of %s: expected %s, got %s\n' "$1" "$2" "$actual" >&2
        return 1
    }
}

setgid_directory_mode() (
    label=$1 operation=$2 parent=$3
    shift 3
    baseline "$label" "$operation" setgid - 'result Ok' || exit 1
    parent="$work/$label/work/run/work/$parent"
    mode_is "$parent" 2755 || exit 1
    for path do
        mode_is "$parent/$path" 755 || exit 1
    done
)
check start-root-mode-under-setgid setgid_directory_mode start-root-mode-under-setgid start \
    backend environments environments/1 environments/1/sub
check export-mode-under-setgid setgid_directory_mode export-mode-under-setgid export \
    setgid exported exported/sub

check open-empty-file-mode mode_is "$work/calls-open/work/run/work/backend/empty" 444
check start-root-mode mode_is "$work/calls-start/work/run/work/backend/environments/1" 755
check export-destination-mode mode_is "$work/calls-export/work/run/work/exported" 755

start_number_after_expiry() (
    label=start-number-after-expiry
    baseline "$label" start after-expired - 'result Ok' || exit 1
    ls -A "$work/$label/work/run/work/backend/environments" > "$work/$label/environments" &&
        printf '2\n' > "$work/$label/expected-environments" &&
        cmp "$work/$label/expected-environments" "$work/$label/environments"
)
check start-number-after-expiry start_number_after_expiry

[ "$failures" -eq 0 ] || die "$failures isolation checks failed"
rm -rf "$work"
