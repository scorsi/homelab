#!/bin/sh
# Usage: sh runner-external.sh ENGINE CONFIG WORK
set -eu
export LC_ALL=C
umask 077

[ "$#" -eq 3 ] || { sed -n '2p' "$0" >&2; exit 2; }
for arg in "$@"; do case "$arg" in /*) ;; *) printf 'FAIL absolute path required: %s\n' "$arg" >&2; exit 2;; esac; done
die() { printf 'FAIL %s\n' "$*" >&2; exit 1; }
for tool in strace timeout; do command -v "$tool" >/dev/null || die "$tool is required"; done
engine=$1 config=$2
here=$(CDPATH= cd -- "$(dirname "$0")" && pwd -P)
repo=$(CDPATH= cd -- "$here/../../../.." && pwd -P)
mkdir -p "$3"
work=$(mktemp -d "$3/runner-external.XXXXXXXX")
trap 'status=$?; if [ "$status" -eq 0 ]; then rm -rf -- "$work"; else printf "Evidence: %s\n" "$work" >&2; fi' 0
trap 'exit 1' HUP INT TERM
mkdir "$work/ws" "$work/traces"
git -C "$repo" archive HEAD > "$work/head.tar"
tar -xf "$work/head.tar" -C "$work/ws"
env -i "$engine" store-create --store "$work/S" --layout-version 1 --algorithm b3 --encoding none \
    > "$work/store.log" 2>&1 || die 'store creation'
env -i "$engine" build --config "$config" --workspace "$work/ws" --store "$work/S" --index "$work/I" \
    --scratch "$work/X" --trace "$work/traces/build" --out "$work/O" test-runner:runner \
    > "$work/build.log" 2>&1 || die 'build test-runner:runner'
driver=$work/O/test-runner/runner/test
[ -x "$driver" ] || die 'no restorable runner driver'

passed=0 failed=0
test_case() {
    name=$1; shift
    if ( "$@" ); then printf 'PASS %s\n' "$name"; passed=$((passed + 1))
    else printf 'FAIL %s\n' "$name" >&2; failed=$((failed + 1))
    fi
}

ready() {
    case "$kind" in
        run) [ -f "$root/out/environment-box.stdout" ] &&
                [ "$(cat "$root/out/environment-box.stdout")" = 'partial output' ];;
        sleep) grep -q ' operation 1 sleep 86400000$' "$root/out/report" 2>/dev/null;;
        hard) grep -q ' operation 2 sleep 86400000$' "$root/out/report" 2>/dev/null;;
        log) grep -q ' log "last log"$' "$root/out/report" 2>/dev/null;;
        step-begin) grep -q ' step-begin "paused"$' "$root/out/report" 2>/dev/null;;
        step-end) grep -q ' step-end "paused" returned$' "$root/out/report" 2>/dev/null;;
        *) [ -f "$root/work/kill-ready" ];;
    esac
}

kill_case() {
    kind=$1 root=$work/kill-$1 owner=
    trap '[ -z "$owner" ] || { kill -KILL "$owner" 2>/dev/null || :; wait "$owner" 2>/dev/null || :; }' 0
    "$driver" external-prepare "$kind" "$root" || return 1
    (cd "$root/work" && exec "$driver" "kill-$kind") > "$root/stdout" 2> "$root/stderr" &
    owner=$!
    attempt=0
    until ready; do
        kill -0 "$owner" 2>/dev/null || die "runner exited before $kind"
        attempt=$((attempt + 1))
        # Ten seconds to reach the event on a loaded host; the test process
        # deliberately has a longer deadline and waits after the chosen event.
        [ "$attempt" -le 400 ] || die "runner did not reach $kind"
        sleep .025
    done
    if [ "$kind" = load ]; then sleep .250; fi
    # Grace is 2 s. After observing the second sleep, give the runner that
    # entire grace plus 750 ms, then prove it is still alive before killing it.
    if [ "$kind" = hard ]; then sleep 2.750; kill -0 "$owner" 2>/dev/null || die 'runner ended its own grace'; fi
    kill -KILL "$owner" || return 1
    status=0
    wait "$owner" || status=$?
    owner=
    [ "$status" = 137 ] || die "runner was not killed: $status"
    "$driver" external-killed "$kind" "$root"
}

trace_writes() {
    root=$1 role=$2; shift 2
    (cd "$root/work" && timeout 15 strace -qq -yy -s 512 -e trace=write "$@" \
        -o "$root/trace" "$driver" "$role") > "$root/stdout" 2> "$root/stderr"
}
control=$work/write-control
fault_control() {
    "$driver" external-prepare write-fault "$control" || return 1
    status=0
    trace_writes "$control" write-fault || status=$?
    [ "$status" = 1 ] && [ -f "$control/work/backend-start-environment-2" ] &&
        grep -qx 'class timeout' "$control/out/statement"
}
write_failure() {
    event=$1
    case "$event" in
        step-begin) fragment=' step-begin ';;
        operation) fragment=' operation 1 start ';;
        soft-deadline) fragment=' soft-deadline';;
    esac
    ordinal=$(awk -v prefix="$fragment" '
        /^write\(/ { n++ }
        /\/out\/report>/ && index($0, prefix) { print n }
    ' "$control/trace")
    case "$ordinal" in ''|*[!0-9]*) die "no unique report write for $event";; esac
    root=$work/fault-$event
    "$driver" external-prepare write-fault "$root" || return 1
    status=0
    trace_writes "$root" write-fault -e "inject=write:error=ENOSPC:when=$ordinal" || status=$?
    [ "$status" = 2 ] || die "write failure at $event: exit $status, expected 2"
    grep -F '/out/report>' "$root/trace" | grep -F 'ENOSPC (No space left on device) (INJECTED)' >/dev/null ||
        die "write failure at $event did not reach the report descriptor"
    "$driver" external-write-failure "$event" "$root"
}

stream_control=$work/stream-control
stream_write_control() {
    "$driver" external-prepare reply "$stream_control" || return 1
    status=0
    trace_writes "$stream_control" child || status=$?
    [ "$status" = 0 ] || die "control stream write: exit $status, expected 0"
    "$driver" external-stream-write control "$stream_control"
}

stream_write_failure() {
    mode=$1
    ordinal=$(awk '
        /^write\(/ { n++ }
        /^write\([^,]*\/out\/environment-box\.stdout>/ { print n }
    ' "$stream_control/trace") || return 1
    case "$ordinal" in ''|*[!0-9]*) die 'no unique write to environment-box.stdout';; esac
    case "$mode" in
        stream-only) expected=1;;
        # Fail both file writes, leaving standard error able to tell the failure.
        stream-and-report) ordinal=$ordinal..$((ordinal + 1)); expected=2;;
    esac
    root=$work/$mode
    "$driver" external-prepare reply "$root" || return 1
    status=0
    trace_writes "$root" child -e "inject=write:error=ENOSPC:when=$ordinal" || status=$?
    awk -v mode="$mode" '
        /ENOSPC .* \(INJECTED\)/ {
            if (/^write\([^,]*\/out\/environment-box\.stdout>/) stream = NR
            if (/^write\([^,]*\/out\/report>/) report = NR
        }
        END {
            if (mode == "stream-only") exit !(stream && !report)
            exit !(stream && stream < report)
        }
    ' "$root/trace" || die "$mode: ENOSPC did not reach the expected file descriptors"
    [ "$status" = "$expected" ] || die "$mode: exit $status, expected $expected"
    "$driver" external-stream-write "$mode" "$root"
}

late_load_refusal() {
    before=$work/load-control after=$work/load-delayed
    for root in "$before" "$after"; do "$driver" external-prepare load-refusal "$root" || return 1; done
    trace_load() {
        root=$1; shift
        (cd "$root/work" && timeout 15 strace -qq -yy -s 512 -e trace=open,openat,openat2 "$@" \
            -o "$root/trace" "$driver" blocked-alarm) > "$root/stdout" 2> "$root/stderr"
    }
    status=0
    trace_load "$before" || status=$?
    [ "$status" = 1 ] || die "control load exit $status, expected 1"
    "$driver" external-load-refusal before "$before" || return 1
    site=$(awk -F '(' '
        $1 ~ /^open(at2?)?$/ { calls[$1]++ }
        /\/modules\/test\/checks\.sexp>/ { print $1, calls[$1] }
    ' "$before/trace")
    set -- $site
    [ "$#" -eq 2 ] || die 'no unique open of the scenario namespace'
    status=0
    # Delay that open while SIGALRM is blocked. Loading still finds the
    # syntax refusal and the runner must record the elapsed soft deadline.
    trace_load "$after" -e "inject=$1:delay_enter=2s:when=$2" || status=$?
    [ "$status" = 1 ] || die "delayed load exit $status, expected 1"
    grep -F '/modules/test/checks.sexp>' "$after/trace" | grep -F '(DELAYED)' >/dev/null ||
        die 'scenario source open was not delayed'
    "$driver" external-load-refusal after "$after"
}

alarm_after_loss() {
    before=$work/loss-control after=$work/loss-delayed
    for root in "$before" "$after"; do "$driver" external-prepare reply "$root" || return 1; done
    status=0
    trace_writes "$before" lose-run || status=$?
    [ "$status" = 1 ] || die "control loss exit $status, expected 1"
    "$driver" external-loss "$before" || return 1
    ordinal=$(awk '
        /^write\(/ { n++ }
        /\/out\/report>/ && / lost / { print n }
    ' "$before/trace")
    case "$ordinal" in ''|*[!0-9]*) die 'no unique write of the lost event';; esac
    # Stop on the way out of the lost write, after it has reached the file.
    # Two seconds spans the 1.5 s timer, even if the loss was immediate.
    status=0
    trace_writes "$after" lose-run -e "inject=write:delay_exit=2s:when=$ordinal" || status=$?
    [ "$status" = 1 ] || die "delayed loss exit $status, expected 1"
    awk '
        /\/out\/report>/ && / lost / && /\(DELAYED\)/ { loss = NR }
        /^--- SIGALRM / { alarm = NR }
        /\/out\/report>/ && / end infrastructure-error/ { ending = NR }
        END { exit !(loss && loss < alarm && alarm < ending) }
    ' "$after/trace" || die 'SIGALRM was not delivered between the lost and end writes'
    "$driver" external-loss "$after"
}

test_case 'runner file-access and publication trace' sh -c 'cd "$1" && exec "$2" trace-check "$3"' \
    trace "$work" "$driver" "$(command -v strace)"
for kind in load start run read read-bytes export stop sleep hard log step-begin step-end; do
    test_case "runner killed at $kind" kill_case "$kind"
done
test_case 'report write control reaches cleanup' fault_control
for event in step-begin operation soft-deadline; do
    test_case "runner exits at failed $event write" write_failure "$event"
done
test_case 'stream write control publishes a pass statement' stream_write_control
test_case 'a failed stream write is reported as a lost environment' stream_write_failure stream-only
test_case 'a failed stream write followed by a failed report write exits 2' stream_write_failure stream-and-report
test_case 'a refusal after the soft deadline during loading still states infrastructure error' late_load_refusal
test_case 'a delivered SIGALRM after lost cannot write a soft-deadline event' alarm_after_loss
printf '%s passed, %s failed\n' "$passed" "$failed"
[ "$failed" -eq 0 ]
