#!/usr/bin/env perl
use strict;
use warnings;

# Checks for the separate traces in process.md, "Calls of special cases".
my ($mode, $trace, $root) = @ARGV;
open my $input, '<', $trace or die "open $trace: $!\n";
my (@calls, %returned, @selected);
while (<$input>) {
    chomp;
    my @row = split /\t/;
    next unless $row[1] eq 'R';
    push @calls, \@row if $row[0] eq 'call';
    push @selected, \@row if $row[0] eq 'selected';
    $returned{"$row[3]:$row[4]"} = $row[5] if $row[0] eq 'return';
}
close $input or die "close $trace: $!\n";

if ($mode =~ /\Aunkillable(?:-timeout)?\z/) {
    my @ending = grep { $_->[3] =~ /\A(?:pidfd_send_signal|kill|wait4|clock_nanosleep)\z/ } @calls;
    my @expected = ('pidfd_send_signal', 'pidfd_send_signal', 'kill',
        (('pidfd_send_signal', 'kill', 'wait4', 'clock_nanosleep') x 100));
    die "expected a hundred complete unkillable retry rounds\n"
        unless join(' ', map { $_->[3] } @ending) eq join(' ', @expected);
    for my $call (grep { $_->[3] eq 'pidfd_send_signal' || $_->[3] eq 'kill' } @ending) {
        my $error = $call == $ending[0] ? -5 : -13;
        die "a kill was not failed with the intended errno\n"
            unless ($returned{"$call->[3]:$call->[4]"} // 0) == $error;
    }
    my @before = @calls;
    pop @before while @before && $before[-1] != $ending[0];
    my ($poll) = grep { $_->[3] eq 'pselect6' } reverse @before;
    my $stopped = $mode eq 'unkillable-timeout' ? 0 : -5;
    die "wrong trigger for unkillable cleanup\n"
        unless $poll && ($returned{"pselect6:$poll->[4]"} // 1) == $stopped;
} elsif ($mode eq 'closed-root') {
    my @denied = grep { ($returned{"$_->[3]:$_->[4]"} // 0) == -13 } @calls;
    die "expected the permission refusal to name the root directory itself\n"
        unless @denied == 1 && $denied[0][3] eq 'openat2' &&
            $denied[0][5] eq $root && $denied[0][10] == 1;
} elsif ($mode eq 'stream' || $mode eq 'stream-interrupted') {
    my ($fault) = grep { $_->[3] eq 'write' && $_->[7] eq 'output' } @selected;
    die "no injected stream write\n" unless $fault;
    my @tail = @calls;
    shift @tail while @tail && !($tail[0][3] eq 'write' && $tail[0][4] == $fault->[4]);
    die "no descriptor name lookup after the failed stream write\n"
        unless @tail >= 2 && $tail[1][3] eq 'readlink' &&
            $tail[1][5] =~ m{\A/proc/self/fd/[0-9]+\z};
    if ($mode eq 'stream-interrupted') {
        my ($lookup, $retry) = @tail[1, 2];
        die "interrupted stream name lookup was not retried successfully\n"
            unless ($returned{"readlink:$lookup->[4]"} // 0) == -4 &&
                $retry && $retry->[3] eq 'readlink' && $retry->[5] eq $lookup->[5] &&
                ($returned{"readlink:$retry->[4]"} // 0) > 0;
    }
} elsif ($mode eq 'close') {
    my ($fault) = grep { $_->[3] eq 'close' } @selected;
    die "no injected close of a pipe\n" unless $fault && $fault->[7] ne '-';
    my ($first, $again) = grep {
        $_->[3] eq 'close' && ($_->[4] == $fault->[4] || $_->[4] == $fault->[4] + 1)
    } @calls;
    die "R13 did not retry the same pipe descriptor\n"
        unless $first && $again && $first->[9] eq $again->[9];
} elsif ($mode eq 'deep') {
    # 17 components of 255 bytes: depths 0–16 fit in one pathname; the
    # final depth requires at least two parts on both sides of the copy.
    my @opens = grep { $_->[3] eq 'openat2' } @calls;
    my $source = "$root/work/backend/environments/1/tree";
    for my $path ($source, $source, "$root/work/exported") {
        my $open = shift @opens;
        die "expected a single openat2 of $path\n" unless $open && $open->[5] eq $path;
    }
    my @short = map { (256 * $_ - 1) x 2 } 1 .. 16;
    for my $length (@short) {
        my $open = shift @opens;
        die "expected a single openat2 of length $length\n" unless $open && $open->[10] == $length;
    }
    for (1 .. 2) {
        my ($length, $previous) = (-1, undef);
        while ($length < 4351) {
            my $next = shift @opens;
            die "invalid pathname part for the final directory\n"
                unless $next && $next->[10] > 0 && $next->[10] <= 4095;
            $length += 1 + $next->[10];
            if ($previous) {
                my $fd = $returned{"openat2:$previous->[4]"};
                die "next pathname part did not use the intermediate descriptor\n"
                    unless defined $fd && $fd >= 0 && $next->[9] eq $fd;
                my @tail = @calls;
                shift @tail while @tail && $tail[0] != $next;
                die "missing close of the intermediate directory\n"
                    unless grep { $_->[3] eq 'close' && $_->[9] eq $fd } @tail;
            }
            $previous = $next;
        }
        die "pathname parts did not cover the final directory\n" unless $length == 4351;
    }
    die "unexpected openat2 after copying the final directory\n" if @opens;
} else {
    die "unknown special trace mode: $mode\n";
}
