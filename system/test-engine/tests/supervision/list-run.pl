#!/usr/bin/env perl
use strict;
use warnings;
use Errno qw(ENOENT ESRCH);

# Read the documented wire record without linking the test engine. This tool
# observes processes; it never signals a PID taken from a record.
sub bytes {
    my ($path) = @_;
    open my $in, '<:raw', $path or die "$path: $!\n";
    local $/;
    my $value = <$in> // '';
    close $in or die "$path: $!\n";
    return $value;
}

sub proc_stat {
    my ($pid, $strict) = @_;
    open my $in, '<', "/proc/$pid/stat" or do {
        return if !$strict || $! == ENOENT || $! == ESRCH;
        die "/proc/$pid/stat: $!\n";
    };
    local $/;
    my $line = <$in>;
    return unless defined $line && $line =~ /\A\d+ \(.*\) (.*)\n\z/s;
    my @field = split / /, $1; # field 3 first; comm can contain parentheses
    return @field[0, 1, 3, 19]; # state, PPID, session, start time
}

sub record_fields {
    my ($path) = @_;
    my $record = bytes($path);
    my $number = qr/(?:0|[1-9][0-9]{0,19})/;
    my $pid_number = qr/[1-9][0-9]{0,6}/;
    my $boot_id = qr/[0-9a-f-]{36}/;
    $record =~ /\Atest-supervision 1\nboot ($boot_id)\nholder ($pid_number)\nsupervisor ($pid_number) ($number)\npid-namespace ($number)\nuser-namespace ($number)\nipc-namespace ($number)\n\z/
        or die "$path: not a complete supervision record\n";
    my ($boot, $holder, $supervisor, $start, @inode) = ($1, $2, $3, $4, $5, $6, $7);
    $holder <= 4194304 && $supervisor <= 4194304 or die "$path: process number out of range\n";
    return ($boot, $holder, $supervisor, $start, @inode);
}

sub ended {
    my ($path) = @_;
    my ($boot, undef, $supervisor, $start) = record_fields($path);
    return unless bytes('/proc/sys/kernel/random/boot_id') eq "$boot\n";
    my ($state, undef, undef, $birth) = proc_stat($supervisor, 1);
    # A terminated process can still have a /proc entry until it is reaped.
    return unless defined $birth && $birth eq $start && $state ne 'Z';
    die "supervisor $supervisor with start time $start is still in state $state\n";
}

sub processes {
    my ($path) = @_;
    my ($boot, $holder, $supervisor, $start, @inode) = record_fields($path);
    return unless bytes('/proc/sys/kernel/random/boot_id') eq "$boot\n";
    my ($state, undef, undef, $birth) = proc_stat($supervisor);
    return unless defined $birth && $birth eq $start && $state ne 'Z';

    my @kinds = qw(pid user ipc);
    my %processes;
    for my $dir (sort { substr($a, 6) <=> substr($b, 6) } glob '/proc/[0-9]*') {
        my $pid = substr($dir, 6);
        my @identity = proc_stat($pid);
        next unless @identity;
        my @memberships;
        for my $i (0 .. $#kinds) {
            my $link = readlink "$dir/ns/$kinds[$i]";
            push @memberships, $kinds[$i] if defined $link && $link eq "$kinds[$i]:[$inode[$i]]";
        }
        # A PID may have disappeared or been reused during the scan.
        my @after = proc_stat($pid);
        next unless @after && $after[3] eq $identity[3];
        print "namespace $_ $pid\n" for @memberships;
        next unless grep { $_ eq 'pid' || $_ eq 'user' } @memberships;
        $processes{$pid} = \@after;
    }

    for my $pid (sort { $a <=> $b } keys %processes) {
        my (undef, $parent, $session, $birth) = @{$processes{$pid}};
        my $role = 'descendant';
        $role = 'holder' if $pid eq $holder;
        $role = 'supervisor' if $pid eq $supervisor && $birth eq $start;
        $role = 'program' if $parent eq $supervisor && exists $processes{$supervisor}
            && $processes{$supervisor}[3] eq $start;
        print "process $pid $role $parent $session $birth\n";
    }
}

sub mounts {
    my ($work) = @_;
    $work =~ m{\A/} && $work ne '/' && $work !~ m{/\z} or die "expected a resolved work path\n";
    for my $line (split /\n/, bytes('/proc/self/mountinfo')) {
        my (undef, undef, undef, undef, $path) = split / /, $line;
        $path =~ s/\\([0-7]{3})/chr(oct($1))/ge;
        print "mount $path\n" if $path eq $work || index($path, "$work/") == 0;
    }
}

@ARGV == 2 or die "usage: list-run.pl processes RECORD | ended RECORD | mounts WORK\n";
my ($mode, $path) = @ARGV;
if ($mode eq 'processes') { processes($path) }
elsif ($mode eq 'ended') { ended($path) }
elsif ($mode eq 'mounts') { mounts($path) }
else { die "unknown listing mode: $mode\n" }
