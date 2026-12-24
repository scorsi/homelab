#!/usr/bin/env perl
use strict;
use warnings;

# Translate the operations of reuse.md into syscall sites. The trace supplies
# Linux spellings and ordinals, not the required operations or their order.
my ($mode, $trace, $root, $target, $when) = @ARGV;
my $key = '1' x 64;
my $index = "$root/passes";
my $store = "$root/store";
my $shard = "$index/entries/11";

sub operation {
    my ($call, $args) = @_;
    if ($call =~ /\A(?:open(?:at2?)?|creat)\z/ && $args =~ /\Q$index\/tmp\E/ &&
        ($args =~ /O_CREAT/ || $call eq 'creat')) {
        return 'stage-create';
    }
    return 'stage-write' if $call =~ /\A(?:p?write(?:v|64)?|pwritev2)\z/ && $args =~ /\Q$index\/tmp\/\E/;
    return 'stage-sync' if $call eq 'fsync' && $args =~ /\Q$index\/tmp\/\E/;
    return 'shard-create' if $call =~ /\Amkdir(?:at)?\z/
        && ($args =~ /\Q$shard\E/ || $args =~ /\Q$index\/entries\E>, "11"/ ||
            $args =~ /\Q$index\E>, "entries\/11"/);
    return 'commit' if $call =~ /\Arename(?:at2?)?\z/ && $args =~ /\Q$index\E/
        && $args =~ /tmp/ && $args =~ /\Q$key\E/;
    return 'shard-sync' if $call eq 'fsync' && $args =~ /\Q$shard\E>/;
    return 'entries-sync' if $call eq 'fsync' && $args =~ /\Q$index\/entries\E>/;
    return 'blob-link' if $call =~ /\Alink(?:at)?\z/ && $args =~ /\Q$store\E/
        && $args =~ /b3:[0-9a-f]{64}/;
    return 'source-open' if $call =~ /\Aopen(?:at2?)?\z/
        && $args =~ /\Q$root\/source\E/ && $args =~ /"(?:[^"]*\/)?(?:result|statement|stderr|stdout)"/;
    return 'store' if $args =~ /\Q$store\E/;
    return 'index' if $args =~ /\Q$index\E/;
    return 'other';
}

open my $in, '<', $trace or die "$trace: $!\n";
my (%ordinal, @sites, $pid, $end, $killed);
while (<$in>) {
    chomp;
    if (defined $pid && /^\Q$pid\E\s+\+\+\+ killed by SIGKILL \+\+\+$/) {
        $killed = 1;
    }
    next unless /\A(\d+)\s+([a-z0-9_]+)\((.*)\)\s+=\s+(.*)\z/;
    my ($caller, $call, $args, $answer) = ($1, $2, $3, $4);
    my $n = ++$ordinal{$caller}{$call};
    if ($call eq 'write' && $args =~ /\A1(?:<[^>]*>)?, "begin publication\\n", 18\z/) {
        die "multiple publication markers in $trace\n" if defined $pid;
        $pid = $caller;
        next;
    }
    next unless defined $pid && !$end;
    die "publication made syscalls in more than one process in $trace\n" if $caller ne $pid;
    if ($call eq 'write' && $args =~ /\A1(?:<[^>]*>)?, "end publication\\n", 16\z/) {
        $end = 1;
        next;
    }
    push @sites, [$call, $n, operation($call, $args), $answer, $args];
}
close $in or die "$trace: $!\n";
die "publication phase missing or empty in $trace\n" unless defined $pid && @sites;

if ($mode eq 'baseline') {
    die "publication did not return in $trace\n" unless $end;
    my @observed = grep { $_->[3] =~ /\A[0-9]/ } @sites;
    my @boundary = grep { $_->[2] =~ /\A(?:source-open|blob-link|stage-|shard-|commit|entries-sync)/ } @observed;
    my @names = map { $_->[2] } @boundary;
    my $steps = join(' ', @names);
    print STDERR "Observed publication steps: $steps\n";
    die "trace differs from reuse.md: expected four cold store writes before staging,\n" .
        "then create/write/fsync, mkdir/rename and fsync of the shard and entries\n"
        unless $steps =~ /\A(?:source-open blob-link ){4}stage-create (?:stage-write )+stage-sync shard-create commit shard-sync entries-sync\z/;
    my ($create) = grep { $_->[2] eq 'stage-create' } @boundary;
    die "the staging file was not created exclusively in $trace\n" unless $create->[4] =~ /\bO_EXCL\b/;
    my %extra;
    for my $site (@sites) {
        my ($call, undef, $operation) = @$site;
        ++$extra{"$operation/$call"} if $operation =~ /\A(?:index|store|other)\z/;
    }
    print STDERR "Supporting calls (also injected): ",
        join(', ', map { "$_=$extra{$_}" } sort keys %extra), "\n";
    print join(' ', @{$_}[0..2]), "\n" for @sites;
} elsif ($mode eq 'error' || $mode eq 'signal') {
    my @target = grep { $_->[0] eq $target && $_->[1] == $when } @sites;
    die "requested call $target/$when did not run inside publication in $trace\n"
        unless @target == 1;
    if ($mode eq 'error') {
        my @injected = grep { $_->[3] =~ /\(INJECTED\)/ } @sites;
        die "expected one injected EIO at $target/$when in $trace\n"
            unless $end && @injected == 1 && $injected[0] == $target[0]
                && $target[0][3] =~ /\A-1 EIO /;
    } else {
        die "SIGKILL did not stop publication at $target/$when in $trace\n"
            unless $killed && !$end && $sites[-1] == $target[0] && $target[0][3] =~ /\A\?(?:\s|\z)/;
    }
    my $committed = grep { $_->[2] eq 'commit' && $_->[3] =~ /\A0\b/ } @sites;
    my $staged = grep { $_->[2] eq 'stage-create' && $_->[3] =~ /\A[0-9]/ } @sites;
    print $committed ? "hit\n" : "miss\n";
    print $mode eq 'signal' && $staged && !$committed ? "allow-staging\n" : "no-staging\n";
} else {
    die "usage: trace-sites.pl baseline TRACE ROOT | error|signal TRACE ROOT CALL ORDINAL\n";
}
