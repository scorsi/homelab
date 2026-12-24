#!/bin/sh
# Usage: run.sh ENGINE CONFIG WORK
set -eu
export LC_ALL=C
umask 077

[ "$#" -eq 3 ] || { sed -n '2p' "$0" >&2; exit 2; }
for arg in "$@"; do
    case "$arg" in /*) ;; *) printf 'FAIL absolute path required: %s\n' "$arg" >&2; exit 2;; esac
done
die() { printf 'FAIL %s\n' "$*" >&2; exit 1; }
for tool in strace perl unshare timeout mount umount; do
    command -v "$tool" >/dev/null || die "$tool is required"
done
[ "$(uname -m)" = x86_64 ] || die 'the syscall fixture requires x86-64 Linux'
unshare -Urpfi true || die 'unprivileged user, PID and IPC namespaces are required'
unshare -Urm --propagation private true || die 'unprivileged private mount namespaces are required'
strace -qq -e trace=unshare unshare -Urpfi true ||
    die 'strace must be able to trace a child that creates user, PID and IPC namespaces'
engine=$(realpath -e -- "$1") || die "cannot resolve engine: $1"
config=$(realpath -e -- "$2") || die "cannot resolve configuration: $2"
[ -x "$engine" ] || die "engine is not executable: $engine"
[ -f "$config" ] || die "configuration is not a regular file: $config"
here=$(CDPATH= cd -- "$(dirname "$0")" && pwd -P)
repo=$(CDPATH= cd -- "$here/../../../.." && pwd -P)
work=$(realpath -m -- "$3")
case "$work/" in "$repo/"*) die 'WORK must be outside the checkout';; esac
mkdir -p "$work"
t=$(mktemp -d "$work/test-supervision.XXXXXXXX")
trap 'status=$?; if [ "$status" -ne 0 ]; then printf "Evidence: %s\n" "$t" >&2; fi' 0
trap 'exit 1' HUP INT TERM

mkdir "$t/ws" "$t/traces" "$t/X"
git -C "$repo" archive HEAD > "$t/head.tar"
tar -xf "$t/head.tar" -C "$t/ws"
env -i "$engine" store-create --store "$t/S" --layout-version 1 --algorithm b3 --encoding none \
    > "$t/store.out" 2> "$t/store.err" || die 'store creation'
env -i "$engine" build --config "$config" --workspace "$t/ws" --store "$t/S" --index "$t/I" \
    --scratch "$t/X" --trace "$t/traces/t" --out "$t/O" test-engine:supervision \
    > "$t/build.out" 2> "$t/build.err" || die 'build test-engine:supervision'
driver=$t/O/test-engine/supervision/test
[ -x "$driver" ] || die "no restorable driver: $driver"
reference=$t/ws/system/test-engine/docs/runs.md

passes=0 failures=0
test_case() {
    name=$1; shift
    if ( "$@" ); then
        printf 'PASS %s\n' "$name"
        passes=$((passes + 1))
    else
        printf 'FAIL %s\n' "$name" >&2
        failures=$((failures + 1))
    fi
}

field() { awk -F '\t' -v key="$1" '$1 == key { print substr($0, length(key) + 2) }' "$2"; }
equals() { [ "$1" = "$2" ] || die "expected [$1], got [$2]"; }
missing() { { [ ! -e "$1" ] && [ ! -L "$1" ]; } || die "unexpected entry: $1"; }
new_case() {
    evidence=$t/$1
    case_work=$evidence/work
    mkdir -p "$case_work" || die "cannot create fixture: $case_work"
}
listing() { perl "$here/list-run.pl" processes "$1"; }
no_mounts() {
    perl "$here/list-run.pl" mounts "$case_work" > "$evidence/mounts" || die 'listing host mounts'
    [ ! -s "$evidence/mounts" ] || die "host mount under $case_work"
}
no_processes() {
    if [ -s "$1" ]; then
        perl "$here/list-run.pl" ended "$1" || die 'record still identifies a live supervisor'
    fi
    no_mounts
}
reacquire() {
    timeout 15 "$driver" drive acquire "$case_work" > "$evidence/acquire.out" \
        2> "$evidence/acquire.err" || die 'next acquire failed'
    equals "$case_work" "$(field acquired "$evidence/acquire.out")"
    missing "$case_work/run"
}

# Bound setup on a loaded host, but use an observed fixture event for readiness.
wait_until() {
    attempt=0
    until "$@"; do
        attempt=$((attempt + 1))
        [ "$attempt" -le 400 ] || die "did not reach fixture event: $*"
        sleep .025
    done
}
live_ready() {
    [ -s "$case_work/run/work/program" ] && [ -s "$case_work/run/work/child" ] &&
        kill -0 "$owner" 2>/dev/null
}
traced_block() { grep -q '^blocked C ' "$1" 2>/dev/null; }
stopped_running() {
    process_stat=$(sed 's/^.*) //' "/proc/$1/stat" 2>/dev/null) || return 0
    case "${process_stat%% *}" in Z|X) return 0;; *) return 1;; esac
}
signal_state() {
    perl -e '
        use strict; use warnings;
        my ($pid, $role) = @ARGV;
        open my $status, "<", "/proc/$pid/status" or die "$pid: $!\n";
        my %mask;
        while (<$status>) {
            $mask{$1} = hex($2) if /\A(SigBlk|SigIgn|SigCgt):\s+([0-9a-f]+)/;
        }
        my ($usr1, $usr2, $pipe, $term) = map { 1 << ($_ - 1) } (10, 12, 13, 15);
        my $ok = $role eq "command"
            ? $mask{SigBlk} & $usr2 && $mask{SigIgn} & $usr1 && $mask{SigCgt} & $term
            : $mask{SigBlk} == 0 && !($mask{SigIgn} & $usr1) &&
                $mask{SigIgn} & $pipe && !($mask{SigCgt} & $term);
        $ok or die "$role $pid has unexpected signal dispositions or mask\n";
    ' "$1" "$2" || die "$2 did not have the documented signal state"
}
started_live() {
    owner= contender=
    trap '
        for pid in "$contender" "$owner"; do
            [ -z "$pid" ] || { kill -KILL "$pid" 2>/dev/null || :; wait "$pid" 2>/dev/null || :; }
        done
    ' 0
    kind=$1
    set -- $(anchor run C10 wait4)
    [ "$#" -eq 3 ] || die 'no documented C10 wait4 stop'
    perl "$here/inject-call.pl" observe "$1" "$2" "$3" run "$case_work/run/supervision" \
        "$evidence/owner.trace" "$driver" drive run "$case_work" "$kind" \
        > "$evidence/owner.out" 2> "$evidence/owner.err" </dev/null &
    owner=$!
    wait_until traced_block "$evidence/owner.trace"
    owner_command=$(awk '$1 == "tracee" && $2 == "C" { print $3 }' "$evidence/owner.trace")
    [ -n "$owner_command" ] || die 'owner trace did not identify its command'
    wait_until live_ready
    cp "$case_work/run/supervision" "$evidence/record" || die 'copy live supervision record'
    listing "$evidence/record" > "$evidence/live" || die 'read and list a live supervision record'
    holder=$(awk '$1 == "process" && $3 == "holder" {print $2}' "$evidence/live")
    supervisor=$(awk '$1 == "process" && $3 == "supervisor" {print $2}' "$evidence/live")
    program=$(awk '$1 == "process" && $3 == "program" {print $2}' "$evidence/live")
    child=$(awk '$1 == "process" && $3 == "descendant" {print $2}' "$evidence/live")
    read -r program_pid program_start < "$case_work/run/work/program" || die 'program identity missing'
    read -r child_pid child_start < "$case_work/run/work/child" || die 'child identity missing'
    equals "$program_pid" "$program"
    equals "$child_pid" "$child"
    [ -n "$holder" ] && [ -n "$supervisor" ] && [ -n "$program" ] && [ -n "$child" ] ||
        die 'live listing missed a process'
    grep -qxF "process $child descendant $program $child $child_start" "$evidence/live" ||
        die 'detached child not matched by parent, session and start time'
    grep -Eq "^process $program program $supervisor [0-9]+ $program_start\$" "$evidence/live" ||
        die 'program not matched by parent and start time'
    grep -Eq "^process $supervisor supervisor $holder [0-9]+ [0-9]+\$" "$evidence/live" ||
        die 'supervisor not matched to holder'
    grep -Eq "^process $holder holder $owner_command [0-9]+ [0-9]+\$" "$evidence/live" ||
        die 'holder not matched to command'
    signal_state "$owner_command" command
    signal_state "$holder" holder
    signal_state "$supervisor" supervisor
    missing "$case_work/handler"
    for kind in pid user ipc; do
        for member in "$supervisor" "$program" "$child"; do
            grep -qxF "namespace $kind $member" "$evidence/live" || die "missing $kind namespace for $member"
        done
    done
    grep -qxF "namespace user $holder" "$evidence/live" || die 'holder is outside the recorded user namespace'
    ! grep -qxF "namespace pid $holder" "$evidence/live" || die 'holder is inside the recorded PID namespace'
    no_mounts
}
join_owner() {
    wait_until stopped_running "$owner"
    status=0
    wait "$owner" || status=$?
    owner=
    equals "$1" "$status"
}
kill_live() {
    new_case "live-$1"
    started_live live
    case "$1" in
        program) target=$program; class=failure; reason='the program was killed by signal 9';;
        supervisor) target=$supervisor; class=infrastructure-error; reason='supervisor: was killed by signal 9';;
        holder) target=$holder; class=infrastructure-error; reason='no outcome: the holder was killed by signal 9';;
        *) die "unknown live target $1";;
    esac
    kill -KILL "$target" || die "signal live $1"
    join_owner 0
    equals "$class" "$(field class "$evidence/owner.out")"
    equals "$reason" "$(field reason "$evidence/owner.out")"
    no_processes "$evidence/record"
    reacquire
}

group_of() {
    # /proc/PID/stat field 5; the parenthesized comm is not a single word.
    sed 's/^.*) //' "/proc/$1/stat" | cut -d ' ' -f3
}

command_group_signal() {
    new_case command-group-signal
    started_live group-live
    # The driver made a fresh session. Refuse to signal any other group.
    equals "$owner_command" "$(group_of "$owner_command")"
    equals "$holder" "$(group_of "$holder")"
    [ "$owner_command" != "$holder" ] || die 'holder shares the command group'
    kill -s TERM -- "-$owner_command" || die 'signal the fixture command group'
    wait_until test -s "$case_work/handler"
    equals "$owner_command" "$(cat "$case_work/handler")"
    listing "$evidence/record" > "$evidence/after-signal" || die 'list run after group signal'
    diff -u "$evidence/live" "$evidence/after-signal" || die 'group signal changed the live run'
    touch "$case_work/run/work/finish" || die 'release the program fixture'
    join_owner 0
    equals pass "$(field class "$evidence/owner.out")"
    no_processes "$evidence/record"
    reacquire
}
raising_during_wait() {
    new_case raising-c10
    started_live raising-c10
    kill -s TERM "$owner_command" || die 'interrupt the command in C10'
    join_owner 0
    equals "$owner_command" "$(cat "$case_work/handler")"
    equals C10 "$(field caught "$evidence/owner.out")"
    equals '' "$(field class "$evidence/owner.out")"
    cp "$evidence/owner.trace" "$evidence/injected" || die 'save the exception trace'
    grep -q '^returned ' "$evidence/injected" || die 'no snapshot at the exception boundary'
    no_tracees || die 'the C10 exception escaped with run processes still present'
    awk '$1 == "at-return" && $2 == "S" && $5 != "Z" { exit 1 }' "$evidence/injected" ||
        die 'the C10 exception escaped with a live supervisor'
    missing "$case_work/run"
    no_processes "$evidence/record"
    reacquire
}

concurrent() {
    transition=$1
    new_case "concurrent-$transition"
    started_live clean-live
    set -- $(anchor acquire A3 flock)
    [ "$#" -eq 3 ] || die 'no documented acquire flock stop'
    TRACER_LOCK_DIR=$case_work perl "$here/inject-call.pl" observe "$1" "$2" "$3" acquire \
        "$case_work/run/supervision" "$evidence/contender.trace" "$driver" drive acquire "$case_work" \
        > "$evidence/contender.out" 2> "$evidence/contender.err" &
    contender=$!
    wait_until traced_block "$evidence/contender.trace"
    equals '' "$(field acquired "$evidence/contender.out")"
    equals '' "$(field remove-error "$evidence/contender.out")"
    original=$case_work
    case "$transition" in
        release)
            touch "$case_work/run/work/finish" || die 'release the program fixture'
            join_owner 0
            equals pass "$(field class "$evidence/owner.out")"
            ;;
        kill) kill -KILL "$owner_command" || die 'kill the command during the run'; join_owner 137;;
        replace)
            mv "$case_work" "$case_work.original" || die 'rename locked work directory'
            mkdir "$case_work" || die 'create replacement work directory'
            touch "$case_work.original/run/work/finish" || die 'release fixture in renamed directory'
            # The old command can fail to use its original absolute paths.
            wait_until stopped_running "$owner"
            status=0; wait "$owner" || status=$?
            owner=
            printf '%s\n' "$status" > "$evidence/owner.status"
            original=$case_work.original
            ;;
        *) die "unknown concurrent case $transition";;
    esac
    wait_until stopped_running "$contender"
    status=0; wait "$contender" || status=$?
    contender=
    if [ "$transition" = replace ]; then
        equals 1 "$status"
        equals "$case_work changed while its lock was waited for" "$(field remove-error "$evidence/contender.out")"
        missing "$case_work/run"
        no_mounts
        case_work=$original
        reacquire
    else
        equals 0 "$status"
        equals "$case_work" "$(field acquired "$evidence/contender.out")"
        missing "$case_work/run"
    fi
    no_processes "$evidence/record"
}

mounted_run() {
    new_case mounted
    mkdir "$evidence/source" || die 'create mount source'
    printf 'outside\n' > "$evidence/source/sentinel"
    chmod 755 "$evidence/source"
    timeout 20 unshare -Urm --propagation private sh -eu -c '
        driver=$1 work=$2 evidence=$3 list=$4
        destination=$work/run/work/mounted
        mkfifo "$evidence/gate"
        exec 3<>"$evidence/gate"
        "$driver" drive remove "$work" gate <&3 > "$evidence/out" 2> "$evidence/err" &
        child=$!
        trap '"'"'[ -z "$child" ] || kill -KILL "$child" 2>/dev/null || :; umount "$destination" 2>/dev/null || :'"'"' 0
        until [ -d "$destination" ]; do kill -0 "$child"; sleep .01; done
        mount --bind "$evidence/source" "$destination"
        perl "$list" mounts "$work" > "$evidence/private-mounts"
        grep -qxF "mount $destination" "$evidence/private-mounts"
        printf "remove\n" >&3
        status=0; wait "$child" || status=$?
        child=
        [ "$status" -eq 1 ]
        [ "$(cat "$destination/sentinel")" = outside ]
        [ "$(stat -c %a "$evidence/source")" = 755 ]
        umount "$destination"
        trap - 0
    ' sh "$driver" "$case_work" "$evidence" "$here/list-run.pl" || die 'private mount case failed'
    equals "command: openat2 $case_work/run/work/mounted: Invalid cross-device link" \
        "$(field remove-error "$evidence/out")"
    equals outside "$(cat "$evidence/source/sentinel")"
    no_mounts
    reacquire
}

descriptor_bound() {
    new_case descriptors
    # More than 320 levels, with only 64 descriptors available to the remover.
    # The build action cannot set RLIMIT_NOFILE through the OCaml interfaces.
    (ulimit -n 64 && exec "$driver" drive remove "$case_work" deep) \
        > "$evidence/out" 2> "$evidence/err" || {
            cat "$evidence/out" "$evidence/err" >&2
            die 'remove deep tree with a low descriptor limit'
        }
    equals "$case_work/run" "$(field removed "$evidence/out")"
    missing "$case_work/run"
    no_mounts
}

live_checks() {
    test_case 'real record lists a live run; kill the program during C10' kill_live program
    test_case 'kill the supervisor during C10' kill_live supervisor
    test_case 'kill the holder during C10' kill_live holder
    test_case 'a signal to the command group reaches the command only' command_group_signal
    test_case 'a handler raising during C10 leaves no process or descriptor of the run' raising_during_wait
    test_case 'second acquire waits during a run and goes on after release' concurrent release
    test_case 'second acquire waits during a run and removes it immediately after command death' concurrent kill
    test_case 'a work path replaced while acquire waits is refused' concurrent replace
    test_case 'remove refuses a private bind mount and leaves its target intact' mounted_run
    test_case 'deep removal works with only 64 available descriptors' descriptor_bound
}

# These functions use this suite's driver, isolated evidence directories and
# the same PASS/FAIL accounting.
. "$here/matrix.sh"
matrix
printf '%s passed, %s failed\n' "$passes" "$failures"
[ "$failures" -eq 0 ] || exit 1
rm -rf -- "$t"
