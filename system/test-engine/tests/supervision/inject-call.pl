#!/usr/bin/env perl
use strict;
use warnings;
use Errno qw(ECHILD EINTR EIO ESRCH);
use POSIX qw(WNOHANG);
use Time::HiRes qw(sleep clock_gettime CLOCK_MONOTONIC);

# x86-64 Linux. strace's when= counter is per tracee, but its rule applies to
# *all* tracees. Select exact stops on our own fork tree. Some handshake
# checks hold one tracee until the other reaches a named entry or exit.
use constant {
    SYS_PTRACE => 101, TRACEME => 0, POKEUSER => 6, SYSCALL => 24,
    SETOPTIONS => 0x4200, GETEVENTMSG => 0x4201, GET_SYSCALL_INFO => 0x420e,
    TRACE_OPTIONS => 0x10001f, WALL => 0x40000000,
    SIGTRAP_SYSCALL => 0x85, SIGSTOP => 19, SIGKILL => 9, SIGTERM => 15,
    ORIG_RAX => 120, RAX => 80, SYS_WRITE => 1, SYS_CLOSE => 3, SYS_FLOCK => 73,
    SYS_WAIT4 => 61, SYS_KILL => 62, SYS_OPENAT => 257, SYS_PSELECT6 => 270, SYS_PIDFD_OPEN => 434,
};

my ($operation, $target, $number, $when, $phase, undef, $log, @command) = @ARGV;
@command && $operation =~ /\A(?:error|signal|hold|observe|pair-kill-held|pair-kill-held-after|pair-kill-gate|both-error|pair-report|pair-report-both|command-signal|delay-ready)\z/
    && $target =~ /\A[CHSX]\z/
    && $number =~ /\A[0-9]+\z/ && $when =~ /\A[1-9][0-9]*\z/
    && $phase =~ /\A(?:run|wait|remove|prepare|acquire)\z/
    or die "usage: inject-call.pl MODE C|H|S|X SYSCALL-NR WHEN PHASE RECORD LOG COMMAND ...\n";
my $paired = $operation =~ /\Apair-/;
my %errno = (EIO => EIO, ESRCH => ESRCH);
my $error = $errno{$ENV{TRACER_ERRNO} // 'EIO'} // die "unsupported injected errno\n";
my ($gate_role, $gate_number, $gate_rank) =
    ($ENV{TRACER_GATE} // '') =~ /\A([CHSX]):([0-9]+):([1-9][0-9]*)\z/;
if ($paired || $operation eq 'both-error') {
    defined $gate_rank && $gate_role ne $target or die "the two stops must have distinct roles\n";
}
open my $evidence, '>', $log or die "$log: $!\n";
$evidence->autoflush(1);
my (%roles, %identity, %seen, %pending_error, %new_child, %early_stop, %early_exit, %gate_exit, %ending, %signal_exit);
my ($active, $fired, $gate_fired, $command_status, $held_pid, $gate_pid, $exit_pid, $resume_pid);
my $lost_forks = 0;
my ($s9, $delay_exit);

sub ptrace {
    my $answer = syscall(SYS_PTRACE, $_[0], $_[1], $_[2], $_[3]);
    $answer >= 0 or die "ptrace request $_[0] for $_[1]: $!\n";
    return $answer;
}

sub resume {
    my ($pid, $signal) = @_;
    my $answer = syscall(SYS_PTRACE, SYSCALL, $pid, 0, $signal);
    $answer >= 0 || $! == ESRCH or die "resume tracee $pid: $!\n";
}

sub fixture_kill {
    my ($pid) = @_;
    kill SIGKILL, $pid or die "kill stopped fixture tracee $pid: $!\n";
    resume($pid, 0);
}

sub pair_ready {
    return unless defined $held_pid && defined $gate_pid;
    if ($operation =~ /\Apair-report/) {
        ($exit_pid, $resume_pid) = ($held_pid, $gate_pid);
        inject_error($held_pid, $number);
        print {$evidence} "report-error $held_pid keep-stopped $gate_pid\n";
        resume($held_pid, 0);
        return;
    }
    ($exit_pid, $resume_pid) =
        $operation eq 'pair-kill-gate' ? ($gate_pid, $held_pid) : ($held_pid, $gate_pid);
    print {$evidence} "paired-kill $exit_pid keep-stopped $resume_pid\n";
    fixture_kill($exit_pid);
}

sub inject_error {
    my ($pid, $syscall) = @_;
    # Linux can report a close error after retiring the descriptor.
    ptrace(POKEUSER, $pid, ORIG_RAX, -1) unless $syscall == SYS_CLOSE;
    $pending_error{$pid} = 1;
}

sub observe_block {
    my ($pid, $syscall, @args) = @_;
    if ($syscall == SYS_FLOCK) {
        $args[1] == 2 or die "expected a blocking exclusive flock\n";
        my $path = readlink "/proc/$pid/fd/$args[0]";
        !defined($ENV{TRACER_LOCK_DIR}) || (defined $path && $path eq $ENV{TRACER_LOCK_DIR})
            or die "flock did not lock the fixture directory\n";
    }
    if ($syscall == SYS_PSELECT6) {
        $args[4] == 0 or die "the wait for a supervisor passed a time limit to pselect6\n";
    }
    resume($pid, 0);
    # This tracer is the tracee's parent. A grep subprocess of the calling
    # shell would be a sibling and could be denied /proc/PID/syscall by Yama.
    for (1 .. 400) {
        if (open my $stat, '<', "/proc/$pid/stat") {
            my $line = <$stat> // '';
            if ($line =~ /^\d+ \(.*\) S / && open my $current, '<', "/proc/$pid/syscall") {
                if ((<$current> // '') =~ /^\Q$syscall\E /) {
                    print {$evidence} "blocked $roles{$pid} $pid $syscall\n";
                    return;
                }
            }
        }
        sleep .005;
    }
    die "tracee $pid did not sleep in syscall $syscall\n";
}

sub process_identity {
    my ($pid) = @_;
    open my $stat, '<', "/proc/$pid/stat" or return;
    local $/;
    my $line = <$stat>;
    return unless defined $line && $line =~ /\A\d+ \(.*\) (.*)\n\z/s;
    return (split / /, $1)[19, 0];
}

sub start_time { return (process_identity(@_))[0] }

sub report_process {
    my ($pid, $role, $start) = @_;
    $start //= start_time($pid) // die "could not read identity of traced $role $pid\n";
    $identity{$pid} = [$role, $start];
    print {$evidence} "tracee $role $pid $start\n";
}

sub snapshot {
    my ($pid) = @_;
    print {$evidence} "returned $pid\n";
    printf {$evidence} "returned-at %.6f\n", clock_gettime(CLOCK_MONOTONIC);
    for my $member (sort { $a <=> $b } keys %identity) {
        next if $member == $pid;
        my ($role, $birth) = @{$identity{$member}};
        my ($start, $state) = process_identity($member);
        print {$evidence} "at-return $role $member $start $state\n" if defined $start && $start eq $birth;
    }
}

sub fixture_memory {
    my ($pid, $address, $length) = @_;
    open my $mem, '<:raw', "/proc/$pid/mem" or die "open fixture tracee memory: $!\n";
    defined sysseek($mem, $address, 0) or die "seek fixture tracee memory: $!\n";
    defined sysread($mem, my $bytes, $length) or die "read fixture tracee memory: $!\n";
    return $bytes;
}

sub marker {
    my ($pid, $address, $length) = @_;
    return if $length > 4096;
    my $message = fixture_memory($pid, $address, $length);
    if ($message =~ /(?:\A|\n)phase\t\Q$phase\E\n/) { $active = 1; return 1 }
    if ($message =~ /(?:\A|\n)phase\treturned\n/) { snapshot($pid); $active = 0; return 1 }
    return 0;
}

my $command = fork // die "fork tracee: $!\n";
if ($command == 0) {
    ptrace(TRACEME, 0, 0, 0);
    kill SIGSTOP, $$ or die "stop tracee before exec: $!\n";
    exec @command or die "exec $command[0]: $!\n";
}
local $SIG{ALRM} = sub { die "timed out tracing this fixture (inspect $log)\n" };
alarm 20;
waitpid($command, 0) == $command && ${^CHILD_ERROR_NATIVE} == ((SIGSTOP << 8) | 127)
    or die "tracee did not stop before exec\n";
$roles{$command} = 'C';
report_process($command, 'C');
ptrace(SETOPTIONS, $command, 0, TRACE_OPTIONS);
ptrace(SYSCALL, $command, 0, 0);
while (1) {
    my $may_release = $lost_forks && keys %early_stop;
    my $pid = waitpid(-1, WALL | ($may_release ? WNOHANG : 0));
    next if $pid < 0 && $! == EINTR;
    last if $pid < 0 && $! == ECHILD && !keys %roles;
    if ($pid == 0 && $may_release) {
        # Consume queued parent events first, so regular early stops can
        # still get their named role. A child left without its event PID
        # must nevertheless be resumed and reaped, even after C has exited.
        my ($child) = sort { $a <=> $b } keys %early_stop;
        delete $early_stop{$child};
        --$lost_forks;
        print {$evidence} "unattributed-fork-child $child\n";
        $roles{$child} = 'D';
        my $birth = start_time($child);
        report_process($child, 'D', $birth) if defined $birth;
        resume($child, 0);
        next;
    }
    $pid > 0 or die "wait for tracee: $!\n";
    my $status = ${^CHILD_ERROR_NATIVE};
    if (($status & 255) != 127) {
        print {$evidence} "ended $pid $status\n";
        $early_exit{$pid} = 1 unless exists $roles{$pid};
        delete $early_stop{$pid};
        $command_status = ($status & 127) ? 128 + ($status & 127) : $status >> 8 if $pid == $command;
        delete $roles{$pid};
        !$pending_error{$pid} or die "tracee $pid ended before its injected error was returned\n";
        if (defined $exit_pid && $pid == $exit_pid) {
            if ($operation =~ /\Apair-report/) {
                $status == 256 or die "supervisor did not report its failure and exit 1\n";
                inject_error($resume_pid, $gate_number) if $operation eq 'pair-report-both';
            } else {
                ($status & 127) == SIGKILL or die "paired tracee was not killed by SIGKILL\n";
            }
            resume($resume_pid, 0);
            print {$evidence} "resumed-after-death $resume_pid\n";
        }
        next;
    }
    !$ending{$pid} or die "tracee $pid stopped again after disappearing from ptrace\n";
    my $event = $status >> 16;
    my $signal = ($status >> 8) & 255;
    if ($event >= 1 && $event <= 3) {
        my $value = pack 'Q', 0;
        my $message = syscall(SYS_PTRACE, GETEVENTMSG, $pid, 0, $value);
        if ($message < 0 && $! == ESRCH) {
            $ending{$pid} = 1;
            ++$lost_forks;
            print {$evidence} "fork-stop-during-death $pid\n";
            next;
        }
        $message >= 0 or die "read fork event for $pid: $!\n";
        my $child = unpack 'Q', $value;
        my %child_role = (C => 'H', H => 'S', S => 'X', X => 'D', D => 'D');
        unless (delete $early_exit{$child}) {
            my $already_resumed = exists $roles{$child};
            $roles{$child} = $child_role{$roles{$pid} // ''} // die "unknown tracee parent $pid\n";
            report_process($child, $roles{$child});
            if (delete $early_stop{$child}) { resume($child, 0) }
            elsif (!$already_resumed) { $new_child{$child} = 1 }
        }
        $signal = 0;
    } elsif ($event) {
        print {$evidence} "exec X $pid\n" if ($roles{$pid} // '') eq 'X' && $event == 4;
        $signal = 0;
    } elsif ($signal == SIGSTOP && (delete($new_child{$pid}) || !exists $roles{$pid})) {
        # A newly traced child may report its first stop before the parent event.
        unless (exists $roles{$pid}) { $early_stop{$pid} = 1; next }
        $signal = 0;
    } elsif ($signal == SIGTRAP_SYSCALL) {
        my $info = "\0" x 128;
        my $information = syscall(SYS_PTRACE, GET_SYSCALL_INFO, $pid, length($info), $info);
        if ($information < 0 && $! == ESRCH) {
            # Namespace teardown or a parent-death signal can kill a tracee
            # after waitpid supplied a syscall stop. Require its terminal
            # wait status; do not turn a stale stop into the driver's status.
            $ending{$pid} = 1;
            print {$evidence} "stop-during-death $pid\n";
            next;
        }
        $information >= 0 or die "read syscall stop for $pid: $!\n";
        my $kind = unpack 'C', $info;
        if ($kind == 1) {
            my ($syscall, @args) = unpack 'x24Q7', $info;
            my $marked = $pid == $command && $syscall == SYS_WRITE && $args[0] == 1
                && marker($pid, @args[1, 2]);
            my $rank = !$marked && $active ? ++$seen{$pid}{$syscall} : 0;
            if ($rank && $phase eq 'wait' && $error == ESRCH && $fired && $pid == $command &&
                $syscall == SYS_PSELECT6) {
                die "the wait reached W5 after ESRCH opening the supervisor stat\n";
            }
            if ($rank && $operation eq 'delay-ready' && ($roles{$pid} // '') eq 'S') {
                $s9 = 1 if $syscall == SYS_PIDFD_OPEN;
                # Count the pselect6 of S9 separately from the reads of the exec pipe.
                $rank = $s9 ? 1 : 0 if $syscall == SYS_PSELECT6;
            }
            if ($rank && ($roles{$pid} // '') eq 'S' && ($args[0] & 0xffffffff) == 0xffffffff) {
                if ($syscall == SYS_KILL && $args[1] == SIGKILL) {
                    print {$evidence} "cleanup-kill S $pid\n";
                } elsif ($syscall == SYS_WAIT4) {
                    print {$evidence} "cleanup-wait S $pid\n";
                }
            }
            if ($rank && !$fired && ($roles{$pid} // '') eq $target && $syscall == $number && $rank == $when) {
                print {$evidence} "injected $operation $target $pid $number $when\n";
                $fired = 1;
                if ($operation eq 'signal') { fixture_kill($pid); next }
                if ($operation eq 'observe') { observe_block($pid, $syscall, @args); next }
                if ($operation eq 'hold') { next } # the supervisor must end the stopped program
                if ($operation eq 'delay-ready') { $delay_exit = $pid }
                elsif ($operation eq 'command-signal') { $signal_exit{$pid} = $syscall }
                elsif ($paired) {
                    $held_pid = $pid;
                    pair_ready();
                    next;
                } else {
                    if (defined(my $path = $ENV{TRACER_ERROR_PATH})) {
                        $syscall == SYS_OPENAT &&
                            fixture_memory($pid, $args[1], length($path) + 1) eq "$path\0"
                            or die "expected to inject openat of $path\n";
                    }
                    inject_error($pid, $syscall);
                }
            }
            if ($rank && defined $gate_rank && !$gate_fired && ($roles{$pid} // '') eq $gate_role
                && $syscall == $gate_number && $rank == $gate_rank) {
                print {$evidence} "gate $gate_role $pid $syscall $rank\n";
                $gate_fired = 1;
                if ($operation eq 'both-error') { inject_error($pid, $syscall) }
                elsif ($operation eq 'error') {
                    my $expected = $ENV{TRACER_GATE_PATH} // die "missing retry pathname\n";
                    $fired && $syscall == SYS_OPENAT or die "expected openat after the error\n";
                    fixture_memory($pid, $args[1], length($expected) + 1) eq "$expected\0"
                        or die "openat after the error did not reopen $expected\n";
                }
                elsif ($operation eq 'command-signal') {
                    my $witness = $ENV{TRACER_SIGNAL_WITNESS} // die "missing handler witness pathname\n";
                    open my $got, '<', $witness or die "command had not handled its signal before clone: $!\n";
                    local $/;
                    (<$got> // '') eq "$pid\n" or die "wrong handler witness before clone\n";
                }
                elsif ($operation eq 'hold' || $operation eq 'delay-ready') {
                    printf {$evidence} "deadline-start %.6f\n", clock_gettime(CLOCK_MONOTONIC);
                }
                elsif ($operation eq 'pair-kill-held-after') { $gate_exit{$pid} = 1 }
                else {
                    $gate_pid = $pid;
                    pair_ready();
                    next;
                }
            }
        } elsif ($kind == 2) {
            if (delete $pending_error{$pid}) { ptrace(POKEUSER, $pid, RAX, -$error) }
            if (defined $delay_exit && $pid == $delay_exit) {
                unpack('x24q', $info) > 0 or die "S9 did not observe a ready pidfd\n";
                my $ready = clock_gettime(CLOCK_MONOTONIC);
                printf {$evidence} "deadline-ready %.6f\n", $ready;
                # Stay at syscall exit for more than this fixture's entire 1500 ms budget.
                while (my $left = $ready + 1.7 - clock_gettime(CLOCK_MONOTONIC)) {
                    last if $left <= 0;
                    sleep $left;
                }
                printf {$evidence} "deadline-resume %.6f\n", clock_gettime(CLOCK_MONOTONIC);
                undef $delay_exit;
            }
            if (defined(my $call = delete $signal_exit{$pid})) {
                my $result = unpack('x24q', $info);
                $result >= 0 or die "fixture syscall $call did not succeed before the signal\n";
                print {$evidence} "signal-at-exit $pid $call $result\n";
                kill SIGTERM, $pid or die "signal command before fork: $!\n";
            }
            if (delete $gate_exit{$pid}) {
                my $result = unpack 'x24q', $info;
                $result >= 0 or die "paired gate syscall did not succeed\n";
                $gate_pid = $pid;
                pair_ready();
                next;
            }
        }
        $signal = 0;
    }
    resume($pid, $signal);
}
alarm 0;
$fired or die "requested role/syscall/occurrence never reached (inspect $log)\n";
!defined $gate_rank || $gate_fired or die "requested gate never reached (inspect $log)\n";
exit($command_status // die "no command exit status\n");
