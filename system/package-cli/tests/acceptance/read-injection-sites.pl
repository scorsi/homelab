#!/usr/bin/env perl
use strict;
use warnings;

# strace uses a separate invocation counter for each PID and syscall.
# These fixtures start no build process; the launcher execs in place.
@ARGV >= 2 && @ARGV <= 4 or die "usage: read-injection-sites.pl TRACE STAGING-PREFIX [sites|staging-open] [STORE]\n";
my ($trace, $prefix, $mode, $store) = @ARGV;
$mode //= 'sites';
$mode eq 'sites' || $mode eq 'staging-open' or die "unknown mode: $mode\n";
my $trees = defined $store ? "$store/objects/tree" : undef;
open my $in, '<', $trace or die "$trace: $!\n";
my (%counts, %pids, $started, $open, $tree_reads);
while (<$in>) {
    next unless /\A(\d+)\s+([a-z0-9_]+)\(/;
    my ($pid, $call) = ($1, $2);
    $pids{$pid} = 1;
    my $index = ++$counts{$pid}{$call};
    my $staging = index($_, $prefix) >= 0;
    my $root_staging = defined $trees && index($_, '/.root.hlab-package-root.') >= 0;
    $started = 1 if $call =~ /\Amkdir(?:at)?\z/ && ($staging || $root_staging);
    if ($mode eq 'staging-open') {
        $open //= "$call-$index" if $started && $staging && $call =~ /\Aopen(?:at2?)?\z/ && /O_DIRECTORY/;
    } elsif (!$started && defined $trees && /\Q$trees\E[\/">]/) {
        # -yy annotates both paths and descriptors. Require an actual tree
        # object read or open to fail before staging; also inject into the
        # other preflight calls that the trace associates with tree objects.
        if (/\Q$trees\E\/[0-9a-f]{2}\/b3:[0-9a-f]{64}(?=[">])/ &&
            $call =~ /\A(?:open(?:at2?)?|readv?|pread64|preadv2?)\z/) {
            print "$call $index tree-read\n";
            ++$tree_reads;
        } else {
            print "$call $index\n";
        }
    } elsif ($started || $call eq 'getdents64') {
        print "$call $index\n";
    }
}
close $in or die "$trace: $!\n";
$started or die "no staging mkdir in $trace\n";
keys(%pids) == 1 or die "fixture has more than one tracee: $trace\n";
my ($pid) = keys %pids;
$counts{$pid}{getdents64} or die "no directory reads in $trace\n";
if ($mode eq 'staging-open') {
    defined $open or die "staging directory is never opened in $trace\n";
    print "$open\n";
} elsif (defined $trees) {
    $tree_reads or die "no store tree reads before staging in $trace\n";
}
