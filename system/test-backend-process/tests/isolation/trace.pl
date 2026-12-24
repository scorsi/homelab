#!/usr/bin/env perl
use strict;
use warnings;

my ($mode, $trace, $run, @args) = @ARGV;
open my $lines, '<', $trace or die "open $trace: $!\n";
my (%calls, %role, %cwd, %unfinished);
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
    $role{$pid} = 'command' if $call eq 'execve' && $detail =~ /^"\.\/helper"/;
}
close $lines or die "close $trace: $!\n";

if ($mode eq 'compare') {
    my ($operation, $sites, $fixture) = @args;
    open my $spec, '<', $sites or die "open $sites: $!\n";
    my %specified;
    while (<$spec>) {
        next if /^#/;
        my ($name, $phase, $who, $call, $diagnostic, $path) = split;
        next unless $phase eq $operation;
        $path =~ s{^@/}{$fixture/};
        $path = $run if $path eq '.';
        $path = "$run/$path" unless $path =~ m{^/} || $path eq '-';
        $specified{$name} = [$who, $call, $path];
    }
    close $spec or die "close $sites: $!\n";
    my @phase = grep {
        my ($pid, $call, $detail) = @$_;
        $role{$pid} && ($role{$pid} ne 'runner' || $calls{$pid} ||
            ($calls{$pid} = $call eq 'write' && $detail =~ /"begin $operation\\n"/))
    } @events;
    my (%seen, %matched, %named_calls);
    for my $event (@phase) {
        my ($pid, $call, $detail) = @$event;
        my $who = $role{$pid};
        next if $who eq 'command' && $seen{'command execve'};
        next if $who eq 'runner' && $seen{'runner done'};
        $seen{'runner done'} = 1 if $who eq 'runner' && $call eq 'write' && $detail =~ /"result /;
        $seen{"$who $call"}++;
        for my $site (keys %specified) {
            my ($site_role, $site_call, $path) = @{$specified{$site}};
            next unless $site_role eq $who && $site_call eq $call;
            my ($dir, $file) = $path =~ m{\A(.*)/([^/]+)\z};
            if ($path eq '-' || $detail =~ /(?:\"|<)\Q$path\E(?:\"|>)/ ||
                (defined $file && $detail =~ /<\Q$dir\E>, "\Q$file\E"/) ||
                ($who eq 'command' && $call eq 'execve' && $detail =~ /^"\.\/helper"/)) {
                $matched{$site}++;
                $named_calls{"$who $call"}++;
            }
        }
    }
    for my $site (sort keys %specified) {
        my ($who, $call, $path) = @{$specified{$site}};
        print "NOTE $operation: named site not seen: $site ($who $call $path)\n" unless $matched{$site};
    }
    for my $site (sort keys %seen) {
        my $extra = $seen{$site} - ($named_calls{$site} // 0);
        print "NOTE $operation: unnamed $site ($extra)\n" if $extra > 0 && $site ne 'runner done';
    }
    exit 0;
}

sub result_line {
    open my $output, '<', "$run/stdout" or die "open $run/stdout: $!\n";
    my @result = grep { /^result / } <$output>;
    close $output or die "close $run/stdout: $!\n";
    die "expected one result, got @result\n" unless @result == 1;
    return $result[0];
}

if ($mode eq 'injected-unshare') {
    my @injected = grep { $_->[1] eq 'unshare' && $_->[2] =~ /\(INJECTED\)/ } @events;
    die "expected the holder's probe and the helper's unshare to be injected\n"
        unless @injected == 2 && $injected[0][0] ne $injected[1][0] &&
        $injected[0][2] =~ /\A0\).* = -1 EIO / &&
        $injected[1][2] =~ /\A[^)]*\bCLONE_NEWNS\b[^)]*\).* = -1 EIO /;
    my $result = result_line();
    die "wrong unshare diagnostic: $result" unless $result eq "result Lost unshare: Input/output error\n";
    exit 0;
}

if ($mode eq 'injected') {
    my ($wanted, $diagnostic, $expected, $runner_pid, $who) = @args;
    my @injected = grep { $_->[2] =~ /\(INJECTED\)/ } @events;
    die "expected exactly one injected $wanted, saw ", scalar @injected, "\n" unless @injected == 1;
    my ($pid, $call, $detail) = @{$injected[0]};
    die "wrong injected call: $call $detail\n"
        unless $call eq $wanted && $detail =~ / = -1 EIO \(Input\/output error\)/;
    die "fault fired in the wrong process: $pid (runner $runner_pid)\n"
        unless ($who eq 'runner') == ($pid eq $runner_pid);
    my $result = result_line();
    my $message = $expected eq 'lost' ? qr/\Aresult Lost \Q$diagnostic\E [^\n]+: Input\/output error\n\z/
        : qr/\Aresult Refused Not_started Input\/output error\n\z/;
    die "expected $expected $diagnostic, got $result\n" unless $result =~ $message;
    exit 0;
}

die "unknown trace mode $mode\n" unless $mode eq 'audit';
my ($outside) = @args;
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
        $cwd{$pid} = $1;
        next;
    }
    if ($call =~ /\A(?:open|openat|openat2|creat)\z/ && $detail =~ /O_(?:WRONLY|RDWR|CREAT|TRUNC)|^"/) {
        # A plain open without write flags is only a read. creat has none.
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
