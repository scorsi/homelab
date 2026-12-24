# Sourced by run.sh. trace-sites.pl expands the document, then aligns it
# against strace output. The matrix consumes ranks from that alignment.

trace_driver() {
    timeout 20 strace -ff -qq -n -yy -s 4096 -o "$evidence/trace" \
        "$driver" drive "$@" > "$evidence/out" 2> "$evidence/err"
}

baseline() {
    new_case "trace-$1"
    case "$1" in
        run)
            trace_driver run "$case_work" matrix || die 'trace a normal run'
            equals pass "$(field class "$evidence/out")"
            [ -s "$case_work/run/supervision" ] || die 'trace run has no supervision record'
            no_processes "$case_work/run/supervision"
            ;;
        wait)
            mkdir "$case_work/run" || die 'create the wait fixture directory'
            perl "$here/wait-subject.pl" "$case_work/run/supervision" timeout 20 \
                strace -ff -qq -n -yy -s 4096 -o "$evidence/trace" "$driver" drive wait "$case_work/run" \
                > "$evidence/out" 2> "$evidence/err" || die 'trace the wait on a terminated subject'
            equals "$case_work/run" "$(field waited "$evidence/out")"
            rm "$case_work/run/supervision" && rmdir "$case_work/run" || die 'retire the synthetic wait fixture'
            ;;
        remove|wide|reopen)
            fixture=small
            [ "$1" != wide ] || fixture=wide
            [ "$1" != reopen ] || fixture=reopen
            trace_driver remove "$case_work" "$fixture" || die 'trace successful removal'
            equals "$case_work/run" "$(field removed "$evidence/out")"
            missing "$case_work/run"
            ;;
        prepare)
            trace_driver prepare "$case_work" || die 'trace successful prepare'
            equals "$case_work/run" "$(field prepared "$evidence/out")"
            missing "$case_work/run"
            ;;
        acquire)
            trace_driver acquire "$case_work" || die 'trace successful acquire'
            equals "$case_work" "$(field acquired "$evidence/out")"
            missing "$case_work/run"
            ;;
        *) die "unknown trace phase $1";;
    esac
    perl "$here/trace-sites.pl" "$reference" "$evidence/trace" "$case_work" "$1" \
        > "$evidence/sites" 2> "$evidence/audit" || die "map $1 trace to documented sites"
    [ -s "$evidence/sites" ] || die "no trace sites for $1"
    reacquire
}

audit() {
    [ -f "$t/trace-$1/audit" ] || die "no baseline audit for $1"
    cat "$t/trace-$1/audit" >&2
    [ ! -s "$t/trace-$1/audit" ] || die "$1 trace disagrees with runs.md"
}

anchor() {
    # ROLE NUMBER RANK, from the document's expanded sequence.
    awk -F '\t' -v step="$2" -v call="$3" '
        $1 == step && (call == "" || $5 == call) { print $2, $3, $4; found = 1; exit }
        END { if (!found) exit 1 }
    ' "$t/trace-$1/sites"
}

gate_anchor() {
    awk -F '\t' -v step="$1" -v call="$2" '
        $1 == step && $5 == call { print $2 ":" $3 ":" $4; found = 1; exit }
        END { if (!found) exit 1 }
    ' "$t/trace-run/sites"
}

injected() {
    operation=$1 target_role=$2 syscall=$3 ordinal=$4 inject_phase=$5; shift 5
    status=0
    TRACER_GATE=${gate-} perl "$here/inject-call.pl" "$operation" "$target_role" "$syscall" "$ordinal" \
        "$inject_phase" "$case_work/run/supervision" "$evidence/injected" "$driver" drive "$@" \
        > "$evidence/out" 2> "$evidence/err" || status=$?
    if [ "$status" -ne 0 ] && [ -s "$evidence/err" ]; then cat "$evidence/err" >&2; fi
    count=$(grep -Ec "^injected $operation $target_role [0-9]+ $syscall $ordinal\$" "$evidence/injected") || :
    equals 1 "$count"
    if [ -n "${gate-}" ]; then
        grep -q '^gate ' "$evidence/injected" || die 'second named stop was not reached'
    fi
}

no_tracees() (
    ! grep -Eq '^at-return [HXD] ' "$evidence/injected" ||
        die 'run returned with a holder, program or descendant still traced'
    while read -r entry role pid start; do
        [ "$entry" = tracee ] || continue
        [ -r "/proc/$pid/stat" ] || continue
        actual=$(sed 's/^.*) //' "/proc/$pid/stat" 2>/dev/null) || continue
        birth=$(printf '%s\n' "$actual" | cut -d ' ' -f20)
        if [ "$birth" = "$start" ]; then
            [ "$role" = S ] && [ "${actual%% *}" = Z ] ||
                die "tracee $role $pid still has its original identity"
        fi
    done < "$evidence/injected"
)

check_diagnostic() (
    diagnostic_key=$1 who=$2 call=$3 path=$4
    actual=$(field "$diagnostic_key" "$evidence/out")
    WORK_PATH=$case_work ACTUAL=$actual perl -e '
        my ($who, $call, $path) = @ARGV;
        my $middle = "";
        if ($path ne "-") {
            $path =~ s/\@WORK\@/$ENV{WORK_PATH}/g;
            $middle = " " . join("[1-9][0-9]*", map { quotemeta } split(/\@PID\@/, $path, -1));
        }
        $ENV{ACTUAL} =~ /\A\Q$who: $call\E$middle: Input\/output error\z/
            or die "unexpected diagnostic: [$ENV{ACTUAL}]\n";
    ' "$who" "$call" "$path" || die "$diagnostic_key does not name $who: $call"
)

fault_case() {
    phase=$1 step=$2 role=$3 number=$4 ordinal=$5 call=$6 policy=$7 path=$8
    new_case "fault-$phase-$step-$call-$ordinal"
    case "$role" in C) who=command;; H) who=holder;; S) who=supervisor;; X) who=program;; esac
    requested_phase=$phase
    case "$phase" in
        run)
            fixture=matrix
            case "$step" in C[1-7]) fixture=preflight;; esac
            set -- run "$case_work" "$fixture"; key=reason; expected_status=0
            ;;
        wait) started_live live; set -- wait "$case_work/run"; key=wait-error; expected_status=1;;
        remove) set -- remove "$case_work" small; key=remove-error; expected_status=1;;
        reopen) set -- remove "$case_work" reopen; key=remove-error; expected_status=1; requested_phase=remove;;
        mid) set -- remove "$case_work" wide; key=remove-error; expected_status=1; requested_phase=remove;;
        prepare) set -- prepare "$case_work"; key=prepare-error; expected_status=1;;
        acquire) set -- acquire "$case_work"; key=remove-error; expected_status=1;;
    esac
    fault_call=$call
    case "$step:$call" in
        A1:readlink|A4:readlink) fault_call=realpath;;
        C12.W3:pidfd_open)
            gate=$(awk -F '\t' '$1 == "C12.W2" && $5 == "openat" {
                print $2 ":" $3 ":" ($4 + 1); found = 1; exit
            } END { if (!found) exit 1 }' "$t/trace-run/sites") || die 'no boot ID open before pidfd_open'
            export TRACER_GATE_PATH=/proc/sys/kernel/random/boot_id
            ;;
        # Failed calls gives file/directory paths for descriptor readers and
        # writers; a pending error on a pipe or a process has no pathname.
        *:close) path=-;;
    esac
    injected error "$role" "$number" "$ordinal" "$requested_phase" "$@"
    equals "$expected_status" "$status"
    if [ "$policy" = ignored-map-close ]; then
        equals pass "$(field class "$evidence/out")"
        equals '' "$(field reason "$evidence/out")"
        equals 'test-outcome 1
exited 0' "$(cat "$case_work/run/outcome")"
        no_tracees || die 'tracee survived the map close'
        no_processes "$case_work/run/supervision"
        reacquire
        return
    fi
    if [ "$phase" = run ]; then
        equals infrastructure-error "$(field class "$evidence/out")"
        case "$step" in
            C[1-7])
                ! grep -q '^tracee H ' "$evidence/injected" || die 'preflight fault started a holder'
                equals refused "$(field ending "$evidence/out")"
                equals 'result-z	absent
result-a	absent' "$(grep '^result-' "$evidence/out")"
                ;;
            X[1-6]) no_start;;
        esac
        no_tracees || die 'tracee survived the run'
    fi
    case "$policy" in
        holder-lost) equals 'no outcome: the holder exited with status 1' "$(field "$key" "$evidence/out")";;
        supervisor-exit) equals 'supervisor: exited with status 1' "$(field "$key" "$evidence/out")";;
        *) check_diagnostic "$key" "$who" "$fault_call" "$path" || return 1;;
    esac
    case "$step" in
        C15) equals "$(field reason "$evidence/out")" "$(field statement-error "$evidence/out")";;
        C16)
            equals unreadable "$(field result-z "$evidence/out")"
            equals "$(field reason "$evidence/out")" "$(field result-z-error "$evidence/out")"
            ;;
    esac
    case "$phase" in
        wait)
            # The wait only observes its still-live supervisor, including on failure.
            listing "$evidence/record" > "$evidence/still-live" || die 'list supervisor after refused wait'
            grep -q "^[^ ]* $supervisor supervisor " "$evidence/still-live" ||
                die 'a failed wait killed its subject'
            touch "$case_work/run/work/finish" || die 'finish the wait fixture'
            join_owner 0
            equals pass "$(field class "$evidence/owner.out")"
            no_processes "$evidence/record"
            ;;
        remove|mid|reopen) [ -d "$case_work/run" ] || die 'failed removal discarded RUN';;
        prepare) missing "$case_work/run";;
        *) no_processes "$case_work/run/supervision";;
    esac
    if [ "$phase" = mid ]; then
        count=$(find "$case_work/run/work" -maxdepth 1 -type f | wc -l)
        [ "$count" -eq 1501 ] || die 'entries were removed from a partly read directory'
        equals 'keep on a failed directory read' "$(cat "$case_work/run/work/sentinel")"
    fi
    reacquire
}

run_faults() {
    phase=$1
    sites=$t/trace-$phase/sites
    if [ ! -s "$sites" ]; then
        failures=$((failures + 1))
        printf 'FAIL no %s fault sites\n' "$phase" >&2
        return
    fi
    tab=$(printf '\t')
    while IFS="$tab" read -r step role number ordinal call policy path detail; do
        if [ "$policy" = ignored-map-close ]; then
            test_case "$step $role $call occurrence $ordinal: EIO is ignored" \
                fault_case "$phase" "$step" "$role" "$number" "$ordinal" "$call" "$policy" "$path"
        elif [ "$policy" != outside ]; then
            test_case "$phase $step $role $call occurrence $ordinal: EIO" \
                fault_case "$phase" "$step" "$role" "$number" "$ordinal" "$call" "$policy" "$path"
        fi
    done < "$sites"
}

no_start() {
    ! grep -q '^exec X ' "$evidence/injected" || die 'program entered execve'
    missing "$case_work/run/out/statement"
    missing "$case_work/run/out/z"
}

kill_case() {
    step=$1 selector=$2 mode=${3-signal} expected=${4-} fixture=${5-matrix}
    new_case "kill-$step"
    set -- $selector
    [ "$#" -eq 3 ] || die "no documented stop for $step"
    role=$1
    injected "$mode" "$@" run run "$case_work" "$fixture"
    if [ "$role" = C ]; then
        equals 137 "$status"
        equals '' "$(field class "$evidence/out")"
        if [ -s "$case_work/run/supervision" ]; then
            cp "$case_work/run/supervision" "$evidence/record" || die 'save killed command record'
        fi
        reacquire
        no_processes "$evidence/record"
        no_tracees || die 'tracee survived command death'
        return
    fi
    equals 0 "$status"
    class=infrastructure-error
    case "$role:$mode" in
        H:*|S:pair-kill-gate) reason='no outcome: the holder was killed by signal 9'; ending=lost;;
        S:*) reason='supervisor: was killed by signal 9'; ending=failed;;
        X:*) reason='program: was killed by signal 9 before execve'; ending=not-started;;
    esac
    if [ "$expected" = readlink ]; then
        supervisor_pid=$(awk '$1 == "tracee" && $2 == "S" { print $3 }' "$evidence/injected")
        actual=$(field reason "$evidence/out")
        case "$actual" in
            "holder: readlink /proc/$supervisor_pid/ns/pid: No such file or directory"|\
            "holder: readlink /proc/$supervisor_pid/ns/user: No such file or directory"|\
            "holder: readlink /proc/$supervisor_pid/ns/ipc: No such file or directory") reason=$actual;;
            *) die "expected H9 readlink failure for the killed supervisor; got $actual";;
        esac
    elif [ "$expected" = pipe ]; then reason='holder: write: Broken pipe'
    elif [ "$expected" = counts-started ]; then
        class=failure
        reason='the program was killed by signal 9'
        ending=signaled
    fi
    equals "$class" "$(field class "$evidence/out")"
    equals "$ending" "$(field ending "$evidence/out")"
    equals "$reason" "$(field reason "$evidence/out")"
    case "$step" in
        H15) equals 'test-outcome 1
exited 0' "$(cat "$case_work/run/outcome")";;
        S12-after-report) equals 'test-outcome 1
failed supervisor: was killed by signal 9' "$(cat "$case_work/run/outcome")";;
        after-exec-marker) equals 'test-outcome 1
signaled 9' "$(cat "$case_work/run/outcome")";;
    esac
    if [ "$role" = X ] || [ "$step" = slow-supervisor ] || [ -n "$expected" ]; then
        no_start
    fi
    no_tracees || die 'tracee survived the run'
    no_processes "$case_work/run/supervision"
    reacquire
}

kill_step() {
    label=$1 step=$2 call=$3
    selector=$(anchor run "$step" "$call") || die "no matched $step $call stop"
    kill_case "$label" "$selector"
}

kill_pair() {
    label=$1 step=$2 call=$3 gate_step=$4 gate_call=$5 mode=$6 expected=$7
    selector=$(anchor run "$step" "$call") || die "no matched $step $call stop"
    gate=$(gate_anchor "$gate_step" "$gate_call") || die "no matched $gate_step $gate_call stop"
    kill_case "$label" "$selector" "$mode" "$expected"
}

run_kills() {
    for step in C1 C2 C3 C4 C5 C6 C7 C8 C9 C10 C11 C12 C13 C14 C15 C16 C17 \
        H1 H2 H3 H4 H5 H6 H7 H8 H9 H10 H11 H12 H13 H14 H15 \
        S1 S2 S3 S5 S6 S7 S8 S9 S10 S11 S12 X1 X2 X3 X4 X5 X6; do
        selected=$step call=
        case "$step" in
            C7|H6|S7) call=clone;;
            C12) selected=C12.W2; call=openat;;
            X6) call=write;; # Before x; the separate execve-entry case is after x.
        esac
        test_case "$step: SIGKILL at entry" kill_step "$step" "$selected" "$call"
    done
    test_case 'S4: kill the supervisor after the holder wrote the start byte' \
        kill_pair S4 S4 read H11 write pair-kill-held-after started
    test_case 'H8: kill supervisor before ready while holder waits for !' \
        kill_pair supervisor-at-H8 S1 prctl H8 read pair-kill-held ready
    test_case 'H9: kill supervisor after stat and before readlink' \
        kill_pair supervisor-at-H9 S4 read H9 readlink pair-kill-held readlink
    test_case 'H11: kill supervisor before the holder writes the start byte' \
        kill_pair supervisor-at-H11 S4 read H11 write pair-kill-held pipe
    test_case 'hold supervisor before S1, kill holder at H8, then allow S1' \
        kill_pair slow-supervisor S1 prctl H8 read pair-kill-gate ready
    test_case 'S12: kill the supervisor after its report and before exit' \
        kill_step S12-after-report S12 exit_group
    test_case 'kill the program before execve in a run that states no class' plain_preexec
    test_case 'kill after x at execve entry: the program counts as started' \
        kill_case after-exec-marker "$(anchor run X6 execve)" signal counts-started plain
    test_case 'S11 kills and reaps after Not_started' not_started_cleanup
}

plain_preexec() {
    selector=$(anchor run X4 chdir) || die 'no matched X4 chdir stop'
    kill_case plain-preexec "$selector" signal '' plain
}

not_started_cleanup() {
    new_case not-started-cleanup
    set -- $(anchor run X4 chdir)
    [ "$#" -eq 3 ] || die 'no matched X4 chdir stop'
    injected signal "$@" run run "$case_work" plain
    equals 0 "$status"
    equals not-started "$(field ending "$evidence/out")"
    equals 'program: was killed by signal 9 before execve' "$(field reason "$evidence/out")"
    awk '$1 == "cleanup-kill" { killed = 1 }
         $1 == "cleanup-wait" && killed { reaped = 1 }
         END { exit !reaped }' "$evidence/injected" || die 'S11 did not kill and wait after Not_started'
    no_start
    no_tracees || die 'tracee survived Not_started'
    no_processes "$case_work/run/supervision"
    reacquire
}

deadline_result() {
    equals timeout "$(field class "$evidence/out")"
    equals deadline "$(field ending "$evidence/out")"
    equals 'the program had not ended after 1500 ms' "$(field reason "$evidence/out")"
    equals 'test-outcome 1
deadline' "$(cat "$case_work/run/outcome")"
}

late_exit_deadline() {
    new_case late-exit-deadline
    # Delay the supervisor beyond both the deadline and the fixture's exit.
    # Its ready pidfd is then evidence of exit, but not of exit by the deadline.
    timeout 20 strace -ff -qq -ttt -o "$evidence/trace" \
        -e trace=clone,execve,exit_group,pidfd_open -e inject=pidfd_open:delay_enter=3s \
        "$driver" drive run "$case_work" late-exit > "$evidence/out" 2> "$evidence/err" ||
        die 'trace a late exit'
    supervisor=$(awk '$1 == "supervisor" {print $2}' "$case_work/run/supervision")
    [ -n "$supervisor" ] || die 'missing supervisor identity'
    program=$(awk '/execve\("\.\.\/in\/bin\/probe"/ {print FILENAME; exit}' "$evidence"/trace.*)
    [ -n "$program" ] || die 'missing program trace'
    start=$(awk '/clone\(.*= [1-9][0-9]*$/ {print $1; exit}' "$evidence/trace.$supervisor")
    awk -v start="$start" '/exit_group\(0\)/ && start && $1 - start > 1.75 { exited = 1 }
        END { exit !exited }' "$program" || die 'the fixture did not exit after the 1500 ms deadline'
    deadline_result
    no_processes "$case_work/run/supervision"
    reacquire
}

ready_before_deadline() {
    new_case ready-before-deadline
    # S6 precedes the supervisor's clock read at S7, so observing readiness
    # within 1500 ms of this stop proves that the program ended in time.
    gate=$(gate_anchor S6 pipe2) || die 'no matched S6 pipe2 stop'
    set -- $(anchor run S9 pselect6)
    [ "$#" -eq 3 ] || die 'no matched S9 pselect6 stop'
    injected delay-ready "$1" "$2" 1 run run "$case_work" plain
    equals 0 "$status"
    awk '$1 == "deadline-start" { start = $2 }
         $1 == "deadline-ready" { ready = $2 }
         $1 == "deadline-resume" { resumed = $2 }
         END { exit !(start && ready >= start && ready - start < 1.5 && resumed - ready > 1.5) }' \
        "$evidence/injected" || die 'did not hold the ready S9 exit from before to after the deadline'
    deadline_result
    no_tracees || die 'tracee survived the deadline'
    no_processes "$case_work/run/supervision"
    reacquire
}

shared_deadline() {
    new_case shared-deadline
    timeout 15 strace -ff -qq -ttt -s 256 -o "$evidence/trace" \
        -e inject=chdir:delay_enter=850ms \
        "$driver" drive run "$case_work" deadline-sleep > "$evidence/out" 2> "$evidence/err" ||
        die 'trace deadline after delayed startup'
    deadline_result
    supervisor=$(awk '$1 == "supervisor" {print $2}' "$case_work/run/supervision")
    [ -n "$supervisor" ] || die 'missing supervisor identity'
    program=$(awk '/execve\("\.\.\/in\/bin\/probe"/ {print FILENAME; exit}' "$evidence"/trace.*)
    [ -n "$program" ] && grep -q 'chdir(.*(DELAYED)' "$program" ||
        die 'the program did not spend the injected time in startup'
    # 1500 ms minus 850 ms startup, plus 150 ms for tracing/accounting.
    # The kernel timeout is the oracle; delayed scheduling can only consume
    # more budget. Allow five seconds of scheduling margin for S11 itself.
    awk '
        /clone\(.*= [1-9][0-9]*$/ { start = $1 }
        /pidfd_open\(/ { in_s9 = 1 }
        in_s9 && /pselect6\(/ {
            if (!match($0, /tv_sec=0, tv_nsec=[0-9]+/) ||
                substr($0, RSTART + 18, RLENGTH - 18) + 0 > 800000000) {
                print "S9 did not use the remaining deadline:", $0; exit 1
            }
            if ($0 ~ /= 0 \(Timeout\)$/) timed_out = 1
            next
        }
        timed_out {
            if ($2 ~ /^(mmap|munmap|mprotect|madvise|brk|futex|sigaltstack|rt_sigreturn)\(/) next
            if ($0 !~ /kill\(-1, SIGKILL\)/) {
                print "unexpected syscall between deadline and S11:", $0; exit 1
            }
            if ($1 - start > 6.5) { print "S11 exceeded the scheduling margin"; exit 1 }
            killed = 1; exit
        }
        END { if (!killed) exit 1 }
    ' "$evidence/trace.$supervisor" || die 'S9/S11: budget restarted, explicit grace, or no timeout witness'
    no_processes "$case_work/run/supervision"
    reacquire
}

closed_stream_fault() {
    new_case closed-stream-fault
    set -- $(anchor run C14 fchmod)
    [ "$#" -eq 3 ] || die 'no matched C14 fchmod stop'
    injected error "$@" run run "$case_work" closed-stdout
    equals 0 "$status"
    equals infrastructure-error "$(field class "$evidence/out")"
    equals "command: fchmod $case_work/run/stdout: Input/output error" "$(field reason "$evidence/out")"
    stream=$(field stdout "$evidence/out")
    if [ -n "$stream" ]; then
        equals "$case_work/run/stdout" "$stream"
        bytes=$(cat "$stream") || die 'C14 handed back a stdout path the caller cannot open'
        equals 'stdout witness' "$bytes"
    fi
    no_processes "$case_work/run/supervision"
    reacquire
}

large_argv_startup() {
    new_case large-argv-startup
    trace_driver run "$case_work" large-argv || die 'trace startup with a large argument vector'
    actual=$(field reason "$evidence/out")
    [ "$(field ending "$evidence/out")" = signaled ] ||
        die "a one-byte data limit must end the started program by signal: $actual"
    equals failure "$(field class "$evidence/out")"
    signal=$(awk '$1 == "signaled" && $2 ~ /^[1-9][0-9]*$/ { print $2 }' "$case_work/run/outcome")
    [ -n "$signal" ] || die 'missing signal in the outcome record'
    equals "the program was killed by signal $signal" "$actual"
    equals "test-outcome 1
signaled $signal" "$(cat "$case_work/run/outcome")"
    no_processes "$case_work/run/supervision"
    reacquire
}

start_deadline() {
    new_case start-deadline
    gate=$(gate_anchor S7 clone) || die 'no matched S7 clone stop'
    set -- $(anchor run X4 chdir)
    [ "$#" -eq 3 ] || die 'no matched X4 chdir stop'
    injected hold "$@" run run "$case_work" plain
    equals 0 "$status"
    equals timeout "$(field class "$evidence/out")"
    equals deadline "$(field ending "$evidence/out")"
    equals 'the program had not ended after 1500 ms' "$(field reason "$evidence/out")"
    equals 'test-outcome 1
deadline' "$(cat "$case_work/run/outcome")"
    # S7 reads its clock just before the clone. The gate is the clone-entry
    # stop; allow scheduler latency before the observed stop and on return.
    awk '$1 == "deadline-start" { start = $2 }
         $1 == "returned-at" { end = $2 }
         END { elapsed = end - start;
             if (!start || !end || elapsed < 1.0 || elapsed > 6.5) {
                 print "deadline returned " elapsed " seconds after the S7 stop"; exit 1
             }
         }' "$evidence/injected" || die 'startup deadline outside the allowed elapsed range'
    no_start
    no_tracees || die 'tracee survived the deadline'
    no_processes "$case_work/run/supervision"
    reacquire
}

precedence() {
    new_case precedence
    gate=$(gate_anchor S9 pidfd_open) || die 'no matched S9 pidfd_open stop'
    set -- $(anchor run C9 close)
    [ "$#" -eq 3 ] || die 'no matched C9 close stop'
    injected both-error "$@" run run "$case_work" matrix
    equals 0 "$status"
    equals infrastructure-error "$(field class "$evidence/out")"
    equals failed "$(field ending "$evidence/out")"
    equals 'supervisor: pidfd_open: Input/output error' "$(field reason "$evidence/out")"
    no_tracees || die 'tracee survived the run'
    no_processes "$case_work/run/supervision"
    reacquire
}

prefer_start_report() {
    new_case "prefer-start-report-$1"
    gate=$(gate_anchor "$1" "$2") || die "no matched $1 $2 stop"
    mode=$3
    set -- $(anchor run S4 read)
    [ "$#" -eq 3 ] || die 'no matched S4 read stop'
    injected "$mode" "$@" run run "$case_work" matrix
    equals 0 "$status"
    equals infrastructure-error "$(field class "$evidence/out")"
    equals failed "$(field ending "$evidence/out")"
    equals 'supervisor: read: Input/output error' "$(field reason "$evidence/out")"
    equals 'test-outcome 1
failed supervisor: read: Input/output error' "$(cat "$case_work/run/outcome")"
    no_start
    no_tracees || die 'tracee survived the run'
    no_processes "$case_work/run/supervision"
    reacquire
}

start_read_without_trace() {
    new_case "start-read-untraced-$1"
    fd=$(awk -F '\t' '$1 == "S4" && $5 == "read" && $8 ~ /^fd=[0-9]+$/ {
        print substr($8, 4); exit
    }' "$t/trace-run/sites")
    [ -n "$fd" ] || die 'no start-pipe descriptor in the trace'
    timeout 15 perl "$here/fail-start-read.pl" "$fd" "$driver" drive run "$case_work" matrix \
        > "$evidence/out" 2> "$evidence/err" || {
            cat "$evidence/err" >&2; die 'untraced S4 fixture failed';
        }
    equals infrastructure-error "$(field class "$evidence/out")"
    equals failed "$(field ending "$evidence/out")"
    equals 'supervisor: read: Input/output error' "$(field reason "$evidence/out")"
    equals 'test-outcome 1
failed supervisor: read: Input/output error' "$(cat "$case_work/run/outcome")"
    missing "$case_work/run/work/child"
    missing "$case_work/run/out/statement"
    no_processes "$case_work/run/supervision"
    reacquire
}

signal_before_clone() {
    new_case signal-before-clone
    gate=$(gate_anchor C7 clone) || die 'no matched C7 clone stop'
    export TRACER_SIGNAL_WITNESS=$case_work/handler
    set -- $(anchor run C5 pipe2)
    [ "$#" -eq 3 ] || die 'no matched C5 pipe2 stop'
    injected command-signal "$@" run run "$case_work" matrix
    equals 0 "$status"
    equals pass "$(field class "$evidence/out")"
    equals "$(awk '$1 == "tracee" && $2 == "C" { print $3 }' "$evidence/injected")" \
        "$(cat "$case_work/handler")"
    no_tracees || die 'tracee survived the run'
    no_processes "$case_work/run/supervision"
    reacquire
}

raising_handler_trace() {
    new_case raising-handler
    trace_driver run "$case_work" raising-handler || {
        cat "$evidence/err" >&2; die 'raising-handler driver failed';
    }
    perl "$here/trace-sites.pl" "$reference" "$evidence/trace" "$case_work" raising-handler \
        > "$evidence/sites" 2> "$evidence/audit" || die 'inspect raising-handler trace'
    cat "$evidence/audit" >&2
    [ ! -s "$evidence/audit" ] || die 'unexpected calls around the raising handler'
    missing "$case_work/run"
    no_mounts
    reacquire
}

raising_during_open() {
    new_case raising-c2
    # Signal at the exit of the stdout open, after two earlier C2 files
    # were recorded but before the last C2 file was created.
    set -- $(awk -F '\t' '$1 == "C2" && $5 == "openat" && $7 == "@WORK@/run/stdout" {
        print $2, $3, $4; exit
    }' "$t/trace-run/sites")
    [ "$#" -eq 3 ] || die 'no matched C2 stdout open'
    injected command-signal "$@" run run "$case_work" raising-c2
    equals 0 "$status"
    equals C2 "$(field caught "$evidence/out")"
    ! grep -q '^tracee H ' "$evidence/injected" || die 'the C2 exception started a holder'
    no_tracees || die 'tracee survived the C2 exception'
    missing "$case_work/run"
    no_mounts
    reacquire
}

forged_wait() {
    new_case "trace-forged-wait-$1"
    if [ "$1" = timeout ]; then
        perl "$here/wait-subject.pl" --live 0 "$evidence/record" timeout 16 \
            strace -ff -qq -n -yy -s 4096 -o "$evidence/trace" \
            "$driver" drive run "$case_work" remove-record matching "$evidence/record" \
            > "$evidence/out" 2> "$evidence/err" || {
                cat "$evidence/err" >&2; die 'bounded removal or live subject failed';
            }
        perl "$here/trace-sites.pl" "$reference" "$evidence/trace" "$case_work" forged \
            > "$evidence/sites" 2> "$evidence/audit" || die 'inspect bounded removal'
        cat "$evidence/audit" >&2
        [ ! -s "$evidence/audit" ] || die 'incorrect bounded wait trace'
        equals pass "$(field class "$evidence/out")"
        equals "$case_work/run" "$(field removed "$evidence/out")"
        # The trace checks the exact syscall bound. Allow extra wall time
        # here for tracing, scheduling and removal of the small fixture.
        elapsed=$(field remove-seconds "$evidence/out")
        awk -v elapsed="$elapsed" 'BEGIN { exit !(elapsed >= 9.8 && elapsed <= 13) }' ||
            die "removal returned after $elapsed seconds"
        missing "$case_work/run"
    else
        set -- $(anchor forged-wait-timeout R3.W5 pselect6)
        [ "$#" -eq 3 ] || die 'no matched bounded pselect6 stop'
        perl "$here/wait-subject.pl" --live 1 "$evidence/record" timeout 16 \
            perl "$here/inject-call.pl" error "$@" remove "$case_work/run/supervision" \
            "$evidence/injected" "$driver" drive run "$case_work" remove-record matching "$evidence/record" \
            > "$evidence/out" 2> "$evidence/err" || {
                cat "$evidence/err" >&2; die 'wait error or live subject failed';
            }
        grep -Eq "^injected error C [0-9]+ $2 $3\$" "$evidence/injected" ||
            die 'bounded wait fault did not fire'
        equals pass "$(field class "$evidence/out")"
        equals 'command: pselect6: Input/output error' "$(field remove-error "$evidence/out")"
        cmp "$case_work/run/supervision" "$evidence/record" || die 'remove discarded the forged record on error'
        rm "$case_work/run/supervision" || die 'retire the forged fixture record'
    fi
    no_mounts
    reacquire
}

ignore_live_record() {
    new_case "forged-record-$1"
    perl "$here/wait-subject.pl" --live 0 "$evidence/record" timeout 16 \
        strace -ff -qq -n -yy -s 4096 -o "$evidence/trace" \
        "$driver" drive run "$case_work" remove-record "$1" "$evidence/record" \
        > "$evidence/out" 2> "$evidence/err" || {
            cat "$evidence/err" >&2; die 'ignored record or live subject failed';
        }
    perl "$here/trace-sites.pl" "$reference" "$evidence/trace" "$case_work" "forged-$1" \
        > "$evidence/sites" 2> "$evidence/audit" || die 'inspect ignored record'
    cat "$evidence/audit" >&2
    [ ! -s "$evidence/audit" ] || die 'unexpected calls for an ignored record'
    equals pass "$(field class "$evidence/out")"
    equals "$case_work/run" "$(field removed "$evidence/out")"
    missing "$case_work/run"
    no_mounts
    reacquire
}

wait_passive() {
    new_case passive-wait
    started_live live
    set -- $(anchor wait W5 pselect6)
    [ "$#" -eq 3 ] || die 'no matched wait pselect6 stop'
    perl "$here/inject-call.pl" observe "$1" "$2" "$3" wait "$case_work/run/supervision" \
        "$evidence/wait.trace" "$driver" drive wait "$case_work/run" \
        > "$evidence/out" 2> "$evidence/err" &
    contender=$!
    wait_until traced_block "$evidence/wait.trace"
    listing "$evidence/record" > "$evidence/waiting" || die 'list a live supervisor during the wait'
    grep -Eq "^process $supervisor supervisor " "$evidence/waiting" || die 'wait killed the supervisor'
    equals '' "$(field waited "$evidence/out")"
    touch "$case_work/run/work/finish" || die 'release the program'
    join_owner 0
    equals pass "$(field class "$evidence/owner.out")"
    wait_until stopped_running "$contender"
    status=0; wait "$contender" || status=$?
    contender=
    equals 0 "$status"
    equals "$case_work/run" "$(field waited "$evidence/out")"
    no_processes "$evidence/record"
    reacquire
}

wait_stat_esrch() {
    new_case wait-stat-esrch
    mkdir "$case_work/run" || die 'create the wait fixture directory'
    record=$case_work/run/supervision
    set -- $(anchor wait W4 openat)
    [ "$#" -eq 3 ] || die 'no matched W4 stat open'
    TRACER_ERRNO=ESRCH perl "$here/wait-subject.pl" "$record" sh -c '
        pid=$(awk '\''$1 == "supervisor" { print $2 }'\'' "$1") || exit 1
        [ -n "$pid" ] || exit 1
        export TRACER_ERROR_PATH="/proc/$pid/stat"
        shift
        exec "$@"
    ' sh "$record" perl "$here/inject-call.pl" error "$@" wait "$record" \
        "$evidence/injected" "$driver" drive wait "$case_work/run" \
        > "$evidence/out" 2> "$evidence/err" || {
            cat "$evidence/out" "$evidence/err" >&2
            die 'ESRCH opening the vanished supervisor stat must end the wait without error'
        }
    grep -Eq "^injected error C [0-9]+ $2 $3\$" "$evidence/injected" || die 'stat fault did not fire'
    equals "$case_work/run" "$(field waited "$evidence/out")"
    rm "$record" || die 'retire the synthetic wait fixture'
    reacquire
}

mid_read() {
    site=$(awk -F '\t' '$5 == "getdents64" && $7 == "@WORK@/run/work" && $8 == "batch" {
        if (++batches == 2) { print $1, $2, $3, $4, $5, $6, $7; exit }
    }' "$t/trace-wide/sites") || die 'could not map middle of wide read'
    [ -n "$site" ] || die 'wide fixture did not produce two nonempty directory batches'
    set -- $site
    fault_case mid "$@"
}

reopen_fault() {
    site=$(awk -F '\t' '$1 == "R4.reopen" && $5 == "openat2" {
        print $1, $2, $3, $4, $5, $6, $7; exit
    }' "$t/trace-reopen/sites")
    [ -n "$site" ] || die 'no reopen fault site'
    set -- $site
    fault_case reopen "$@"
}

strace_unique_fault() {
    new_case strace-unshare
    set -- $(anchor run H3 unshare)
    [ "$#" -eq 3 ] || die 'no matched H3 unshare stop'
    timeout 20 strace -f -qq -e trace=unshare -e "inject=unshare:error=EIO:when=$3" \
        -o "$evidence/injected" "$driver" drive run "$case_work" matrix \
        > "$evidence/out" 2> "$evidence/err" || die 'strace H3 fault run'
    count=$(grep -c '(INJECTED)' "$evidence/injected") || :
    equals 1 "$count"
    equals infrastructure-error "$(field class "$evidence/out")"
    equals 'holder: unshare: Input/output error' "$(field reason "$evidence/out")"
    [ ! -s "$case_work/run/supervision" ] || die 'H3 failure started a supervisor'
    no_mounts
    reacquire
}

replacement() {
    new_case "replace-$(printf '%s' "$1" | tr / _)-$2"
    trace_driver run "$case_work" replace "$1" "$2" || die 'trace a run with a replaced entry'
    perl "$here/trace-sites.pl" "$reference" "$evidence/trace" "$case_work" links \
        > "$evidence/record" 2> "$evidence/audit" || die 'inspect replacement trace'
    [ ! -s "$evidence/audit" ] || { cat "$evidence/audit" >&2; die 'replacement let the library reach outside RUN'; }
    class=infrastructure-error
    case "$1:$2" in
        out:directory) reason='the program exited with status 0 without a statement';;
        out:*|out/statement:*) reason="command: openat2 $case_work/run/out/statement: not a regular file";;
        out/z:*) reason='result file z is not a regular file';;
        stdout:*) reason="$case_work/run/stdout is no longer the file that was created"
                    equals '' "$(field stdout "$evidence/out")";;
        supervision:*) class=pass; reason=;;
    esac
    equals "$class" "$(field class "$evidence/out")"
    equals "$reason" "$(field reason "$evidence/out")"
    case "$1:$2" in
        out:link|out/z:*) equals not-regular "$(field result-z "$evidence/out")";;
    esac
    [ -s "$evidence/record" ] || die 'no original supervision record in replacement trace'
    no_processes "$evidence/record"
    mkdir "$evidence/cleanup" || die 'create cleanup trace directory'
    timeout 15 strace -ff -qq -n -yy -s 4096 -o "$evidence/cleanup/trace" \
        "$driver" drive acquire "$case_work" > "$evidence/acquire.out" 2> "$evidence/acquire.err" ||
        die 'acquire a work directory with a replaced entry'
    equals "$case_work" "$(field acquired "$evidence/acquire.out")"
    missing "$case_work/run"
    perl "$here/trace-sites.pl" "$reference" "$evidence/cleanup/trace" "$case_work" links-acquire \
        > /dev/null 2> "$evidence/cleanup/audit" || die 'inspect cleanup trace'
    [ ! -s "$evidence/cleanup/audit" ] || {
        cat "$evidence/cleanup/audit" >&2; die 'cleanup reached an outside target';
    }
}

matrix() {
    for phase in run acquire prepare wait remove wide reopen; do
        test_case "trace the $phase fixture" baseline "$phase"
        test_case "$phase trace agrees call by call with runs.md" audit "$phase"
    done
    live_checks
    test_case 'a live supervisor is waited for without being killed on the word of its record' wait_passive
    test_case 'ESRCH opening the supervisor stat ends the wait' wait_stat_esrch
    test_case 'the deadline covers the program paused before execve' start_deadline
    test_case 'a pidfd that becomes ready after the deadline cannot give a pass' late_exit_deadline
    test_case 'a ready S9 return observed after the deadline gives a timeout' ready_before_deadline
    test_case 'S9 spends the remaining deadline and S11 adds no grace' shared_deadline
    test_case 'failed C14 mode restoration does not hand back unreadable stdout' closed_stream_fault
    test_case 'a short data limit still starts a program with a large argument vector' large_argv_startup
    test_case 'a reported failure defeats a command-side collection error' precedence
    test_case 'H9 preserves the S4 report when reading a vanished namespace' \
        prefer_start_report H9 readlink pair-report
    test_case 'H10 preserves the S4 report when its record write fails' \
        prefer_start_report H10 write pair-report-both
    test_case 'H11 preserves the S4 report when the start-pipe write meets its absence' \
        prefer_start_report H11 write pair-report
    for attempt in 1 2 3; do
        test_case "untraced S4 failure keeps its own diagnostic ($attempt)" start_read_without_trace "$attempt"
    done
    test_case 'a signal delivered before clone is handled only by the command' signal_before_clone
    test_case 'a noted handler raises at C6 before any fork' raising_handler_trace
    test_case 'a handler raising during C2 closes the recorded descriptors' raising_during_open
    test_case 'a forged live identity delays removal for at most 10 seconds' forged_wait timeout
    test_case 'an EIO during bounded removal leaves the live process and directory intact' forged_wait fault
    test_case 'a mode-000 record naming a live process starts no wait' ignore_live_record closed
    test_case 'a record of another version naming a live process starts no wait' ignore_live_record version
    test_case 'EIO on the second directory batch does not remove any entries' mid_read
    test_case 'an EIO reopening an evicted ancestor names it and permits a retry' reopen_fault
    test_case 'strace injects unshare EIO in the sole H3 tracee' strace_unique_fault
    for kind in link directory; do
        for entry in out out/statement out/z stdout supervision; do
            test_case "replace $entry with $kind; do not read outside RUN" replacement "$entry" "$kind"
        done
    done
    for phase in run acquire prepare wait remove; do run_faults "$phase"; done
    run_kills
}
