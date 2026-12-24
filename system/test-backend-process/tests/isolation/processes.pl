#!/usr/bin/env perl
use strict;
use warnings;
use Fcntl qw(:flock O_DIRECTORY O_RDONLY);
use File::Basename qw(dirname);

# Read the seven lines of test-engine/docs/formats.md, not the OCaml parser.
my ($action, $record, $role) = @ARGV;
sub bytes {
    my ($path) = @_;
    open my $stream, '<', $path or return;
    local $/;
    return scalar <$stream>;
}
my $data = bytes($record) // '';
my ($boot, $holder, $supervisor, $start, $pidns, $userns, $ipcns) =
    $data =~ /\Atest-supervision 1\nboot ([0-9a-f-]{36})\nholder ([1-9][0-9]*)\nsupervisor ([1-9][0-9]*) ([0-9]{1,20})\npid-namespace ([0-9]{1,20})\nuser-namespace ([0-9]{1,20})\nipc-namespace ([0-9]{1,20})\n\z/;
die "incomplete supervision record: $record\n" unless defined $ipcns;
die "process number out of range\n" if $holder > 4194304 || $supervisor > 4194304;
die "supervision belongs to another boot\n"
    unless (bytes('/proc/sys/kernel/random/boot_id') // '') eq "$boot\n";

sub process_fields {
    my ($pid) = @_;
    my $stat = bytes("/proc/$pid/stat") // return;
    # comm is parenthesised and can itself contain a closing parenthesis.
    my ($tail) = $stat =~ /\A[0-9]+ \(.*\) (.*)\n\z/s;
    return unless defined $tail;
    return (split / /, $tail)[0, 1, 19];
}

if ($action eq 'gone') {
    my $work = dirname(dirname($record));
    sysopen my $lock, $work, O_DIRECTORY | O_RDONLY or die "open $work: $!\n";
    flock $lock, LOCK_EX | LOCK_NB or die "lock $work after supervision: $!\n";
    my (undef, undef, $birth) = process_fields($supervisor);
    # Namespace numbers can already belong to an unrelated run.
    die "recorded supervisor remains: $supervisor $start\n" if defined $birth && $birth eq $start;
    if (defined $role) {
        open my $before, '<', $role or die "open $role: $!\n";
        while (<$before>) {
            my ($pid, $time) = /\A([1-9][0-9]*) ([0-9]+)\n\z/;
            die "invalid process snapshot: $role\n" unless defined $time;
            my (undef, undef, $current) = process_fields($pid);
            die "recorded process remains: $pid $time\n"
                if defined $current && $current eq $time;
        }
        close $before or die "close $role: $!\n";
    }
    close $lock or die "close $work: $!\n";
    exit 0;
}

my (%parent, %state, %started, %member);
opendir my $proc, '/proc' or die "open /proc: $!\n";
my @pids;
while (1) {
    $! = 0;
    my $name = readdir $proc;
    unless (defined $name) {
        die "read /proc: $!\n" if $!;
        last;
    }
    push @pids, $name if $name =~ /\A[1-9][0-9]*\z/;
}
closedir $proc or die "close /proc: $!\n";
for my $pid (@pids) {
    my @fields = process_fields($pid);
    next unless @fields;
    ($state{$pid}, $parent{$pid}, $started{$pid}) = @fields;
    my $p = readlink "/proc/$pid/ns/pid";
    my $u = readlink "/proc/$pid/ns/user";
    my $i = readlink "/proc/$pid/ns/ipc";
    $member{$pid} = 1 if ($p // '') eq "pid:[$pidns]" ||
        ($u // '') eq "user:[$userns]" || ($i // '') eq "ipc:[$ipcns]";
}
# The recorded supervisor's identity also checks for accidental reuse of its PID.
my $same_supervisor = ($started{$supervisor} // '') eq $start;
$member{$supervisor} = 1
    if $same_supervisor && $state{$supervisor} ne 'Z' && $state{$supervisor} ne 'X';
my $added;
do {
    $added = 0;
    for my $pid (keys %parent) {
        next if $member{$pid} || !$member{$parent{$pid}};
        $member{$pid} = 1;
        $added = 1;
    }
} while $added;

sub child {
    my ($of) = @_;
    my @children = grep { $parent{$_} == $of } keys %member;
    die "expected one child of $of, found @children\n" unless @children == 1;
    return $children[0];
}

if ($action eq 'list') {
    print "$_ $started{$_}\n" for sort { $a <=> $b } keys %member;
} elsif ($action eq 'kill' || $action eq 'idle') {
    die "recorded supervisor is no longer live\n" unless $same_supervisor && $member{$supervisor};
    if ($action eq 'idle') {
        # A first process orphaned by a killed helper may already be dead and
        # adopted by the supervisor. Its identity is checked again after the
        # supervisor has collected its children. The runner must have no
        # children at all, including zombies.
        my @runners = grep { $parent{$_} == $supervisor && $state{$_} !~ /\A[ZX]\z/ } keys %member;
        die "expected one live runner, found @runners\n" unless @runners == 1;
        my @left = grep {
            $_ != $holder && $_ != $supervisor && $_ != $runners[0] &&
                !($parent{$_} == $supervisor && $state{$_} =~ /\A[ZX]\z/)
        } keys %member;
        die "a command process survived run: @left\n" if @left;
        die "holder is missing\n" unless $member{$holder};
        exit 0;
    }
    my $runner = child($supervisor);
    my $target = $runner;
    if ($role ne 'runner') {
        my $helper = child($runner);
        my $first = child($helper);
        my $command = child($first);
        child($command);  # The workload must already have made the detached child.
        die "unknown role $role\n" unless $role eq 'helper' || $role eq 'first';
        $target = $role eq 'helper' ? $helper : $first;
    }
    # x86-64 pidfd_open/pidfd_send_signal. Hold the original identity even
    # if another process gets the number after the stat check.
    my $descriptor = syscall(434, 0 + $target, 0);
    die "pidfd_open $role ($target): $!\n" if $descriptor == -1;
    open my $pidfd, '<&=', $descriptor or die "open pidfd: $!\n";
    my $stat = bytes("/proc/$target/stat") // '';
    my ($tail) = $stat =~ /\A[0-9]+ \(.*\) (.*)\n\z/s;
    die "target changed identity before kill\n"
        unless defined $tail && (split / /, $tail)[19] eq $started{$target};
    syscall(424, $descriptor, 9, 0, 0) == 0 or die "kill $role ($target): $!\n";
    close $pidfd or die "close pidfd: $!\n";
    print "killed $role $target ($started{$target})\n";
} else {
    die "unknown action $action\n";
}
