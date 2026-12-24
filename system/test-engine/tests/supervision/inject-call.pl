#!/usr/bin/env perl
use strict;
use warnings;
use Errno qw(EINTR ESRCH);

# x86-64 Linux. strace's when= counter is per tracee, but its rule applies to
# *all* tracees. Select one member of our own fork tree, at one syscall-entry
# stop, so a close/read/wait in another member cannot take the intended fault.
use constant {
    SYS_PTRACE => 101, TRACEME => 0, POKEUSER => 6, SYSCALL => 24,
    SETOPTIONS => 0x4200, GETEVENTMSG => 0x4201, GET_SYSCALL_INFO => 0x420e,
    TRACE_OPTIONS => 0x10001f, WALL => 0x40000000,
    SIGTRAP_SYSCALL => 0x85, SIGSTOP => 19, SIGKILL => 9,
    ORIG_RAX => 120, RAX => 80, SYS_WRITE => 1, SYS_CLOSE => 3,
};

my ($operation, $target, $number, $when, $phase, $record, $log, @command) = @ARGV;
@command && $operation =~ /\A(?:error|signal)\z/ && $target =~ /\A[CHSX]\z/
    && $number =~ /\A[0-9]+\z/ && $when =~ /\A[1-9][0-9]*\z/
    && $phase =~ /\A(?:run|wait|remove)\z/
    or die "usage: inject-call.pl error|signal C|H|S|X SYSCALL-NR WHEN run|wait|remove RECORD LOG COMMAND ...\n";
open my $evidence, '>', $log or die "$log: $!\n";
$evidence->autoflush(1);
(my $directory = $0) =~ s{/[^/]+\z}{};
my (%roles, %identity, %seen, %pending_error, %new_child, %early_stop, $active, $fired, $command_status);

sub ptrace {
    my $answer = syscall(SYS_PTRACE, $_[0], $_[1], $_[2], $_[3]);
    $answer >= 0 or die "ptrace request $_[0] for $_[1]: $!\n";
    return $answer;
}

sub start_time {
    my ($pid) = @_;
    open my $stat, '<', "/proc/$pid/stat" or return;
    local $/;
    my $line = <$stat>;
    return unless defined $line && $line =~ /\A\d+ \(.*\) (.*)\n\z/s;
    return (split / /, $1)[19];
}

sub report_process {
    my ($pid, $role) = @_;
    my $start = start_time($pid) // die "could not read identity of traced $role $pid\n";
    $identity{$pid} = [$role, $start];
    print {$evidence} "tracee $role $pid $start\n";
}

sub snapshot {
    my ($pid) = @_;
    print {$evidence} "returned $pid\n";
    for my $member (sort { $a <=> $b } keys %identity) {
        next if $member == $pid;
        my ($role, $birth) = @{$identity{$member}};
        my $start = start_time($member);
        print {$evidence} "at-return $role $member $start\n" if defined $start && $start eq $birth;
    }
    return unless -s $record;
    open my $list, '-|', $^X, "$directory/list-run.pl", 'processes', $record
        or die "start independent process listing: $!\n";
    print {$evidence} "observed $_" while <$list>;
    close $list or die "independent process listing failed\n";
}

sub marker {
    my ($pid, $address, $length) = @_;
    return if $length > 4096;
    open my $mem, '<:raw', "/proc/$pid/mem" or die "open tracee memory for fixture marker: $!\n";
    defined sysseek($mem, $address, 0) or die "seek fixture marker: $!\n";
    defined sysread($mem, my $message, $length) or die "read fixture marker: $!\n";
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
while (keys %roles) {
    my $pid = waitpid(-1, WALL);
    next if $pid < 0 && $! == EINTR;
    $pid > 0 or die "wait for tracee: $!\n";
    my $status = ${^CHILD_ERROR_NATIVE};
    if (($status & 255) != 127) {
        print {$evidence} "ended $pid $status\n";
        $command_status = ($status & 127) ? 128 + ($status & 127) : $status >> 8 if $pid == $command;
        delete $roles{$pid};
        next;
    }
    my $event = $status >> 16;
    my $signal = ($status >> 8) & 255;
    if ($event >= 1 && $event <= 3) {
        my $value = pack 'Q', 0;
        ptrace(GETEVENTMSG, $pid, 0, $value);
        my $child = unpack 'Q', $value;
        my %child_role = (C => 'H', H => 'S', S => 'X', X => 'D', D => 'D');
        $roles{$child} = $child_role{$roles{$pid} // ''} // die "unknown tracee parent $pid\n";
        report_process($child, $roles{$child});
        if (delete $early_stop{$child}) { ptrace(SYSCALL, $child, 0, 0) }
        else { $new_child{$child} = 1 }
        $signal = 0;
    } elsif ($event) {
        $signal = 0; # exec event
    } elsif ($signal == SIGSTOP && (delete($new_child{$pid}) || !exists $roles{$pid})) {
        # A newly traced child may report its first stop before the parent event.
        unless (exists $roles{$pid}) { $early_stop{$pid} = 1; next }
        $signal = 0;
    } elsif ($signal == SIGTRAP_SYSCALL) {
        my $info = "\0" x 128;
        ptrace(GET_SYSCALL_INFO, $pid, length($info), $info);
        my $kind = unpack 'C', $info;
        if ($kind == 1) {
            my ($syscall, @args) = unpack 'x24Q7', $info;
            my $marked = $pid == $command && $syscall == SYS_WRITE && $args[0] == 1
                && marker($pid, @args[1, 2]);
            if (!$marked && $active && !$fired && ($roles{$pid} // '') eq $target && $syscall == $number
                && ++$seen{$pid} == $when) {
                print {$evidence} "injected $operation $target $pid $number $when\n";
                $fired = 1;
                if ($operation eq 'signal') {
                    kill SIGKILL, $pid or die "kill stopped fixture tracee $pid: $!\n";
                } else {
                    # A Linux close can report EIO after retiring its descriptor.
                    # Preserve that side effect (especially for pipe write ends).
                    ptrace(POKEUSER, $pid, ORIG_RAX, -1) unless $syscall == SYS_CLOSE;
                    $pending_error{$pid} = 1;
                }
            }
        } elsif ($kind == 2 && delete $pending_error{$pid}) {
            ptrace(POKEUSER, $pid, RAX, -5); # EIO
        }
        $signal = 0;
    }
    my $resumed = syscall(SYS_PTRACE, SYSCALL, $pid, 0, $signal);
    $resumed >= 0 || $! == ESRCH or die "resume tracee $pid: $!\n";
}
alarm 0;
$fired or die "requested role/syscall/occurrence never reached (inspect $log)\n";
exit($command_status // die "no command exit status\n");
