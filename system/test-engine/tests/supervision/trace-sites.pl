#!/usr/bin/env perl
use strict;
use warnings;

# The document supplies the sequence, including non-injectable calls. A
# matched trace supplies Linux numbers and descriptor paths, not the ranks.
@ARGV == 4 or die "usage: trace-sites.pl RUNS.md TRACE-PREFIX WORK PHASE\n";
my ($reference, $prefix, $work, $phase) = @ARGV;
my $run = "$work/run";
my (%steps, %wait, %removal, %excluded, %runtime, %terminal);
my ($section, $actor) = ('', '');
open my $spec, '<', $reference or die "$reference: $!\n";
while (<$spec>) {
    $section = $1 if /^## (.*)$/;
    if ($section eq 'What a tracer sees') {
        $actor = 'A' if /^The command, in `Test_work.acquire`:/;
        $actor = 'C' if /^The command, in `Test_run.run`:/;
        $actor = 'H' if /^The holder:/;
        $actor = 'S' if /^The supervisor:/;
        $actor = 'X' if /^The program, before it is started:/;
        if (/^\|\s*(\d+|[CHSX]\d+(?:, C\d+)?|)\s*\|\s*(.+?)\s*\|$/) {
            my ($key, $text) = ($1, $2);
            $key = "A$key" if $actor eq 'A';
            $key = "${actor}0" if $key eq '';
            $steps{$key} = $text;
        }
        $steps{P1} = $1 if /^The command, in `Test_work.prepare`: (.*)\.$/;
        if (/^ *and its signals at any moment |^ *`sigaltstack`, `rt_sigreturn`/) {
            $runtime{$_} = 1 for /`([^`]+)`/g;
        }
        if (/^ *calls\]\(#failed-calls\)\):|^ *`rt_sigaction`, `rt_sigprocmask`/) {
            $excluded{$_} = 1 for /`([^`]+)`/g;
        }
    } elsif ($section eq 'Sequence of a run') {
        $steps{$1} = $2 if /^\| (E[145]) \| .* \| (.*) \|$/;
        if (/^\| (H15|S12) \| .*\| (.*) \|$/) {
            my ($step, $text) = ($1, $2);
            ($terminal{$step}) = $text =~ /`(exit_group)`/;
        }
    } elsif ($section eq 'Waiting for the supervisor') {
        if (/^\| ([1-5])(?:, for `remove`)? \| (.*?) \| .* \|$/) { $wait{"W$1"} = $2 }
    } elsif ($section eq 'Removal') {
        if (/^\| (`WORK\/run`|a directory(?: without permission)?|each entry|the descriptor of `RUN` that `prepare` kept, when the command made the directory itself) \| (.*) \|$/) {
            $removal{$1} = $2;
        }
    }
}
close $spec or die "$reference: $!\n";
delete $runtime{exit_group}; # explicitly check the disposition at the end of H and S
$excluded{exit_group} = 1;

sub names { return $_[0] =~ /`([a-z][a-z0-9_]*)`/g }
sub fixed {
    my ($key) = @_;
    my $text = $steps{$key} // die "$reference: no tracer step $key\n";
    my %times = (twice => 2, three => 3, four => 4, five => 5);
    my @calls;
    for my $group (split /;\s*/, $text) {
        my @group_calls = names($group);
        my ($count) = $group =~ /,\s*(twice|three|four|five|[0-9]+)(?: times)?\z/;
        $count = defined $count ? ($times{$count} // $count) : 1;
        push @calls, (@group_calls) x $count;
    }
    return @calls;
}

sub literal {
    my ($args) = @_;
    return unless $args =~ /"((?:[^"\\]|\\.)*)"/;
    my ($path, $start) = ($1, $-[0]);
    $path =~ s/\\([0-7]{3}|["\\])/length($1) == 3 ? chr(oct($1)) : $1/ge;
    return ($path, substr($args, 0, $start));
}

sub path_argument {
    my ($args) = @_;
    my ($path, $base) = literal($args);
    return unless defined $path;
    return $path if $path =~ m{\A/|\A\.\./in/};
    return "$1/$path" if $base =~ m{<(/[^<>]+)>,\s*\z};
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

sub stdout_write { return $_[0] eq 'write' && $_[1] =~ /^1(?:<.*?>)?, "/ }

my (%trace, %by_role);
my $marker = $phase =~ /^(?:wide|reopen|forged(?:-closed|-version)?)$/ ? 'remove'
    : $phase =~ /^(?:links|raising-handler)$/ ? 'run'
    : $phase eq 'links-acquire' ? 'acquire' : $phase;
my $escaped_marker = quotemeta("phase\\t$marker\\n");
my ($trace_dir, $trace_base) = $prefix =~ m{\A(.*)/([^/]+)\z}
    or die "trace prefix requires a directory\n";
opendir my $directory, $trace_dir or die "$trace_dir: $!\n";
my @files = sort grep { /^\Q$trace_base\E\.\d+\z/ } readdir $directory;
closedir $directory or die "$trace_dir: $!\n";
for my $name (@files) {
    my ($pid) = $name =~ /\.(\d+)\z/;
    open my $in, '<', "$trace_dir/$name" or die "$name: $!\n";
    while (<$in>) {
        chomp;
        next unless /^\[\s*(\d+)\]\s+([a-z0-9_]+)\((.*)\)\s+=\s+(.*)$/;
        my ($number, $call, $args, $answer) = ($1, $2, $3, $4);
        push @{$trace{$pid}}, {number => $number, call => $call, args => $args, answer => $answer};
        $by_role{C} = $pid if stdout_write($call, $args) && $args =~ /$escaped_marker/;
        $by_role{X} = $pid if $call eq 'execve' && $args =~ m{\A"\.\./in/};
    }
    close $in or die "$name: $!\n";
}

my (%stream, $prepared_fd);
if (defined $by_role{C}) {
    my $active;
    for my $event (@{$trace{$by_role{C}}}) {
        my ($call, $args, $answer) = @{$event}{qw(call args answer)};
        if (stdout_write($call, $args)) {
            if ($args =~ /$escaped_marker/) { $active = 1; next }
            last if $active && $args =~ /phase\\treturned\\n/;
        }
        # Test_work.prepare owns a separate RUN descriptor before the remove
        # marker. The walk opens its own and then remove retires both.
        if (!$active && $call eq 'openat2' && $answer =~ m{\A(\d+)<\Q$run\E>}) {
            $prepared_fd = $1;
        }
        next unless $active;
        push @{$stream{C}}, $event;
        $by_role{H} //= $1 if $call eq 'clone' && $answer =~ /^([1-9]\d*)/;
    }
}
if (exists $by_role{H}) {
    for my $event (@{$trace{$by_role{H}} // []}) {
        $by_role{S} //= $1 if $event->{call} eq 'clone' && $event->{answer} =~ /^([1-9]\d*)/;
    }
}
for my $role (qw(H S X)) {
    next unless exists $by_role{$role};
    for my $event (@{$trace{$by_role{$role}} // []}) {
        push @{$stream{$role}}, $event;
        last if $role eq 'X' && $event->{call} eq 'execve';
    }
}

sub creation {
    my ($event) = @_;
    my ($call, $args) = @{$event}{qw(call args)};
    return $call =~ /^(?:mkdir(?:at)?|(?:creat|mknod|symlink|link|rename)(?:at2?)?|mount)$/ ||
        ($call =~ /^open(?:at2?)?$/ && $args =~ /O_CREAT|O_TMPFILE/);
}
if ($phase eq 'run') {
    for my $pid (sort keys %trace) {
        my $position = 0;
        for my $event (@{$trace{$pid}}) {
            ++$position;
            next unless creation($event);
            my $path = absolute_path(path_argument($event->{args}));
            if (!defined $path || $path !~ m{\A\Q$run\E(?:/|\z)}
                || $event->{call} =~ /^(?:mount|(?:symlink|link|rename)(?:at2?)?)$/) {
                warn "FAIL PID $pid position $position $event->{call}: creation outside RUN or unresolved path: $event->{args}\n";
            }
        }
    }
}
if ($phase eq 'links' || $phase eq 'links-acquire') {
    warn "FAIL C position 1: missing $marker phase marker\n" unless defined $by_role{C};
    for my $role (qw(C H S X)) {
        my $position = 0;
        for my $event (@{$stream{$role} // []}) {
            ++$position;
            my ($call, $args, $answer) = @{$event}{qw(call args answer)};
            if ($role eq 'H' && $call eq 'write' && $args =~ m{^\d+<\Q$run\E/supervision>}) {
                my ($record) = literal($args);
                if (defined $record && $record =~ /^test-supervision 1\\n/) {
                    $record =~ s/\\n/\n/g;
                    print $record;
                }
            }
            # A descriptor resolving to an outside fixture also proves that an
            # otherwise plausible openat2 call followed the link in RUN.
            if ("$args $answer" =~ m{\Q$work\E/outside-(?:dir|file|record)(?:[/">]|\z)}) {
                warn "FAIL $role position $position $call: inspected an outside link target\n";
            }
        }
    }
    exit;
}
defined $by_role{C} or die "FAIL C position 1: missing $marker phase marker\n";

my ($role, $position, @events, %rank, %fds);
sub phase_stream {
    ($role) = @_;
    $position = 0;
    @events = grep {
        !$runtime{$_->{call}} &&
        # With blocked, noted signals the runtime polls their mask at safe
        # points. Read-only polling is separate from changing the mask.
        !($phase eq 'raising-handler' && $_->{call} eq 'rt_sigprocmask' &&
            $_->{args} =~ /^SIG_BLOCK, NULL,/)
    } @{$stream{$role} // []};
    %rank = ();
    %fds = ();
}
sub next_call {
    return $events[0] ? $events[0]{call} : '';
}
sub fault_policy {
    my ($step, $call) = @_;
    return 'outside' if $excluded{$call};
    return 'ignored-map-close' if $call eq 'close' && $step eq 'H4';
    return 'outside' if $call eq 'close' && $step !~ /^(?:C9|H7|H11|S2|S8)$/;
    return 'holder-lost' if $step eq 'H14';
    return 'supervisor-exit' if $step eq 'S12';
    return 'diagnostic';
}
sub take {
    my ($step, $call, $expected_path) = @_;
    my $event = shift @events;
    ++$position;
    my $rank = ++$rank{$call};
    my $actual = $event ? $event->{call} : 'end of trace';
    if ($actual ne $call) {
        warn "FAIL $role position $position $step: expected $call ($rank), got $actual\n";
        return;
    }
    my ($args, $answer) = @{$event}{qw(args answer)};
    my $path;
    if ($call =~ /^(?:open(?:at2?)?|newfstatat|fchmodat|readlink|unlinkat|mkdirat|chdir|execve)$/) {
        $path = path_argument($args);
    } elsif ($call =~ /^(?:read|pread64|write|fstat|fchmod|getdents64|flock|close)$/ && $args =~ /\A(\d+)/) {
        $path = $fds{$1};
        $path //= $1 if $args =~ m{\A\d+<(/[^<>]+)(?:<[^>]+>)?>};
    }
    if (defined $expected_path && (!defined $path || $path ne $expected_path)) {
        warn "FAIL $role position $position $step $call: expected path $expected_path, got "
            . ($path // 'no path') . "\n";
    }
    if ($call =~ /^open(?:at2?)?$/ && $answer =~ /^(\d+)/ && defined $path) {
        $fds{$1} = $path;
    }
    delete $fds{$1} if $call eq 'close' && $args =~ /^(\d+)/;
    $path = $work if $step eq 'A1' || ($step eq 'A4' && $call eq 'readlink');
    $path =~ s{\A/proc/\d+/}{/proc/\@PID\@/} if defined $path;
    $path =~ s{\A\Q$work\E(?=/|\z)}{\@WORK\@} if defined $path;
    my $detail = $call eq 'getdents64' && $answer =~ /^[1-9]\d*/ ? 'batch' : '-';
    $detail = "fd=$1" if $step eq 'S4' && $call eq 'read' && $args =~ /^(\d+)</;
    print join("\t", $step, $role, $event->{number}, $rank, $call,
        fault_policy($step, $call), $path // '-', $detail), "\n";
    return $event;
}
sub rest {
    for my $event (@events) {
        warn "FAIL $role position " . ++$position . ": unexpected $event->{call} after the documented sequence\n";
    }
}
sub sequence {
    my ($step, @calls) = @_;
    take($step, $_) for @calls;
}
sub pipe_byte {
    my ($step, $event, $expected) = @_;
    return unless $event;
    my ($bytes) = literal($event->{args});
    warn "FAIL $role position $position $step $event->{call}: expected byte $expected on a pipe\n"
        unless defined $bytes && $bytes eq $expected && $event->{args} =~ /^(\d+)<pipe:/;
}
sub repeated {
    my ($step, $call, $stop, $path) = @_;
    while (my $event = take($step, $call, $path)) {
        return if $event->{answer} =~ $stop;
        if ($event->{answer} =~ /^-1 EINTR/ && next_call() ne $call) {
            warn "FAIL $role position $position $step $call: interruption not retried\n";
            return;
        }
        if ($event->{answer} =~ /^-1 / && $event->{answer} !~ /^-1 EINTR/) {
            warn "FAIL $role position $position $step $call: expected end of stream, got $event->{answer}\n";
            return;
        }
    }
}
sub wait_calls {
    my ($parent, $live, $bounded) = @_;
    my @w2 = names($wait{W2});
    my @w3 = names($wait{W3});
    my @w4 = names($wait{W4});
    my @w5 = names($wait{W5});
    take("${parent}W2", $_, '/proc/sys/kernel/random/boot_id') for @w2;
    my $pidfd = take("${parent}W3", $w3[0]);
    return if !$live && $pidfd && $pidfd->{answer} =~ /^-1 ESRCH/;
    sequence("${parent}W4", @w4);
    my $selected = take("${parent}W5", $w5[0]);
    if ($bounded && $selected) {
        my ($seconds, $nanoseconds) = $selected->{args} =~ /,\s*\{tv_sec=(\d+), tv_nsec=(\d+)\},/;
        warn "FAIL $role position $position ${parent}W5 pselect6: expected the 10-second bound\n"
            unless defined $seconds && $seconds >= 9 && $seconds + $nanoseconds / 1e9 <= 10
                && $selected->{answer} =~ /^0\b/;
    }
    take("${parent}W5", $w5[1]);
}
sub input_directory {
    my ($dir, $entry, @nested) = @_;
    my ($open, $seek, $read, $close, $stat) = fixed('C1');
    take('C1', $open, $dir);
    take('C1', $seek);
    repeated('C1', $read, qr/^0(?:\s|\z)/, $dir);
    take('C1', $close, $dir);
    take('C1', $stat, "$dir/$entry");
    input_directory("$dir/$entry", @nested) if @nested;
}
sub command_start {
    phase_stream('C');
    input_directory("$run/in", 'bin', 'probe');
    my @opens = fixed('C2, C3');
    for my $entry (qw(supervision outcome stdout stderr)) {
        my $opened = take('C2', shift(@opens), "$run/$entry");
        warn "FAIL C position $position C2 openat: expected new file with mode 0600\n"
            if $opened && $opened->{args} !~ /O_CREAT.*O_EXCL.*,\s*0?600\s*\z/;
    }
    take('C3', shift(@opens), '/dev/null');
    sequence('C4', fixed('C4'));
    my $liveness = take('C5', fixed('C5'));
    my ($block) = fixed('C6');
    take('C6', $block);
    return $liveness;
}

sub raising_handler {
    my $liveness = command_start();
    my (undef, $around_handler) = fixed('C6');
    take('C6.handler', $around_handler);
    my $query = take('C6.handler', 'rt_sigprocmask');
    warn "FAIL C position $position C6 handler: expected the handler's mask query\n"
        if $query && $query->{args} !~ /^SIG_BLOCK, \[\], /;
    take('C6.handler', $around_handler);
    my @pipe_ends = $liveness ? $liveness->{args} =~ /(\d+)<pipe:/g : ();
    warn "FAIL C C5: expected both liveness pipe descriptors\n" unless @pipe_ends == 2;
    my %opened = map { $_ => 1 } keys(%fds), @pipe_ends;
    my $blocked = take('E1', fixed('E1'));
    warn "FAIL C position $position E1: expected all signals blocked before cleanup\n"
        if $blocked && $blocked->{args} !~ /^SIG_(?:BLOCK|SETMASK), ~\[(?:KILL STOP)?\], /;
    my ($close) = fixed('E4');
    while (next_call() eq $close) {
        my $closed = take('E4', $close);
        warn "FAIL C position $position E4: unexpected descriptor or failed close\n"
            unless $closed->{args} =~ /^(\d+)/ && delete($opened{$1}) && $closed->{answer} =~ /^0\b/;
    }
    warn "FAIL C E4: descriptors still open: ", join(', ', sort keys %opened), "\n" if %opened;
    my $restored = take('E5', fixed('E5'));
    warn "FAIL C position $position E5: expected the entry mask restored after cleanup\n"
        if $restored && $restored->{args} !~ /^SIG_SETMASK, \[USR1 USR2\], /;
    rest(); # A fork, successful or not, is outside the exceptional sequence.
}

sub normal_run {
    command_start();
    sequence($_, fixed($_)) for map { "C$_" } 7..10;
    repeated('C11', (fixed('C11'))[0], qr/^0(?:\s|\z)/);
    wait_calls('C12.', 0);
    repeated('C13', (fixed('C13'))[0], qr/^0(?:\s|\z)/, "$run/outcome");
    my ($stream_stat, $path_stat, $chmod) = fixed('C14');
    for my $entry (qw(stdout stderr)) {
        take('C14', $stream_stat, "$run/$entry");
        take('C14', $path_stat, "$run/$entry");
        my $changed = take('C14', $chmod, "$run/$entry");
        warn "FAIL C position $position C14 fchmod: expected mode 0600\n"
            if $changed && $changed->{args} !~ /,\s*0?600\z/;
    }
    my ($open, $stat, $read, $close) = fixed('C15');
    take('C15', $open, "$run/out/statement");
    take('C15', $stat, "$run/out/statement");
    repeated('C15', $read, qr/^0(?:\s|\z)/, "$run/out/statement");
    take('C15', $close, "$run/out/statement");
    my ($open_result, $stat_result, $close_result) = fixed('C16');
    my $opened = take('C16', $open_result, "$run/out/z");
    warn "FAIL C position $position C16 openat2: expected a nonblocking read open\n"
        if $opened && ($opened->{args} !~ /O_RDONLY/ || $opened->{args} !~ /O_NONBLOCK/ ||
            $opened->{args} =~ /O_PATH/);
    take('C16', $stat_result, "$run/out/z");
    take('C16', $close_result, "$run/out/z");
    # Four C2 files, /dev/null, and the still-open C5 pipe read end.
    take('C17', (fixed('C17'))[0], $_) for (map { "$run/$_" } qw(supervision outcome stdout stderr)), '/dev/null', undef;
    rest();

    phase_stream('H');
    sequence($_, fixed($_)) for map { "H$_" } 0..3;
    my @maps = fixed('H4');
    for my $file (qw(setgroups gid_map uid_map)) {
        take('H4', shift(@maps), "/proc/self/$file") for 1..3;
    }
    sequence($_, fixed($_)) for map { "H$_" } 5..7;
    pipe_byte('H8', take('H8', (fixed('H8'))[0]), '!');
    sequence('H9', fixed('H9'));
    my ($record, $relay) = fixed('H10');
    my $disk = take('H10', $record, "$run/supervision");
    my $pipe = take('H10', $relay);
    if ($disk && $pipe) {
        my ($disk_bytes) = literal($disk->{args});
        my ($pipe_bytes) = literal($pipe->{args});
        warn "FAIL H position $position H10 write: disk and pipe supervision differ\n"
            unless defined $disk_bytes && defined $pipe_bytes && $disk_bytes eq $pipe_bytes &&
                $disk_bytes =~ /^test-supervision 1\\n/;
    }
    my ($start_write, $start_close) = fixed('H11');
    pipe_byte('H11', take('H11', $start_write), '!');
    take('H11', $start_close);
    repeated('H12', (fixed('H12'))[0], qr/^0(?:\s|\z)/);
    sequence('H13', fixed('H13'));
    my $outcome = take('H14', (fixed('H14'))[0], "$run/outcome");
    if ($outcome) {
        my ($bytes) = literal($outcome->{args});
        warn "FAIL H position $position H14 write: expected the ordinary outcome bytes\n"
            unless defined $bytes && $bytes eq 'test-outcome 1\nexited 0\n';
    }
    take('H15', $terminal{H15});
    rest();

    phase_stream('S');
    sequence($_, fixed($_)) for map { "S$_" } 0..2;
    pipe_byte('S3', take('S3', (fixed('S3'))[0]), '!');
    pipe_byte('S4', take('S4', (fixed('S4'))[0]), '!');
    sequence($_, fixed($_)) for map { "S$_" } 5..7;
    my ($close_exec, $select_exec, $read_exec) = fixed('S8');
    take('S8', $close_exec);
    while (take('S8', $select_exec)) {
        my $read = take('S8', $read_exec) or last;
        last if $read->{answer} =~ /^0(?:\s|\z)/;
    }
    sequence('S9', fixed('S9'));
    sequence('S10', fixed('S10'));
    my ($kill, $wait) = fixed('S11');
    take('S11', $kill);
    repeated('S11', $wait, qr/^-1 ECHILD/);
    my $report = take('S12', (fixed('S12'))[0]);
    pipe_byte('S12', $report, 'test-outcome 1\nexited 0\n');
    take('S12', $terminal{S12});
    rest();

    phase_stream('X');
    sequence($_, fixed($_)) for map { "X$_" } 0..5;
    my ($mark, $exec) = fixed('X6');
    pipe_byte('X6', take('X6', $mark), 'x');
    take('X6', $exec, '../in/bin/probe');
    rest();
}

sub removal_directory {
    my ($path, $tree, $depth) = @_;
    my $root = $depth == 0;
    my ($open, $chmod, $seek, $dents, $close, $unlink) = names($removal{'a directory'});
    my ($stat, $unlink_entry) = names($removal{'each entry'});
    if ($path eq "$run/work/closed") {
        take('R4', $_, $path) for names($removal{'a directory without permission'});
    }
    # The 33rd directory below RUN displaces work. Its initial open,
    # chmod and directory read have their own prescribed order; the
    # reference does not place the cache eviction among these calls.
    my $spill = $phase eq 'reopen' && $depth == 33;
    my $evict_if_ready = sub {
        if ($spill && next_call() eq $close) {
            take('R4.evict', $close, "$run/work");
            $spill = 0;
        }
    };
    $evict_if_ready->();
    take('R4', $open, $path);
    $evict_if_ready->();
    my $changed = take('R4', $chmod, $path);
    warn "FAIL C position $position R4 fchmod: expected mode 0700\n"
        if $changed && $changed->{args} !~ /,\s*0?700\z/;
    if ($root) {
        my ($open_record, $stat_record, $read_record, $close_record) = names($wait{W1});
        my $record = take('R3.W1', $open_record, "$run/supervision");
        warn "FAIL C position $position R3.W1 openat2: expected a read from RUN's descriptor\n"
            if $record && $record->{args} !~ m{\A[0-9]+<\Q$run\E>, "supervision",};
        if ($phase eq 'forged-closed') {
            warn "FAIL C position $position R3.W1 openat2: expected EACCES\n"
                if $record && $record->{answer} !~ /^-1 EACCES/;
        } elsif ($phase eq 'remove' || $phase =~ /^forged/) {
            take('R3.W1', $stat_record, "$run/supervision");
            repeated('R3.W1', $read_record, qr/^0(?:\s|\z)/, "$run/supervision");
            take('R3.W1', $close_record, "$run/supervision");
        }
        wait_calls('R3.', 1, 1) if $phase eq 'forged';
    }
    $evict_if_ready->();
    take('R4', $seek);
    $evict_if_ready->();
    repeated('R4', $dents, qr/^0(?:\s|\z)/, $path);
    take('R4.evict', $close, "$run/work") if $spill;
    my %remaining = %$tree;
    for (1 .. keys %remaining) {
        my $entry = take('R4', $stat) or last;
        my ($name) = literal($entry->{args});
        unless (defined $name && exists $remaining{$name}) {
            warn "FAIL C position $position R4 $stat: unexpected entry " . ($name // '?') . " in $path\n";
            last;
        }
        my $child = delete $remaining{$name};
        my $child_path = "$path/$name";
        if (defined $child) { removal_directory($child_path, $child, $depth + 1) }
        else { take('R4', $unlink_entry, $child_path) }
    }
    if (keys %remaining) {
        warn "FAIL C position $position R4 $stat: entries missing in $path: " . join(', ', sort keys %remaining) . "\n";
    }
    my $reopen = $phase eq 'reopen' && $depth == 2 && $path =~ m{\A\Q$run\E/work/};
    my $reopen_first = $reopen && next_call() eq $open;
    my $reopen_work = sub {
        my $opened = take('R4.reopen', $open, "$run/work");
        warn "FAIL C position $position R4.reopen openat2: expected work relative to RUN\n"
            if $opened && $opened->{args} !~ m{\A[0-9]+<\Q$run\E>, "work",};
    };
    $reopen_work->() if $reopen_first;
    take('R4', $close, $path);
    $reopen_work->() if $reopen && !$reopen_first;
    take('R4', $unlink, $path);
}

if ($phase eq 'run') {
    normal_run();
} elsif ($phase eq 'raising-handler') {
    raising_handler();
} else {
    phase_stream('C');
    if ($phase eq 'wait') { wait_calls('', 1) }
    elsif ($phase eq 'prepare') {
        my @calls = fixed('P1');
        take('P1', shift(@calls), $_) for ($run, $run, map { "$run/$_" } qw(in work out));
    } elsif ($phase eq 'acquire') {
        my $components = grep { length } split m{/}, $work;
        sequence('A1', (fixed('A1')) x $components);
        sequence($_, fixed($_)) for qw(A2 A3);
        my ($stat, $resolve, $entry) = fixed('A4');
        take('A4', $stat);
        take('A4', $resolve) for 1..$components;
        take('A4', $entry);
        take('A5.R1', (names($removal{'`WORK/run`'}))[0], $run);
    } elsif ($marker eq 'remove') {
        my %entries = (sentinel => undef);
        if ($phase eq 'wide') { $entries{sprintf '%04d-%s', $_, 'w' x 100} = undef for 1..1500 }
        elsif ($phase eq 'reopen') {
            my $nested = {leaf => undef};
            $nested = {('d' x 64) => $nested} for 1..31;
            $entries{'d' x 64} = $nested;
        } elsif ($phase eq 'remove') { $entries{closed} = {leaf => undef} }
        my %tree = (in => {}, out => {}, work => \%entries);
        $tree{supervision} = undef if $phase eq 'remove';
        if ($phase =~ /^forged/) {
            %tree = (in => {bin => {probe => undef}}, out => {}, work => {},
                map { $_ => undef } qw(supervision outcome stdout stderr));
        }
        take('R1', (names($removal{'`WORK/run`'}))[0], $run);
        removal_directory($run, \%tree, 0);
        my ($close) = names($removal{'the descriptor of `RUN` that `prepare` kept, when the command made the directory itself'});
        my $retired = take('R4.prepared', $close, $run);
        warn "FAIL C position $position R4.prepared close: expected prepared RUN descriptor\n"
            unless defined $prepared_fd && $retired && $retired->{args} =~ /\A\Q$prepared_fd\E</;
    } else { die "unknown phase: $phase\n" }
    rest();
}
