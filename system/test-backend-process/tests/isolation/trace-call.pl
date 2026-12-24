#!/usr/bin/env perl
use strict;
use warnings;
use Errno qw(EINTR ESRCH);
use Time::HiRes qw(sleep);

# Same Linux ptrace interface as test-engine/tests/supervision/inject-call.pl.
# Trace only the fixture launched here. strace's per-tracee counters alone
# cannot select R, H, F or K when more than one reaches the same rank.
use constant {
    PTRACE => 101, TRACEME => 0, SYSCALL => 24, POKEUSER => 6,
    SETOPTIONS => 0x4200, GETEVENTMSG => 0x4201, GET_SYSCALL_INFO => 0x420e,
    OPTIONS => 0x10001f, WALL => 0x40000000,
    SIGSTOP => 19, SIGKILL => 9, ORIG_RAX => 120, RAX => 80, RDI => 112,
};

my %names = (
    0=>'read', 1=>'write', 2=>'open', 3=>'close', 5=>'fstat', 8=>'lseek', 9=>'mmap',
    10=>'mprotect', 11=>'munmap', 12=>'brk', 13=>'rt_sigaction', 14=>'rt_sigprocmask',
    15=>'rt_sigreturn', 16=>'ioctl', 17=>'pread64', 21=>'access', 23=>'select',
    25=>'mremap', 28=>'madvise', 32=>'dup', 33=>'dup2', 35=>'nanosleep', 39=>'getpid',
    56=>'clone', 57=>'fork', 58=>'vfork', 59=>'execve', 60=>'exit', 61=>'wait4',
    62=>'kill', 72=>'fcntl', 80=>'chdir', 82=>'rename', 83=>'mkdir', 84=>'rmdir',
    87=>'unlink', 89=>'readlink', 90=>'chmod', 91=>'fchmod', 95=>'umask', 97=>'getrlimit',
    102=>'getuid', 104=>'getgid', 107=>'geteuid', 108=>'getegid', 109=>'setpgid',
    110=>'getppid', 126=>'capset', 157=>'prctl', 158=>'arch_prctl', 160=>'setrlimit', 165=>'mount',
    166=>'umount2', 186=>'gettid', 202=>'futex', 217=>'getdents64', 218=>'set_tid_address',
    228=>'clock_gettime', 230=>'clock_nanosleep', 231=>'exit_group', 257=>'openat',
    258=>'mkdirat', 262=>'newfstatat', 263=>'unlinkat', 264=>'renameat', 266=>'symlinkat',
    267=>'readlinkat', 268=>'fchmodat', 270=>'pselect6', 271=>'ppoll', 272=>'unshare',
    273=>'set_robust_list', 292=>'dup3', 293=>'pipe2', 302=>'prlimit64', 316=>'renameat2',
    318=>'getrandom', 334=>'rseq', 424=>'pidfd_send_signal', 434=>'pidfd_open',
    435=>'clone3', 436=>'close_range', 437=>'openat2', 442=>'mount_setattr',
);

my ($phase, $log, $selection, @command) = @ARGV;
@command && $phase =~ /\A(?:open|start|run|read|export)\z/
    or die "usage: trace-call.pl PHASE TRACE ROLE:CALL:RANK:ACTION|- COMMAND ...\n";
my @requests;
if ($selection ne '-') {
    for (split /,/, $selection) {
        my ($role, $call, $rank, $action, $stream_site) =
            /\A([RHFK]):([a-z0-9_]+):(\*|[1-9][0-9]*):(EIO|EACCES|EINTR|kill|exit37|delay)(?::(R(?:7|10|12)\.(?:report|output|error)|R10\.poll))?\z/
            or die "invalid selection $_\n";
        $rank ne '*' || ($role eq 'R' && $action =~ /\A(?:EIO|EACCES)\z/ && $call =~ /\A(?:pidfd_send_signal|kill)\z/)
            or die "wildcard is only for the runner's unkillable fixture\n";
        push @requests, { role=>$role, call=>$call, rank=>$rank, action=>$action, site=>$stream_site };
    }
}
open my $out, '>', $log or die "open $log: $!\n";
$out->autoflush(1);
my (%roles, %seen, %named, %entry, %pending, %delay, %early, %new, %executed, %pipes);
my ($active, $returned, $status, $go, $held_poll, $helper_exited, $joined_helper, $foreign_write);
my %child = (outer=>'holder', holder=>'supervisor', supervisor=>'R', R=>'H', H=>'F', F=>'K', K=>'D', D=>'D');

sub ptrace {
    my $value = syscall(PTRACE, $_[0], $_[1], $_[2], $_[3]);
    $value >= 0 or die "ptrace request $_[0] for $_[1]: $!\n";
    return $value;
}

sub resume {
    my ($pid, $signal) = @_;
    syscall(PTRACE, SYSCALL, $pid, 0, $signal) >= 0 || $! == ESRCH
        or die "resume $pid: $!\n";
}

sub memory {
    my ($pid, $address, $length) = @_;
    return '' if !$address || !$length;
    open my $mem, '<:raw', "/proc/$pid/mem" or return '';
    defined sysseek $mem, $address, 0 or return '';
    my $message;
    return defined sysread($mem, $message, $length) ? $message : '';
}

sub fd_path {
    my ($pid, $fd) = @_;
    my $name = $fd == -100 ? "cwd" : "fd/$fd";
    return readlink("/proc/$pid/$name") // '-';
}

sub file_arg {
    my ($pid, $descriptor, $address) = @_;
    my ($path) = split /\0/, memory($pid, $address, 4096), 2;
    return '-' unless defined $path;
    return $path if $path =~ m{\A/};
    my $base = fd_path($pid, $descriptor);
    return $base if $path eq '' || $path eq '.';
    $path =~ s{\A\./}{};
    return "$base/$path";
}

sub object {
    my ($pid, $call, @a) = @_;
    my @signed = map { unpack 'l', pack 'L', $_ } @a;
    if ($call =~ /\A(?:openat2?|mkdirat|newfstatat|readlinkat|mount_setattr|unlinkat|fchmodat)\z/) {
        return file_arg($pid, $signed[0], $a[1]);
    }
    if ($call =~ /\A(?:open|mkdir|chdir|readlink|unlink|chmod|execve)\z/) {
        return file_arg($pid, -100, $a[0]);
    }
    if ($call eq 'rename') { return file_arg($pid, -100, $a[1]); }
    if ($call eq 'renameat' || $call eq 'renameat2') { return file_arg($pid, $signed[2], $a[3]); }
    if ($call eq 'symlinkat') { return file_arg($pid, $signed[1], $a[2]); }
    if ($call eq 'mount') { return file_arg($pid, -100, $a[1]); }
    if ($call =~ /\A(?:read|write|close|fstat|fchmod|pread64|getdents64|lseek|fcntl)\z/) {
        return fd_path($pid, $signed[0]);
    }
    return '-';
}

sub alive {
    my ($pid) = @_;
    open my $stat, '<', "/proc/$pid/stat" or return;
    return (<$stat> // '') =~ /^\d+ \(.*\) [^ZX] /;
}

sub writes_file {
    my ($pid, $call, @args) = @_;
    my $flags;
    if ($call eq 'open') { $flags = $args[1]; }
    if ($call eq 'openat') { $flags = $args[2]; }
    if ($call eq 'openat2') {
        my $how = memory($pid, $args[2], 8);
        $flags = unpack 'Q', $how if length($how) == 8;
    }
    return ($flags & (3 | 64 | 512)) != 0 if defined $flags;
    return $call =~ /\A(?:write|mkdir(?:at)?|rename(?:at2?)?|symlinkat|unlink(?:at)?|chmod|fchmod|fchmodat)\z/;
}

sub inside_fixture {
    my ($role, $path, $run) = @_;
    return 1 unless $path =~ m{\A/};
    return 1 if $path eq '/dev/null';
    return 1 if $role eq 'H' && $path =~ m{\A/proc/(?:self|[0-9]+)/(?:setgroups|uid_map|gid_map)\z};
    my @normal;
    for (split '/', $path) {
        next if $_ eq '' || $_ eq '.';
        $_ eq '..' ? pop @normal : push @normal, $_;
    }
    my $resolved = '/' . join '/', @normal;
    return $resolved eq $run || index($resolved, "$run/") == 0;
}

my $root = fork // die "fork tracee: $!\n";
if ($root == 0) {
    ptrace(TRACEME, 0, 0, 0);
    kill SIGSTOP, $$ or die "stop fixture: $!\n";
    exec @command or die "exec $command[0]: $!\n";
}
local $SIG{ALRM} = sub { die "timed out tracing this fixture (inspect $log)\n" };
alarm 35;
waitpid($root, 0) == $root && ${^CHILD_ERROR_NATIVE} == ((SIGSTOP << 8) | 127)
    or die "tracee did not stop before exec\n";
$roles{$root} = 'outer';
ptrace(SETOPTIONS, $root, 0, OPTIONS);
resume($root, 0);

while (keys %roles) {
    my $pid = waitpid(-1, WALL);
    next if $pid < 0 && $! == EINTR;
    $pid > 0 or die "wait for fixture tracee: $!\n";
    my $state = ${^CHILD_ERROR_NATIVE};
    if (($state & 255) != 127) {
        print {$out} join("\t", 'exit', $roles{$pid} // '?', $pid, $state), "\n";
        $status = ($state & 127) ? 128 + ($state & 127) : $state >> 8 if $pid == $root;
        if ($roles{$pid} eq 'H') {
            $helper_exited = 1;
            if (defined $held_poll) { resume($held_poll, 0); undef $held_poll; }
        }
        delete $roles{$pid};
        next;
    }
    my $signal = ($state >> 8) & 255;
    my $event = $state >> 16;
    if ($event >= 1 && $event <= 3) {
        my $buffer = pack 'Q', 0;
        ptrace(GETEVENTMSG, $pid, 0, $buffer);
        my $new_pid = unpack 'Q', $buffer;
        my $role = $child{$roles{$pid}} // die "unknown parent role of $pid\n";
        $roles{$new_pid} = $role;
        print {$out} join("\t", 'child', $role, $new_pid, $pid), "\n";
        if (delete $early{$new_pid}) { resume($new_pid, 0); }
        else { $new{$new_pid} = 1; }
        $signal = 0;
    } elsif ($event) {
        $executed{$pid} = 1 if $event == 4 && $roles{$pid} eq 'K';
        $signal = 0;
    } elsif ($signal == SIGSTOP && (delete($new{$pid}) || !exists $roles{$pid})) {
        unless (exists $roles{$pid}) { $early{$pid} = 1; next; }
        $signal = 0;
    } elsif ($signal == 0x85) {
        my $info = "\0" x 128;
        my $information = syscall(PTRACE, GET_SYSCALL_INFO, $pid, length($info), $info);
        # Another tracee can die with its PID namespace between waitpid
        # reporting this stop and our query. Its exit is still waitable.
        next if $information < 0 && $! == ESRCH;
        $information >= 0 or die "get syscall info for $pid: $!\n";
        my $kind = unpack 'C', $info;
        my $role = $roles{$pid};
        if ($kind == 1) {
            my ($number, @args) = unpack 'x24Q7', $info;
            my $call = $names{$number} // "syscall-$number";
            my $mark = $role eq 'R' && $call eq 'write' && $args[0] == 1 && $args[2] <= 64
                ? memory($pid, $args[1], $args[2]) : '';
            if ($mark eq "begin $phase\n") {
                $active = 1;
                print {$out} "begin\t$phase\t$pid\n";
            } elsif ($mark eq "end $phase\n") {
                print {$out} "end\t$phase\t$pid\n";
                my @left = grep { $roles{$_} =~ /\A[HFKD]\z/ && alive($_) } keys %roles;
                if ($ENV{PROCESS_TRACE_UNKILLABLE}) {
                    for my $expected (qw(H F K)) {
                        grep($roles{$_} eq $expected, @left)
                            or die "$expected was not alive at unkillable return\n";
                    }
                } else {
                    die "backend returned with live tracees: @left\n" if @left;
                }
                $active = 0;
                $returned = 1;
            } elsif ($active && $role =~ /\A[RHFK]\z/ && !$executed{$pid}) {
                my $rank = ++$seen{$pid}{$call};
                my $path = object($pid, $call, @args);
                $path =~ tr/\n\t/  /;
                my $channel = $path =~ /\/environment-sample\.stdout\z/ ? 'output'
                    : $path =~ /\/environment-sample\.stderr\z/ ? 'error' : ($pipes{$path} // '-');
                my $wait = $joined_helper ? 'R12' : $go ? 'R10' : 'R7';
                my $site = $role eq 'R' && $channel =~ /\A(?:report|output|error)\z/
                    && $call =~ /\A(?:read|write)\z/ ? "$wait.$channel" : '-';
                $site = 'R10.poll' if $role eq 'R' && $call eq 'pselect6' && $wait eq 'R10';
                my $named_rank = $site eq '-' ? '-' : ++$named{$call}{$site};
                my $descriptor = $call eq 'openat2' || $call eq 'close' ? $args[0] : '-';
                my $length = '-';
                if ($call eq 'openat2') {
                    my ($arg) = split /\0/, memory($pid, $args[1], 4096), 2;
                    $length = length($arg // '');
                }
                print {$out} join("\t", 'call', $role, $pid, $call, $rank, $path,
                    $channel, $site, $named_rank, $descriptor, $length), "\n";
                $entry{$pid} = [$call, $rank, $args[0], $path, writes_file($pid, $call, @args)];
                $go = 1 if $role eq 'R' && $call eq 'write' && $channel eq 'go';
                for my $request (@requests) {
                    next if ($request->{hit} && $request->{rank} ne '*') ||
                        $request->{role} ne $role || $request->{call} ne $call;
                    next if defined $request->{site}
                        ? ($request->{site} ne $site || $request->{rank} != $named_rank)
                        : ($request->{rank} ne '*' && $request->{rank} != $rank);
                    my $action = $request->{action};
                    print {$out} join("\t", 'selected', $role, $pid, $call, $rank, $action, $path, $channel), "\n";
                    $request->{hit} = 1;
                    if ($action eq 'kill') {
                        kill SIGKILL, $pid or die "kill fixture tracee $pid: $!\n";
                    } elsif ($action eq 'exit37') {
                        ptrace(POKEUSER, $pid, ORIG_RAX, 231);
                        ptrace(POKEUSER, $pid, RDI, 37);
                    } elsif ($action eq 'delay') {
                        $delay{$pid} = 1;
                    } else {
                        # Linux retires an fd even when close reports EIO.
                        ptrace(POKEUSER, $pid, ORIG_RAX, -1) unless $call eq 'close';
                        $pending{$pid} = { EIO => -5, EACCES => -13, EINTR => -4 }->{$action};
                    }
                    last;
                }
                if ($ENV{PROCESS_TRACE_UNKILLABLE} && $role eq 'R') {
                    if ($call eq 'wait4') {
                        die "unkillable wait4 can block\n" unless $args[2] == 1; # WNOHANG
                    } elsif ($call eq 'clock_nanosleep') {
                        my $duration = memory($pid, $args[2], 16);
                        die "unkillable retry did not sleep for 10 ms\n"
                            unless length($duration) == 16 && unpack('q', $duration) == 0 &&
                                unpack('x8q', $duration) == 10_000_000;
                    }
                }
                if ($ENV{PROCESS_TRACE_DRAIN} && $role eq 'R' && $call eq 'pselect6' && $go && !$helper_exited) {
                    $held_poll = $pid;
                    next;
                }
            }
        } elsif ($kind == 2) {
            my $result = unpack 'x24q', $info;
            if (delete $delay{$pid}) {
                die "expected a successful call to delay\n"
                    if $result < 0 || ($entry{$pid}[0] eq 'pselect6' && $result == 0);
                # The driver gives the operation 1.5 s. Hold the successful
                # syscall exit long enough to cross that deadline.
                sleep 2.5;
            }
            if (exists $pending{$pid}) {
                $result = delete $pending{$pid};
                ptrace(POKEUSER, $pid, RAX, $result);
            }
            if (my $entry = delete $entry{$pid}) {
                my ($call, $rank, $address, $path, $mutates) = @$entry;
                my $run = $ENV{PROCESS_TRACE_RUN};
                if ($mutates && $result >= 0 && defined $run) {
                    $path = fd_path($pid, $result) if $call =~ /\Aopen(?:at2?)?\z/;
                    if (!inside_fixture($role, $path, $run)) {
                        print {$out} join("\t", 'outside', $role, $pid, $call, $rank, $path), "\n";
                        $foreign_write = 1;
                    }
                }
                $joined_helper = 1 if $role eq 'R' && $call eq 'wait4' && $result > 0;
                if ($role eq 'R' && $call eq 'pipe2' && $result == 0 && $rank <= 4) {
                    my $fds = memory($pid, $address, 8);
                    die "could not see the named pipe descriptors\n" unless length($fds) == 8;
                    my ($fd) = unpack 'l2', $fds;
                    $pipes{fd_path($pid, $fd)} = ('report', 'go', 'output', 'error')[$rank - 1];
                }
                print {$out} join("\t", 'return', $role, $pid, $call, $rank, $result), "\n";
            }
        }
        $signal = 0;
    }
    resume($pid, $signal);
}
alarm 0;
$_->{hit} or die "requested $_->{role}:$_->{call}:$_->{rank} never reached\n" for @requests;
$returned or die "no matched operation returned in $log\n";
!$foreign_write or die "operation wrote outside the run (inspect $log)\n";
exit($status // die "no command exit status\n");
