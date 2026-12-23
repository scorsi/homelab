#!/usr/bin/env perl
use strict;
use warnings;

# strace uses a separate invocation counter for each PID and syscall.
# These fixtures start no build process; the launcher execs in place.
@ARGV == 2 || @ARGV == 3 or die "usage: read-injection-sites.pl TRACE STAGING-PREFIX [staging-open]\n";
my ($trace, $prefix, $mode) = @ARGV;
open my $in, '<', $trace or die "$trace: $!\n";
my (%counts, %pids, $started, $open);
while (<$in>) {
    next unless /\A(\d+)\s+([a-z0-9_]+)\(/;
    my ($pid, $call) = ($1, $2);
    $pids{$pid} = 1;
    my $index = ++$counts{$pid}{$call};
    my $staging = index($_, $prefix) >= 0;
    $started = 1 if $call =~ /\Amkdir(?:at)?\z/ && $staging;
    if ($mode) {
        $open //= "$call-$index" if $started && $staging && $call =~ /\Aopen(?:at2?)?\z/ && /O_DIRECTORY/;
    } elsif ($started || $call eq 'getdents64') {
        print "$call $index\n";
    }
}
close $in or die "$trace: $!\n";
$started or die "no staging mkdir in $trace\n";
keys(%pids) == 1 or die "fixture has more than one tracee: $trace\n";
my ($pid) = keys %pids;
$counts{$pid}{getdents64} or die "no directory reads in $trace\n";
if ($mode) {
    defined $open or die "staging directory is never opened in $trace\n";
    print "$open\n";
}
