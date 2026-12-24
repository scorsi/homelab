# Sourced by run.sh. Fixed families come from runs.md; the baseline only
# translates libc calls to Linux syscall numbers and locates repeated calls.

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
            started_live live
            trace_driver wait "$case_work/run" || die 'trace all steps of the wait on a real supervisor'
            equals "$case_work/run" "$(field waited "$evidence/out")"
            join_owner 0
            equals 'no outcome: the holder exited with status 1' "$(field reason "$evidence/owner.out")"
            no_processes "$evidence/record"
            ;;
        remove)
            trace_driver remove "$case_work" "$2" || die 'trace successful removal'
            equals "$case_work/run" "$(field removed "$evidence/out")"
            missing "$case_work/run"
            ;;
        *) die "unknown trace phase $1";;
    esac
    phase=$1
    perl "$here/trace-sites.pl" "$reference" "$evidence/trace" "$case_work" "$phase" \
        > "$evidence/sites" 2> "$evidence/audit" || die "map $phase trace to documented sites"
    [ -s "$evidence/sites" ] || die "no trace sites for $phase"
    reacquire
}

baseline_wide() {
    new_case trace-wide
    trace_driver remove "$case_work" wide || die 'trace a wide removal'
    equals "$case_work/run" "$(field removed "$evidence/out")"
    missing "$case_work/run"
    perl "$here/trace-sites.pl" "$reference" "$evidence/trace" "$case_work" remove \
        > "$evidence/sites" 2> "$evidence/audit" || die 'map wide removal sites'
}

audit() {
    [ -f "$t/trace-$1/audit" ] || die "no baseline audit for $1"
    cat "$t/trace-$1/audit" >&2
    if grep -q '^FAIL ' "$t/trace-$1/audit"; then
        die "$1 trace disagrees with runs.md"
    fi
}

# Verify the process-specific injection fired exactly once; an unexplained
# failure/termination of the fixture cannot be mistaken for an injection.
injected() {
    operation=$1 target_role=$2 syscall=$3 ordinal=$4 inject_phase=$5; shift 5
    status=0
    perl "$here/inject-call.pl" "$operation" "$target_role" "$syscall" "$ordinal" \
        "$inject_phase" "$case_work/run/supervision" "$evidence/injected" "$driver" drive "$@" \
        > "$evidence/out" 2> "$evidence/err" || status=$?
    count=$(grep -Ec "^injected $operation $target_role [0-9]+ $syscall $ordinal\$" "$evidence/injected") || :
    equals 1 "$count"
}

no_tracees() (
    # A supervisor can remain briefly as a zombie without a namespace. A
    # supervisor stopped before writing the record cannot have started a program.
    # All other tracees have to be gone already when the run reports its return.
    ! grep -Eq '^at-return [HXD] ' "$evidence/injected" ||
        die 'run returned with a holder, program or descendant still traced'
    ! grep -Eq '^observed (process|namespace) ' "$evidence/injected" ||
        die 'independent listing found a process or namespace at run return'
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
    # Replace only the explicitly variable WORK and PID pieces of the oracle.
    # The errno, process and libc call are literal; match the entire diagnostic.
    WORK_PATH=$case_work ACTUAL=$actual perl -e '
        my ($who, $call, $path, $direct) = @ARGV;
        my $prefix = quotemeta("$who: $call");
        my $suffix = quotemeta(": Input/output error");
        my $middle = "";
        if ($path ne "-") {
            $path =~ s/\@WORK\@/$ENV{WORK_PATH}/g;
            $middle = " " . join("[1-9][0-9]*", map { quotemeta } split(/\@PID\@/, $path, -1));
        } elsif ($direct) {
            # The prose requires a path in these cases without naming which
            # absolute path belongs to an fd-only call, e.g. pidfd_open.
            $middle = " /[^\\n]+";
        }
        $ENV{ACTUAL} =~ /\A$prefix$middle$suffix\z/ or die "unexpected diagnostic: [$ENV{ACTUAL}]\n";
    ' "$who" "$call" "$path" "$5" || die "$diagnostic_key does not name $who: $call"
)

fault_case() {
    phase=$1 step=$2 role=$3 number=$4 ordinal=$5 call=$6 policy=$7 path=$8
    name="fault-$phase-$step-$call-$number-$ordinal"
    new_case "$name"
    case "$role" in C) who=command;; H) who=holder;; S) who=supervisor;; X) who=program;; esac
    path_convention=0
    case "$phase" in
        run) set -- run "$case_work" matrix; key=reason; expected_status=0;;
        wait) started_live live; set -- wait "$case_work/run"; key=wait-error; expected_status=1;;
        remove|mid) set -- remove "$case_work" small; key=remove-error; expected_status=1;;
    esac
    if [ "$phase" = mid ]; then set -- remove "$case_work" wide; fi
    if [ "$phase" = wait ] || [ "$phase" = remove ] || [ "$phase" = mid ]; then
        case "$call" in pidfd_send_signal|select) ;; *) path_convention=1;; esac
    fi
    requested_phase=$phase
    [ "$phase" != mid ] || requested_phase=remove
    injected error "$role" "$number" "$ordinal" "$requested_phase" "$@"
    equals "$expected_status" "$status"
    case "$phase" in
        run)
            equals infrastructure-error "$(field class "$evidence/out")"
            no_tracees || die 'tracee survived the run'
            ;;
        wait)
            # A refused wait can leave its live subject intact if the error was
            # before (or from) pidfd_send_signal. Finish the real fixture only
            # after checking the returned error and before checking for residue.
            ;;
        remove|mid) [ -d "$case_work/run" ] || die 'failed removal discarded RUN';;
    esac
    if [ "$policy" = lost ]; then
        equals 'no outcome: the holder exited with status 1' "$(field "$key" "$evidence/out")"
    else
        check_diagnostic "$key" "$who" "$call" "$path" "$path_convention"
    fi
    if [ "$phase" = wait ]; then
        touch "$case_work/run/work/finish" || die 'finish the wait fixture'
        join_owner 0
        no_processes "$evidence/record"
    else
        no_processes "$case_work/run/supervision"
    fi
    if [ "$phase" = mid ]; then
        count=$(find "$case_work/run/work" -maxdepth 1 -type f | wc -l)
        [ "$count" -eq 1501 ] || die 'entries were removed from a partly read directory'
        equals 'keep on a failed directory read' "$(cat "$case_work/run/work/sentinel")"
    fi
    reacquire
}

kill_case() {
    step=$1 role=$2 number=$3 ordinal=$4
    new_case "kill-$step"
    injected signal "$role" "$number" "$ordinal" run run "$case_work" matrix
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
    no_tracees || die 'tracee survived the run'
    case "$role:$step" in
        H:H11) class=pass; reason=;; # H11 is after the already written outcome.
        H:*) class=infrastructure-error; reason='no outcome: the holder was killed by signal 9';;
        S:S1|S:S2) class=infrastructure-error; reason='';; # Can race the holder's H7 reads.
        S:*) class=infrastructure-error; reason='no outcome: the holder exited with status 1';;
        X:*) class=infrastructure-error; reason='the program was killed by signal 9 without a statement';;
    esac
    equals "$class" "$(field class "$evidence/out")"
    case "$step" in
        S1|S2)
            [ -n "$(field reason "$evidence/out")" ] || die 'early supervisor death has no reason'
            ;;
        *) equals "$reason" "$(field reason "$evidence/out")";;
    esac
    no_processes "$case_work/run/supervision"
    reacquire
}

run_faults() {
    phase=$1
    sites=$t/trace-$phase/sites
    [ -s "$sites" ] || { failures=$((failures + 1)); printf 'FAIL no %s fault sites\n' "$phase" >&2; return; }
    tab=$(printf '\t')
    while IFS="$tab" read -r step role number ordinal call policy path detail; do
        case "$policy" in
            diagnostic|lost)
                test_case "$phase $step $role $call occurrence $ordinal: EIO" \
                    fault_case "$phase" "$step" "$role" "$number" "$ordinal" "$call" "$policy" "$path"
                ;;
            no-error|unspecified)
                printf 'NO ERROR ORACLE %s %s %s (%s)\n' "$step" "$role" "$call" "$policy"
                ;;
        esac
    done < "$sites"
}

run_kills() {
    sites=$t/trace-run/sites
    [ -s "$sites" ] || { failures=$((failures + 1)); printf 'FAIL no kill sites\n' >&2; return; }
    # First documented syscall at each reachable step. C8/C9 follow the
    # holder wait, so the routine trace has only C alive at those steps.
    awk -F '\t' '
        $1 ~ /^(C[5-8]|C9[.]W[1-6]|[HSX][0-9]+)$/ {
            n=$1; sub(/^C9[.].*/, "C9", n);
            if (!seen[n]++) print n, $2, $3, $4
        }
    ' "$sites" > "$t/kill-sites"
    while read -r step role number ordinal; do
        test_case "$step $role: SIGKILL at entry" kill_case "$step" "$role" "$number" "$ordinal"
    done < "$t/kill-sites"
}

mid_read() {
    site=$(awk -F '\t' '$5 == "getdents64" && $7 == "@WORK@/run/work" && $8 == "batch" {
        if (++batches == 2) { print $1, $2, $3, $4, $5, $6, $7; exit }
    }' "$t/trace-wide/sites") || die 'could not map middle of wide read'
    [ -n "$site" ] || die 'wide fixture did not produce two nonempty directory batches'
    # Only the constant @WORK@ and fixture-relative suffix are decoded here.
    set -- $site
    fault_case mid "$@"
}

strace_unique_fault() {
    new_case strace-unshare
    timeout 20 strace -f -qq -e trace=unshare -e inject=unshare:error=EIO:when=1 \
        -o "$evidence/injected" "$driver" drive run "$case_work" matrix \
        > "$evidence/out" 2> "$evidence/err" || die 'strace H2 fault run'
    count=$(grep -c '(INJECTED)' "$evidence/injected") || :
    equals 1 "$count"
    equals infrastructure-error "$(field class "$evidence/out")"
    equals 'holder: unshare: Input/output error' "$(field reason "$evidence/out")"
    [ ! -s "$case_work/run/supervision" ] || die 'H2 failure started a supervisor'
    no_mounts
    reacquire
}

matrix() {
    test_case 'record a normal run for the C/H/S/X audit' baseline run
    test_case 'C/H/S/X trace matches the documented calls; every creator is in RUN' audit run
    test_case 'record wait operations on a live supervisor' baseline wait
    test_case 'trace includes all six wait operations' audit wait
    test_case 'record a complete removal' baseline remove small
    test_case 'trace includes the documented removal operations' audit remove
    test_case 'record removal of a directory spanning multiple batches' baseline_wide
    test_case 'EIO on the second directory batch does not remove any of that directory’s entries' mid_read
    test_case 'strace unshare injection in the sole H2 tracee' strace_unique_fault
    run_faults run
    run_faults wait
    run_faults remove
    run_kills
}
