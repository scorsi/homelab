#!/usr/bin/env perl
use strict;
use warnings;

# Transcription of process.md, "What a tracer sees".
# A call site is a row of this plan, never a syscall discovered in a trace.
# Repeated waits and stream copies are expanded by matching the named block.
my ($operation, $variant, $run, $host, $trace) = @ARGV;
my $work = "$run/work";
my $backend = "$work/backend";
my $environment = "$backend/environments/1";
my $contents = "$work/matrix-contents";
my $into = "$work/exported";
my $role = 'R';
my %plan;
sub calls {
    my ($step, @calls) = @_;
    for (@calls) {
        my ($name, $path, $policy, $channel) = ref($_) ? @$_ : ($_, '-', '');
        push @{$plan{$role}}, {
            step => $step, name => $name, path => $path, channel => $channel,
            policy => $policy || ($name =~ /\A(?:umask|get[eg]uid|getegid|lseek|rt_sigaction|rt_sigprocmask|set_robust_list)\z/
                ? 'outside' : 'lost'),
        };
    }
}
sub optional {
    calls(@_);
    $plan{$role}[-1]{optional} = 1;
}
sub block {
    my ($step, @verbs) = @_;
    push @{$plan{$role}}, { step=>$step, name=>join('|', @verbs), repeat=>1, policy=>'lost', path=>'*' };
}
sub drain_pipe {
    my ($channel, $has_bytes) = @_;
    my $step = "R12.$channel";
    calls($step, ['read', '-', 'lost', $channel]);
    calls($step, ['write', '*', 'lost', $channel]) if $has_bytes;
    push @{$plan{$role}}, {
        step=>$step, name=>$channel eq 'report' ? 'read' : 'read|write',
        repeat=>1, policy=>'lost', path=>'*', channel=>$channel,
    };
}
sub read_close { return ['close', $_[0], 'outside']; }
sub fork_parent { return ('rt_sigprocmask', 'clone', 'rt_sigprocmask'); }
sub fork_child { calls('clone-child', 'set_robust_list', 'rt_sigprocmask'); }
sub copy_file {
    my ($step, $source, $target) = @_;
    calls($step, ['openat', $source], ['fstat', $source], ['openat', $target],
        ['read', $source], ['write', $target], ['read', $source],
        ['close', $target], read_close($source));
}
sub copy_tree {
    my ($step, $source, $target, $links) = @_;
    calls($step, ['openat2', $source], ['openat2', $target], ['lseek', $source],
        ['getdents64', $source], ['getdents64', $source], ['newfstatat', "$source/file"]);
    copy_file($step, "$source/file", "$target/file");
    if ($links) {
        calls($step, ['newfstatat', "$source/link"], ['readlinkat', "$source/link"], ['symlinkat', "$target/link"]);
    }
    calls($step, ['newfstatat', "$source/sub"], ['mkdirat', "$target/sub"]);
    calls($step, read_close($source), read_close($target));
    calls($step, ['openat2', "$source/sub"], ['openat2', "$target/sub"], ['lseek', "$source/sub"],
        ['getdents64', "$source/sub"], ['getdents64', "$source/sub"], ['newfstatat', "$source/sub/item"]);
    copy_file($step, "$source/sub/item", "$target/sub/item");
    calls($step, read_close("$source/sub"), read_close("$target/sub"));
}
sub hide {
    my ($path, $kind) = @_;
    calls('F5.open', ['openat', $path]);
    return if $kind eq 'absent';
    calls('F5.inspect', ['fstat', $path], ['readlink', '/proc/self/fd/*']);
    calls('F5.mask', ['mount', $path], ['mount_setattr', $path]);
    if ($kind eq 'ancestor') {
        my $parent = $path;
        for my $name ('work', 'backend', 'environments', '1') {
            calls('F5.chain', ['mount_setattr', '*'], ['mkdir', "$parent/$name"], ['mount_setattr', '*']);
            $parent .= "/$name";
        }
    }
    calls('F5.close', read_close($path));
}

if ($operation eq 'open') {
    calls('open.hidden', ['openat', "$host/absent", 'open_error']);
    for my $name ('hidden-directory', 'hidden-file') {
        my $path = "$host/$name";
        calls('open.hidden', ['openat', $path, 'open_error'],
            ['readlink', '/proc/self/fd/*', 'open_error'], read_close($path));
    }
    calls('open', 'umask', ['openat', "$backend/empty", 'open_error'],
        ['close', "$backend/empty", 'open_error'], ['mkdir', "$backend/environments", 'open_error'],
        ['chmod', "$backend/environments", 'open_error'], 'umask');
} elsif ($operation eq 'start') {
    calls('start.1', 'umask', ['mkdir', $environment]);
    calls('start.2', ['openat', $contents], ['openat', $environment]);
    copy_tree('start.copy', $contents, $environment, 0);
    calls('start.2', read_close($contents), read_close($environment));
    calls('start.3', ['openat', $environment], ['newfstatat', "$environment/incoming"],
        ['mkdirat', "$environment/incoming"], ['newfstatat', "$environment/incoming/staged"],
        ['rename', "$environment/incoming/staged"], read_close($environment), 'umask');
} elsif ($operation eq 'read') {
    my $file = "$environment/" . ($variant eq 'empty' ? 'empty' : 'change');
    calls('read', ['openat', $environment], ['openat2', $file], ['fstat', $file], ['fstat', $file]);
    calls('read', ['pread64', $file]) unless $variant eq 'empty';
    calls('read', read_close($file), read_close($environment));
} elsif ($operation eq 'export') {
    my $source = "$environment/tree";
    calls('export', 'umask', ['openat', $environment], ['openat2', $source],
        ['mkdir', $into], ['openat', $into], ['fchmod', $into]);
    copy_tree('export.copy', $source, $into, 1);
    calls('export', read_close($source), read_close($into), read_close($environment), 'umask');
} elsif ($operation eq 'run') {
    my $timeout = $variant eq 'timeout';
    my $killed_first = $variant eq 'first-killed';
    my $empty = $variant eq 'empty';
    my $drain = $variant eq 'drain';
    calls('R1', ['openat', "$backend/input"], ['write', "$backend/input"], ['close', "$backend/input"]) unless $empty;
    calls('R2', ('pipe2') x 4, ('fcntl') x 4);
    calls('R3', 'geteuid', 'getegid');
    calls('R4.block', 'rt_sigprocmask');
    push @{$plan{$role}}, { step=>'R4.handler', name=>'rt_sigprocmask', repeat=>2,
        policy=>'outside', path=>'-' };
    calls('R4', fork_parent(), 'rt_sigprocmask');
    calls('R5', ('close') x 3);
    calls('R6', 'pidfd_open');
    calls('R7', 'pselect6', 'read');
    block('R7', 'pselect6', 'read');
    calls('R8', 'pidfd_open');
    calls('R9', 'write', 'close');
    calls('R10', 'pselect6');
    block('R10', 'pselect6', 'read', 'write') unless $drain;
    calls('cleanup', 'pidfd_send_signal') if $timeout || $drain;
    calls('R11', 'wait4');
    calls('cleanup', 'pidfd_send_signal', 'pselect6') if $timeout || $killed_first;
    drain_pipe('report', 0);
    drain_pipe('output', $drain);
    drain_pipe('error', $drain);
    calls('R13', ('close') x 4, ['close', '-', 'outside'], ['close', '-', 'outside']);

    $role = 'H';
    fork_child();
    calls('H1', ('rt_sigaction') x 62, 'rt_sigprocmask');
    calls('H2', 'close', 'close');
    calls('H3', 'unshare');
    for my $name ('setgroups', 'gid_map', 'uid_map') {
        my $path = "/proc/self/$name";
        calls('H4', ['openat', $path], ['write', $path], ['close', $path]);
    }
    calls('H5', fork_parent());
    calls('H6', 'write');
    calls('H7', 'wait4');
    calls('H8', ['write', '-', $timeout ? 'expired' : 'helper_status_1']) if $timeout || $killed_first;

    $role = 'F';
    fork_child();
    calls('F1', 'prctl');
    calls('F2', 'read');
    if ($killed_first) {
        calls('F3.killed', ['mount', '/', 'outside']);
    } else {
        calls('F3', ['mount', '/'], ['mount_setattr', '/']);
        calls('F4', ['openat', $empty ? '/dev/null' : "$backend/input"],
            ['openat', "$backend/empty"], ['openat', $environment]);
        hide("$host/absent", 'absent');
        hide("$host/hidden-directory", 'directory');
        hide("$host/hidden-file", 'file');
        hide($run, 'ancestor');
        calls('F6', ['mount', $environment], ['mount_setattr', $environment]);
        calls('F7', ['mount', '/proc']);
        calls('F8', fork_parent());
        calls('F9', 'wait4');
        block('F9', 'wait4');
        calls('F10', ['write', '-', 'helper_status_0']) unless $timeout;

        $role = 'K';
        fork_child();
        calls('K1', ('dup3') x 3);
        optional('K1', 'dup3');
        calls('K1', 'close_range');
        calls('K2', 'umask');
        calls('K3', 'prlimit64', 'prlimit64');
        calls('K4', 'prctl', 'capset');
        calls('K5', ['chdir', $environment, 'not_started'], ['chdir', "$environment/sub", 'not_started']);
        calls('K6', ['execve', "$environment/sub/../helper", 'not_started']);
    }
} else {
    die "unknown operation $operation\n";
}

if (!defined $trace) {
    for my $who (qw(R H F K)) {
        for my $row (@{$plan{$who} // []}) {
            print join("\t", $who, @$row{qw(step name path policy)}), "\n";
        }
    }
    exit 0;
}

open my $data, '<', $trace or die "open $trace: $!\n";
my %actual;
while (<$data>) {
    chomp;
    my ($tag, $who, $pid, $name, $rank, $path, $channel, $site, $named_rank) = split /\t/;
    next unless $tag eq 'call';
    # The reference excludes runtime allocation, signal returns and exit.
    next if $name =~ /\A(?:mmap|mprotect|munmap|brk|mremap|madvise|rt_sigreturn|exit|exit_group)\z/;
    my $licensed = $path =~ m{\A/} ? $path : '-';
    $licensed =~ s{\A/proc/\d+/(setgroups|gid_map|uid_map)\z}{/proc/self/$1};
    push @{$actual{$who}}, { name=>$name, rank=>$rank, path=>$licensed, pid=>$pid,
        channel=>$channel // '-', site=>$site // '-', named_rank=>$named_rank // '-' };
}
close $data or die "close $trace: $!\n";

sub matches {
    my ($want, $got) = @_;
    return 0 unless grep { $_ eq $got->{name} } split /\|/, $want->{name};
    return 0 if defined $want->{channel} && $want->{channel} ne $got->{channel};
    return 0 if $want->{step} =~ /\AR(?:7|10|12)(?:\.|\z)/ && $got->{site} ne '-' &&
        index($got->{site}, (split /\./, $want->{step})[0] . '.') != 0;
    my $name = $want->{path};
    # Outside the matrix, the table names two read-only closes without
    # specifying which directory goes first.
    return 1 if $want->{name} eq 'close' && $want->{policy} eq 'outside';
    return 1 if $name eq '*' || $name eq '-';
    return $got->{path} =~ /\A\/proc\/self\/fd\/[0-9]+\z/ if $name eq '/proc/self/fd/*';
    return $name eq $got->{path};
}

sub report_match {
    my ($who, $want, $got) = @_;
    return if $want->{policy} eq 'outside';
    my $name = $got->{name};
    # Each waiting step names one poll site. Compare all iterations, but
    # inject the first: later poll counts change with pipe readiness.
    return if $want->{repeat} && $name eq 'pselect6';
    my $path = $want->{path} eq '*' || $want->{path} eq '/proc/self/fd/*' ? $got->{path} : $want->{path};
    $path = $got->{path} if $want->{repeat};
    my $selection = join(':', $who, $name, $got->{rank}, 'EIO');
    if ($got->{site} ne '-') {
        $selection = join(':', $who, $name, $got->{named_rank}, 'EIO', $got->{site});
    }
    print join("\t", "$who-$want->{step}-$name-$got->{rank}", $selection, $name, $path,
        $want->{policy}, $got->{channel}), "\n";
    # The same failed permission lookup on the destination is Lost, never
    # a No_access attributed to the scenario's environment.
    if ($operation eq 'export' && ($path eq $environment || index($path, "$environment/") == 0)) {
        my $relative = index($path, "$environment/tree/") == 0
            ? substr($path, length("$environment/tree/")) : '.';
        $selection =~ s/:EIO\z/:EACCES/;
        print join("\t", "$who-$want->{step}-$name-$got->{rank}-permission",
            $selection, $name, $relative, 'no_access', '-'), "\n";
    }
}

my $different = 0;
for my $who (qw(R H F K)) {
    my @want = @{$plan{$who} // []};
    my @got = @{$actual{$who} // []};
    # Minimum-cost sequence alignment. Missing and extra entries cost one.
    # Keep both sides of any divergence in evidence, rather than pairing
    # one unrelated syscall with the following documented site.
    my (@distance, @move);
    for (my $i = @want; $i >= 0; --$i) {
        for (my $j = @got; $j >= 0; --$j) {
            if ($i == @want && $j == @got) { $distance[$i][$j] = 0; next; }
            my @candidates;
            if ($i < @want) {
                my $row = $want[$i];
                if ($j < @got && matches($row, $got[$j])) {
                    my $count = $row->{repeat} || 1;
                    if ($j + $count <= @got && matches($row, $got[$j + $count - 1])) {
                        my $next = $row->{repeat} ? $i : $i + 1;
                        push @candidates, [$distance[$next][$j+$count], $row->{repeat} ? 'repeated' : 'matched'];
                    }
                }
                push @candidates, [$distance[$i+1][$j] + ($row->{repeat} || $row->{optional} ? 0 : 1),
                    $row->{repeat} || $row->{optional} ? 'empty' : 'missing'];
            }
            push @candidates, [$distance[$i][$j+1] + 1, 'extra'] if $j < @got;
            ($distance[$i][$j], $move[$i][$j]) = @{(sort { $a->[0] <=> $b->[0] } @candidates)[0]};
        }
    }
    my ($i, $j) = (0, 0);
    while ($i < @want || $j < @got) {
        my $move = $move[$i][$j];
        if ($move eq 'matched' || $move eq 'repeated') {
            report_match($who, $want[$i], $got[$j++]);
            ++$j if ($want[$i]{repeat} // 0) == 2;
            ++$i if $move eq 'matched';
        } elsif ($move eq 'extra') {
            my $call = $got[$j++];
            warn "$operation/$variant $who extra $call->{name} #$call->{rank} $call->{path}\n";
            ++$different;
        } else {
            my $row = $want[$i++];
            next if $move eq 'empty';
            warn "$operation/$variant $who missing $row->{step} $row->{name} $row->{path}\n";
            ++$different;
        }
    }
}
exit($different ? 1 : 0);
