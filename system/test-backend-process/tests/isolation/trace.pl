#!/usr/bin/env perl
use strict;
use warnings;

my ($mode, $trace, $run, $outside) = @ARGV;
open my $lines, '<', $trace or die "open $trace: $!\n";
my (%role, %cwd, %unfinished);
my @events;
while (<$lines>) {
    next unless /^([0-9]+)\s+(.*)$/;
    my ($pid, $line) = ($1, $2);
    if ($line =~ /^([a-z0-9_]+)\((.*)<unfinished \.\.\.>$/) {
        $unfinished{$pid} = [$1, $2];
        next;
    }
    if ($line =~ /^<\.\.\. ([a-z0-9_]+) resumed>(.*)$/) {
        my ($call, $rest) = ($1, $2);
        next unless $unfinished{$pid} && $unfinished{$pid}[0] eq $call;
        $line = "$call(" . delete($unfinished{$pid})->[1] . $rest;
    }
    next unless $line =~ /^([a-z0-9_]+)\((.*)$/;
    my ($call, $detail) = ($1, $2);
    push @events, [$pid, $call, $detail];
    $role{$pid} = 'runner' if $call eq 'execve' && $detail =~ /^"\.\.\/in\/program"/;
    $role{$pid} = 'helper' if $call eq 'unshare' && $detail =~ /CLONE_NEWNS/;
    $role{$pid} = 'first' if $call eq 'mount' && $detail =~ /MS_PRIVATE/;
    $role{$pid} = 'command' if $call eq 'execve' && $detail =~ /^"(?:\.|\.\.)\/helper"/;
}
close $lines or die "close $trace: $!\n";

if ($mode eq 'injected-unshare') {
    my @injected = grep { $_->[1] eq 'unshare' && $_->[2] =~ /\(INJECTED\)/ } @events;
    die "expected the holder's probe and the helper's unshare to be injected\n"
        unless @injected == 2 && $injected[0][0] ne $injected[1][0] &&
        $injected[0][2] =~ /\A0\).* = -1 EIO / &&
        $injected[1][2] =~ /\A[^)]*\bCLONE_NEWNS\b[^)]*\).* = -1 EIO /;
    exit 0;
}

if ($mode eq 'injected-first') {
    my @injected = grep { $_->[2] =~ /\(INJECTED\)/ } @events;
    die "expected a single EIO for the first process's $outside\n"
        unless @injected == 1 && $injected[0][1] eq $outside &&
        ($role{$injected[0][0]} // '') eq 'first' && $injected[0][2] =~ / = -1 EIO /;
    exit 0;
}

die "unknown trace mode $mode\n" unless $mode eq 'audit';
sub below {
    my ($path, $base) = @_;
    return $path eq $base || index($path, "$base/") == 0;
}
sub verify_path {
    my ($pid, $call, $path) = @_;
    $path = ($cwd{$pid} // "$run/work") . "/$path" unless $path =~ m{^/};
    my @normal;
    for my $part (split m{/+}, $path) {
        next if $part eq '' || $part eq '.';
        if ($part eq '..') { pop @normal; } else { push @normal, $part; }
    }
    $path = '/' . join('/', @normal);
    die "$pid $call wrote outside $run: $path\n" unless below($path, $run) || $path eq '/dev/null'
        || $path =~ m{\A/proc/(?:self|[0-9]+)/(?:setgroups|uid_map|gid_map)\z}
        || (!$role{$pid} && ($path eq "$outside/output" || $path eq "$outside/error"));
}
for my $event (@events) {
    my ($pid, $call, $detail) = @$event;
    next unless $detail =~ / = (?:0|[1-9][0-9]*)(?:[ <]|$)/;
    if ($call eq 'chdir' && $detail =~ /^"([^"]+)"/) {
        my $path = $1;
        $cwd{$pid} = $path =~ m{^/} ? $path : ($cwd{$pid} // "$run/work") . "/$path";
        next;
    }
    if ($call =~ /\A(?:open|openat|openat2|creat)\z/) {
        next if $call ne 'creat' && $detail !~ /O_(?:WRONLY|RDWR|CREAT|TRUNC)/;
        die "missing result path on successful $call: $detail\n" unless $detail =~ / = [0-9]+<(\/[^>]+)>/;
        verify_path($pid, $call, $1);
    } elsif ($call =~ /\A(?:write|writev|pwrite64|ftruncate|fchmod|fallocate)\z/) {
        verify_path($pid, $call, $1) if $detail =~ /^\d+<(\/[^>]+)>/;
    } elsif ($call =~ /\A(?:mkdir|mknod|unlink|rmdir|chmod|truncate|rename|link|symlink)(?:at2?)?\z/) {
        my @paths;
        while ($detail =~ /(?:(?:[0-9]+<(\/[^>]+)>|AT_FDCWD), )?"([^"]*)"/g) {
            push @paths, defined $1 && $2 !~ m{^/} ? "$1/$2" : $2;
        }
        shift @paths if $call =~ /^symlink/;
        die "missing path on successful $call: $detail\n" unless @paths;
        verify_path($pid, $call, $_) for @paths;
    }
}
