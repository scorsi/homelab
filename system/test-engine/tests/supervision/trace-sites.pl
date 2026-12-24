#!/usr/bin/env perl
use strict;
use warnings;

# Read the coverage oracle from runs.md. A strace -ff -n -yy recording is
# only an address book: it translates C-library names to syscall numbers and
# supplies occurrences for repeated calls in this fixture.
@ARGV == 4 or die "usage: trace-sites.pl RUNS.md TRACE-PREFIX WORK run|wait|remove\n";
my ($reference, $prefix, $work, $phase) = @ARGV;
my (%table, %rows, %minimum, %count);
open my $spec, '<', $reference or die "$reference: $!\n";
my $section = '';
while (<$spec>) {
    if (/^\| ([CHSX][0-9]+) \| .* \| (.*) \|/) {
        my ($step, $calls) = ($1, $2);
        $rows{$step} = 1;
        my @calls = $calls =~ /`([^`]+)`/g;
        for my $call (@calls) {
            $table{$step}{$call} = 1;
            $minimum{$step}{$call} = 1;
        }
        $minimum{$step}{$calls[0]} = 3 if $calls =~ /three times;/; # dup2 in X1
        $minimum{$step}{openat} = 4 if $step eq 'C2';
        if ($step eq 'H3') { $minimum{$step}{$_} = 3 for @calls }
        if ($step eq 'H7') {
            $minimum{$step}{$_} = 2 for qw(open read close);
            $minimum{$step}{readlink} = 3;
        }
    }
    $section = $1 if /^## (.*)$/;
    if ($section eq 'Waiting for the supervisor' && /^([1-6])\. /) { $rows{"W$1"} = 1 }
    if ($section eq 'Removal' && /^([1-4])\. /) { $rows{"R$1"} = 1 }
}
close $spec or die "$reference: $!\n";
for my $step (qw(C1 C13 H1 H11 S1 S10 X1 X6 W1 W6 R1 R4)) {
    $rows{$step} or die "$reference: missing step $step\n";
}

# Wait/removal specify operations in prose rather than table cells. These
# signatures anchor them to the pathname, descriptor or argument in that prose.
sub wait_step {
    my ($call, $args) = @_;
    return 'W1' if $args =~ m{(?:/|")supervision(?:[">])};
    return 'W2' if $args =~ m{/proc/sys/kernel/random/boot_id};
    return 'W3' if $call eq 'pidfd_open';
    return 'W4' if $args =~ m{/proc/[0-9]+/stat};
    return 'W5' if $call eq 'pidfd_send_signal';
    return 'W6' if $call eq 'select' || ($call eq 'close' && $args =~ /pidfd/);
    return;
}

sub libc_call {
    my ($syscall, $args) = @_;
    my %aliases = (
        clone => 'fork', clone3 => 'fork', wait4 => 'waitpid', pread64 => 'pread',
        pselect6 => 'select', _newselect => 'select', rt_sigaction => 'sigaction',
        rt_sigprocmask => 'sigprocmask', exit_group => '_exit', exit => '_exit',
        readlinkat => 'readlink', fchmodat2 => 'fchmodat',
    );
    return $args =~ /AT_EMPTY_PATH/ ? 'fstat' : 'fstatat' if $syscall eq 'newfstatat';
    return $args =~ /RLIMIT_DATA, NULL/ ? 'getrlimit' : 'setrlimit'
        if $syscall eq 'prlimit64' && $args =~ /RLIMIT_DATA/;
    return $aliases{$syscall} // $syscall;
}

sub path_argument {
    my ($args) = @_;
    return unless $args =~ /"((?:[^"\\]|\\.)*)"/;
    my ($literal, $start) = ($1, $-[0]);
    $literal =~ s/\\([0-7]{3}|["\\])/length($1) == 3 ? chr(oct($1)) : $1/ge;
    return $literal if $literal =~ m{\A/|\A\.\./in/};
    my $base = substr($args, 0, $start);
    return "$1/$literal" if $base =~ m{<(/[^<>]+)>,\s*\z};
    return;
}

sub descriptor_path {
    my ($args) = @_;
    return $1 if $args =~ m{\A[0-9]+<(/[^<>]+)>};
    return;
}

sub absolute_path {
    my ($path) = @_;
    return unless defined $path && $path =~ m{\A/};
    my @parts;
    for my $part (split m{/+}, $path) {
        next if $part eq '' || $part eq '.';
        if ($part eq '..') { pop @parts }
        else { push @parts, $part }
    }
    return '/' . join '/', @parts;
}

my (%trace, %by_role, %state, @streams, @mappings);
my $escaped_phase = quotemeta("phase\\t$phase\\n");
my ($trace_dir, $trace_base) = $prefix =~ m{\A(.*)/([^/]+)\z}
    or die "expected a trace prefix including a directory\n";
opendir my $directory, $trace_dir or die "$trace_dir: $!\n";
my @files = sort grep { /^\Q$trace_base\E\.\d+\z/ } readdir $directory;
closedir $directory or die "$trace_dir: $!\n";
for my $name (@files) {
    my ($pid) = $name =~ /\.(\d+)\z/;
    my $file = "$trace_dir/$name";
    open my $in, '<', $file or die "$file: $!\n";
    while (<$in>) {
        chomp;
        next unless /^\[\s*(\d+)\]\s+([a-z0-9_]+)\((.*)\)\s+=\s+(.*)$/;
        my ($number, $syscall, $args, $answer) = ($1, $2, $3, $4);
        push @{$trace{$pid}}, [$number, $syscall, $args, $answer, $_];
        $by_role{C} = $pid if $syscall eq 'write' && $args =~ /^1(?:<[^>]*>)?, ".*$escaped_phase/;
        $by_role{H} = $pid if $phase eq 'run' && $syscall eq 'unshare' && $args =~ /CLONE_NEWPID/;
        $by_role{X} = $pid if $phase eq 'run' && $syscall eq 'execve' && $args =~ m{\A"\.\./in/};
    }
    close $in or die "$file: $!\n";
}
exists $by_role{C} or die "no command $phase marker in $prefix.*\n";
if ($phase eq 'run' && exists $by_role{H}) {
    for my $call (@{$trace{$by_role{H}}}) {
        my (undef, $syscall, undef, $answer) = @$call;
        $by_role{S} = $1 if $syscall =~ /^(?:clone3?|fork)$/ && $answer =~ /^([1-9]\d*)/;
    }
}

sub run_step {
    my ($role, $call, $args, $answer) = @_;
    if ($role eq 'C') {
        $state{pipe} = $1 if $call eq 'pipe2' && $answer =~ /^0/ && $args =~ /pipe:\[([0-9]+)\]/;
        if ($call eq 'openat' && $args =~ /O_CREAT/) {
            push @streams, absolute_path(path_argument($args)) // '?';
            warn "FAIL C2 open is missing O_EXCL or mode 0600: $args\n"
                unless $args =~ /O_EXCL/ && $args =~ /,\s*0?600\s*\z/;
            return 'C2';
        }
        return 'C3' if $call =~ /^open(?:at)?$/ && $args =~ m{"/dev/null"};
        return 'C4' if $call eq 'pipe2';
        return 'C5' if $call eq 'fork';
        return 'C6' if $call eq 'close' && !$state{waited} && defined $state{pipe}
            && $args =~ /pipe:\[\Q$state{pipe}\E\]/;
        if ($call eq 'waitpid') { $state{waited} = 1; return 'C7' }
        return 'C8' if $call eq 'read' && defined $state{pipe} && $args =~ /pipe:\[\Q$state{pipe}\E\]/;
        if ($call eq 'pread' && $args =~ m{/outcome>}) { $state{outcome} = 1; return 'C10' }
        if ($state{waited} && !$state{outcome}) {
            my $wait = wait_step($call, $args);
            return "C9.$wait" if defined $wait;
        }
        return 'C13' if $state{outcome} && $call eq 'close' && $args !~ m{/out/statement>};
        return 'C11' if $state{outcome} && $args =~ m{(?:/|")statement[">]};
        return 'C12' if $state{outcome} && $call eq 'fstatat';
        return 'C1' if !$state{waited} && $call =~ /^(?:openat2|getdents64|fstatat)$/;
    } elsif ($role eq 'H') {
        return 'H1' if $call =~ /^(?:prctl|getppid)$/;
        return 'H2' if $call eq 'unshare';
        if ($args =~ m{/proc/(?:self|\d+)/(setgroups|uid_map|gid_map)}) {
            push @mappings, $1 if $call =~ /^open(?:at)?$/;
            return 'H3';
        }
        return 'H4' if $call eq 'pipe2';
        if ($call eq 'fork') { $state{holder_fork} = 1; return 'H5' }
        return 'H7' if $args =~ m{/proc/(?:sys/kernel/random/boot_id|\d+/(?:stat|ns/))};
        if ($call eq 'write' && $args =~ /test-supervision/) { $state{record} = 1; return 'H8' }
        return 'H9' if $state{record} && $call =~ /^(?:close|write)$/;
        return 'H6' if $state{holder_fork} && $call eq 'close' && $args =~ /pipe:\[/;
        return 'H10' if $call eq 'waitpid';
        return 'H11' if $call eq '_exit';
    } elsif ($role eq 'S') {
        return 'S1' if $call eq 'prctl';
        if ($call eq 'setsid') { $state{session} = 1; return 'S3' }
        return ($state{session} ? 'S6' : 'S2') if $call =~ /^(?:close|read)$/ && $args =~ /pipe:\[/;
        return 'S4' if $call eq 'pipe2';
        if ($call eq 'fork') { $state{program_fork} = 1; return 'S5' }
        return ($state{program_fork} ? 'S7' : 'S5') if $call eq 'clock_gettime';
        return 'S7' if $call =~ /^(?:pidfd_open|select)$/;
        return ($args =~ /^-1,/ ? 'S9' : 'S8') if $call eq 'waitpid';
        return 'S9' if $call eq 'kill';
        return 'S10' if $call eq '_exit' || ($call eq 'write' && $args =~ /test-outcome/);
    } elsif ($role eq 'X') {
        return 'X1' if $call =~ /^(?:dup2|dup3|close_range)$/;
        return 'X2' if $call =~ /^(?:sigaction|sigprocmask)$/;
        return 'X3' if $call eq 'umask';
        return 'X4' if $call eq 'chdir';
        return 'X5' if $call =~ /^(?:getrlimit|setrlimit)$/;
        return 'X6' if $call eq 'execve';
    }
    return;
}

sub fault_policy {
    my ($step, $call) = @_;
    return 'unspecified' if $step =~ /^(?:C13|S2)$/ || ($step eq 'S9' && $call eq 'waitpid');
    return 'no-error' if $call =~ /^(?:sigaction|umask|getppid|_exit)$/;
    return 'lost' if $step eq 'H10' || $step eq 'S10';
    return 'diagnostic';
}

sub action_creates {
    my ($syscall, $args) = @_;
    return $syscall =~ /^(?:mkdir(?:at)?|(?:creat|mknod|symlink|link|rename)(?:at2?)?|mount)$/ ||
        ($syscall =~ /^open(?:at2?)?$/ && $args =~ /O_CREAT|O_TMPFILE/);
}

my $run = "$work/run";
if ($phase eq 'run') {
    # All apply to a trace with no mount/program-directed filesystem fixture.
    # Relative fixture paths are annotated by strace's directory arguments
    # (including AT_FDCWD); fail closed when a creator's path cannot be resolved.
    for my $pid (sort keys %trace) {
        for my $entry (@{$trace{$pid}}) {
            my (undef, $syscall, $args, undef, $line) = @$entry;
            next unless action_creates($syscall, $args);
            my $path = absolute_path(path_argument($args));
            if (!defined $path || $path !~ m{\A\Q$run\E(?:/|\z)}
                || $syscall =~ /^(?:mount|(?:symlink|link|rename)(?:at2?)?)$/) {
                # The fixture has no link/rename/mount: its use cannot be
                # justified by testing the source argument instead of the destination.
                warn "FAIL file creation: $pid $line\n";
            }
        }
    }
}

for my $role ($phase eq 'run' ? qw(C H S X) : 'C') {
    unless (exists $by_role{$role} && exists $trace{$by_role{$role}}) {
        warn "FAIL $phase trace has no process for role $role\n";
        next;
    }
    my (%ordinals, $active);
    $active = $role ne 'C';
    for my $entry (@{$trace{$by_role{$role}}}) {
        my ($number, $syscall, $args, $answer, $line) = @$entry;
        unless ($active) {
            $active = 1 if $syscall eq 'write' && $args =~ /^1(?:<[^>]*>)?, ".*$escaped_phase/;
            next;
        }
        last if $role eq 'C' && $syscall eq 'write' && $args =~ /^1(?:<[^>]*>)?, "(?:phase|waited|removed|remove-error|wait-error)\\t/;
        my $ordinal = ++$ordinals{$number};
        my $call = libc_call($syscall, $args);
        my $step;
        if ($phase eq 'run') {
            $step = run_step($role, $call, $args, $answer);
            $call = 'open' if $syscall eq 'openat' && ($step // '') =~ /^(?:C3|H3|H7)$/;
        } elsif ($phase eq 'wait') {
            $step = wait_step($call, $args);
        } else {
            my $wait = wait_step($call, $args);
            $step = defined $wait ? "R3.$wait" : $call eq 'fstatat' && $args =~ /"run"/ ? 'R1'
                : $call =~ /^(?:openat2?|fstatat|fchmodat|getdents64|mkdirat|unlinkat|close)$/ ? 'R4' : undef;
        }
        unless (defined $step && ($step =~ /^(?:W|R|C9\.)/ || $table{$step}{$call})) {
            warn "FAIL undocumented $role syscall at " . ($step // $phase) . ": $line\n";
            next;
        }
        ++$count{$step}{$call};
        my $policy = fault_policy($step, $call);
        my $path;
        $path = path_argument($args) if $call =~ /^(?:open(?:at2?)?|fstatat|fchmodat|readlink|unlinkat|mkdirat|chdir|execve)$/;
        $path //= descriptor_path($args) if $call eq 'getdents64' || $phase eq 'remove' || $step =~ /^(?:C9|W)/;
        # A trace PID is not necessarily the actual PID in the next fixture.
        $path =~ s{\A/proc/\d+/}{/proc/\@PID\@/} if defined $path;
        $path =~ s{\A\Q$work\E}{\@WORK\@} if defined $path;
        my $detail = $call eq 'getdents64' && $answer =~ /^[1-9]\d*/ ? 'batch' : '-';
        print join("\t", $step, $role, $number, $ordinal, $call, $policy, $path // '-', $detail), "\n";
        last if $role eq 'X' && $step eq 'X6';
    }
}

if ($phase eq 'run') {
    warn "FAIL C2 does not create exactly supervision, outcome, stdout, stderr in that order\n"
        unless join("\n", @streams) eq join("\n", map { "$run/$_" } qw(supervision outcome stdout stderr));
    warn "FAIL H3 does not open setgroups, gid_map, uid_map in that order\n"
        unless join(' ', @mappings) eq 'setgroups gid_map uid_map';
    for my $step (sort keys %minimum) {
        for my $call (sort keys %{$minimum{$step}}) {
            my $actual = $count{$step}{$call} // 0;
            next unless $actual < $minimum{$step}{$call};
            if ($call eq 'clock_gettime') {
                warn "UNOBSERVABLE $step $call: $actual traced; a vDSO call has no syscall stop\n";
            } else {
                warn "FAIL unobserved $step $call: $actual of $minimum{$step}{$call}\n";
            }
        }
    }
    warn "FAIL unobserved C9 wait\n" unless grep { /^C9\./ } keys %count;
} elsif ($phase eq 'wait') {
    for my $step (map { "W$_" } 1 .. 6) { warn "FAIL unobserved $step\n" unless $count{$step} }
} else {
    for my $step (qw(R1 R3.W1 R4)) { warn "FAIL unobserved $step\n" unless $count{$step} }
    for my $call (qw(openat2 fchmodat getdents64 unlinkat)) {
        warn "FAIL unobserved removal $call\n" unless $count{R4}{$call};
    }
}
