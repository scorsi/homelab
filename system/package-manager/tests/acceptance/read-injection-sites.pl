#!/usr/bin/env perl
use strict;
use warnings;

# strace uses a separate invocation counter for each PID and syscall.
# These fixtures start no build process; the launcher execs in place.
@ARGV == 2 or die "usage: read-injection-sites.pl TRACE STAGING-PREFIX\n";
my ($trace, $prefix) = @ARGV;
open my $in, '<', $trace or die "$trace: $!\n";
my (%counts, %pids, $started);
while (<$in>) {
    next unless /\A(\d+)\s+([a-z0-9_]+)\(/;
    my ($pid, $call) = ($1, $2);
    $pids{$pid} = 1;
    my $index = ++$counts{$pid}{$call};
    $started = 1 if $call =~ /\Amkdir(?:at)?\z/ && index($_, $prefix) >= 0;
    print "$call $index\n" if $started || $call eq 'getdents64';
}
close $in or die "$trace: $!\n";
$started or die "no staging mkdir in $trace\n";
keys(%pids) == 1 or die "fixture has more than one tracee: $trace\n";
