#!/usr/bin/env perl
use strict;
use warnings;
use Errno qw(ENOENT ESRCH);
use Fcntl qw(:flock O_DIRECTORY O_RDONLY);
use File::Spec;
use File::Basename qw(basename dirname);
use JSON::PP qw(decode_json encode_json);
use POSIX qw(WNOHANG);
use Time::HiRes qw(CLOCK_MONOTONIC clock_gettime sleep);

sub bytes {
    my ($path, $optional) = @_;
    open my $in, '<:raw', $path or do {
        return undef if $optional && ($! == ENOENT || $! == ESRCH);
        die "$path: $!\n";
    };
    local $/;
    my $value = <$in> // '';
    close $in or die "$path: $!\n";
    return $value;
}

sub lines {
    my ($path) = @_;
    my $text = bytes($path);
    return () if $text eq '';
    $text =~ s/\n\z// or die "$path: missing final LF\n";
    return ('') if $text eq '';
    return split /\n/, $text, -1;
}

sub check_runs {
    my ($path) = @_;
    my $name = qr/[a-z][a-z0-9-]{0,63}/;
    my $key = qr/[0-9a-f]{64}/;
    my $test = qr/(?:[^ \\\t\n]|\\[ n\\])+/;
    my $in_runs = 0;
    my @runs;
    for my $line (lines($path)) {
        if ($line =~ m{\A(?:executed|failed) $name:$name $name $key\z}) {
            die "$path: engine output after a run: $line\n" if $in_runs;
            next;
        }
        if ($line =~ m{\Ahit ($name):($name) $name $key\z}) {
            # The two interfaces use the same shape. Only two projects are
            # asked for scenarios here, and probe is their only build target
            # with actions; the other targets in those projects export files.
            if (($1 ne 'build-systemtest' && $1 ne 'corpus-systemtest') || $2 eq 'probe') {
                die "$path: engine hit after a run: $line\n" if $in_runs;
                next;
            }
        }
        if ($line =~ /\A(?:pass|hit|failure|timeout|infrastructure-error) $name:$name $test $key\z/ ||
            $line =~ /\Aunavailable $name:$name $test $key $name\z/) {
            $in_runs = 1;
            push @runs, $line;
            next;
        }
        die "$path: non-run line after a run: $line\n" if $in_runs;
        die "$path: unexpected stdout: $line\n"
            unless $line =~ /\A(?:(?:rejected|skipped) $name:$name(?: .*)?|package $name:$name node,\d+,b3:$key|candidate node,\d+,b3:$key)\z/;
    }
    return @runs;
}

sub report {
    my ($path, $unfinished) = @_;
    my @lines;
    if (defined $unfinished) {
        my $text = bytes($path);
        $text =~ s/[^\n]*\z//; # A killed writer can leave part of the last event.
        @lines = split /\n/, $text;
    } else {
        @lines = lines($path);
    }
    die "$path: invalid report header\n" unless (@lines && shift(@lines) eq 'test-report 1');
    my $time = 0;
    my $end = 0;
    for my $line (@lines) {
        my ($when, $event) = $line =~ /\A(0|[1-9][0-9]*) ([a-z].*)\z/
            or die "$path: invalid event $line\n";
        die "$path: invalid time or event after end: $line\n"
            if $when < $time || $when > 4611686018427387903 || $end;
        $time = $when;
        $end = $event =~ /\Aend /;
        # Keep the error and cause independently of the variable trace between them.
        next if $event =~ /\Aframe (?:call|expansion) /;
        print "$event\n";
    }
}

sub evaluation_engines {
    my ($path) = @_;
    my $string = qr/"(?:[^"\\]|\\.)*"/;
    my ($pending, $engine);
    for my $line (lines($path)) {
        if ($line =~ /\Aoperation [1-9][0-9]* run /) {
            die "$path: overlapping commands\n" if defined $pending;
            my ($ordinal, $arguments) =
                $line =~ /\Aoperation ([1-9][0-9]*) run "host" [1-9][0-9]* ($string)\z/
                or die "$path: wrong evaluation operation: $line\n";
            # TEXT escapes the entire canonical argument vector. Decode it,
            # then decode the individual strings of this fixture's argv.
            my ($shell, $flag, $script, $zero, $hex) =
                decode_json($arguments) =~ /\A\[($string) ($string) ($string)(?: ($string) ($string))?\]\z/;
            die "$path: expected a shell command: $line\n"
                unless defined $script && decode_json($shell) eq '/bin/sh' && decode_json($flag) eq '-c';
            ($engine) = decode_json($script) =~ m{\Aexec "\$PWD/(installed|built)/hlab-build" evaluate(?: |\z)};
            if (defined $hex && decode_json($zero) eq 'sh' &&
                decode_json($script) eq 'printf "%s\n" "$1"' && decode_json($hex) =~ /\A[0-9a-f]+\z/) {
                $engine = 'export';
            }
            die "$path: expected an engine invocation: $line\n" unless defined $engine;
            $pending = $ordinal;
        } elsif (defined $pending && $line =~ /\Adone \Q$pending\E /) {
            die "$path: evaluation command did not exit successfully: $line\n"
                unless $line =~ /\Adone \Q$pending\E exited 0(?: [0-9]+){4}\z/;
            print "$engine\n";
            undef $pending;
        }
    }
    die "$path: unfinished evaluation command\n" if defined $pending;
}

sub bundle {
    my ($path) = @_;
    my $hex = bytes($path);
    die "$path: expected a line of lowercase hexadecimal bytes\n" unless $hex =~ s/\n\z// && $hex =~ /\A(?:[0-9a-f]{2})+\z/;
    binmode STDOUT, ':raw';
    print pack('H*', $hex);
}

sub streams {
    my ($report, $directory, $environment, $prefix) = @_;
    my $stdout = bytes("$directory/environment-$environment.stdout");
    my $stderr = bytes("$directory/environment-$environment.stderr");
    open my $runs, '>', "$prefix.runs" or die "$prefix.runs: $!\n";
    my ($ordinal, $start);
    my ($number, $out_end, $err_end) = (0, 0, 0);
    for my $line (lines($report)) {
        if ($line =~ /\Aoperation ([1-9][0-9]*) run "\Q$environment\E" ([1-9][0-9]*) (.*)\z/) {
            die "$report: overlapping commands in $environment\n" if defined $ordinal;
            ($ordinal, $start) = ($1, $2);
        } elsif (defined $ordinal && $line =~ /\Adone \Q$ordinal\E /) {
            my ($status, $out, $out_size, $err, $err_size) =
                $line =~ /\Adone \Q$ordinal\E exited ([0-9]+) ([0-9]+) ([0-9]+) ([0-9]+) ([0-9]+)\z/
                or die "$report: expected an exited command: $line\n";
            die "$report: invalid stream offsets: $line\n"
                unless $out == $out_end && $err == $err_end
                    && $out + $out_size <= length $stdout && $err + $err_size <= length $stderr;
            ++$number;
            print {$runs} "$number $start $status $out_size $err_size\n";
            open my $part, '>:raw', "$prefix.$number" or die "$prefix.$number: $!\n";
            print {$part} substr($stdout, $out, $out_size);
            close $part or die "$prefix.$number: $!\n";
            ($out_end, $err_end) = ($out + $out_size, $err + $err_size);
            undef $ordinal;
        }
    }
    die "$report: unfinished command or unaccounted stream bytes in $environment\n"
        if defined $ordinal || $out_end != length $stdout || $err_end != length $stderr;
    close $runs or die "$prefix.runs: $!\n";
}

sub scenario_fault {
    my ($original, $definition, @argv) = @_;
    my $text = bytes($original);
    my $count;
    if ($definition eq 'root') {
        my $probe = q~printf '%s' \"$PWD\"~;
        $count = $text =~ s/\Q$probe\E/printf '%s' relative/;
    } elsif ($definition eq 'bundle-listing-command') {
        # Add a hidden entry inside the moved directory, then run its real
        # listing unchanged. It has no effect on the witness or its loader.
        my $arguments = '["/bin/sh" "-ec" listing-script "sh" "."]';
        $count = $text =~ s{\Q$arguments\E}{["/bin/sh" "-ec" (str ": > .unexpected\\n" listing-script) "sh" "."]};
    } else {
        my $fields = '{:arguments [' . join(' ', map { encode_json($_) } @argv) . ']';
        $fields .= ' :environment {"LD_DEBUG" "libs"}' if $definition eq 'moved-command';
        my $replacement = "(def $definition\n  (merge t/plain-fields\n         $fields}))";
        $count = $text =~ s/^\(def \Q$definition\E\n(?:[^\n]+\n)+?(?=\n)/$replacement\n/m;
    }
    die "$original: could not replace one $definition\n" unless $count == 1;
    print $text;
}

sub assertion {
    my ($report, $source, $expected) = @_;
    my ($line_number, $column, @places) = (0);
    for my $line (lines($source)) {
        ++$line_number;
        if ($line =~ /\(is /) {
            $column = "$line_number:" . ($-[0] + 1);
        }
        push @places, "modules/build/distribution.sexp:$column" if index($line, qq{"$expected"}) >= 0;
    }
    die "$source: expected one site for $expected, found @places\n" unless @places == 1;
    my @events = lines($report);
    my @errors = grep { /\A(?:error|cause) / } @events;
    if (@errors == 1 && $events[-1] eq 'end failure') {
        my $string = qr/"(?:[^"\\]|\\.)*"/;
        my ($message, $place) = $errors[0] =~ /\Aerror :test\/failure ($string) $string ($string)\z/;
        if (defined $place && decode_json($place) eq $places[0]) {
            my $text = decode_json($message);
            return if $text =~ / \x{2014} \Q$expected\E(?: \(|\z)/;
        }
    }
    die "$report: expected only '$expected' at $places[0]\n", map { "$_\n" } @errors;
}

sub proc_stat {
    my ($pid) = @_;
    my $text = bytes("/proc/$pid/stat", 1) // return;
    return if $text eq '';
    my ($rest) = $text =~ /\A[0-9]+ \(.*\) (.*)\n\z/s
        or die "/proc/$pid/stat: invalid format\n";
    return (split / /, $rest)[0, 1, 19]; # state, PPid, start time
}

sub monotonic_ms { return int(1000 * clock_gettime(CLOCK_MONOTONIC)); }

sub alive {
    my ($pid, $birth) = @_;
    my ($state, undef, $start) = proc_stat($pid);
    return defined $start && $start eq $birth && $state !~ /[ZX]/;
}

sub descendants {
    my %children;
    for my $path (glob '/proc/[0-9]*') {
        my ($pid) = $path =~ m{/([0-9]+)\z} or next;
        my ($state, $parent, $birth) = proc_stat($pid);
        push @{$children{$parent}}, [$pid, $birth, $state] if defined $parent;
    }
    my @found;
    my @pending = ($$);
    while (@pending) {
        my $parent = shift @pending;
        for my $process (@{$children{$parent} // []}) {
            push @found, $process if $process->[2] !~ /[ZX]/;
            push @pending, $process->[0];
        }
    }
    return @found;
}

sub reap_request {
    my ($evidence, $tracer, $intentional_kill, $timeout_ms, @command) = @_;
    # Linux x86-64 prctl(PR_SET_CHILD_SUBREAPER, 1).
    syscall(157, 36, 1, 0, 0, 0) == 0 or die "set child subreaper: $!\n";
    open my $log, '>:raw', "$evidence.processes" or die "$evidence.processes: $!\n";
    my $interrupt = 0;
    local $SIG{INT} = local $SIG{TERM} = sub { $interrupt = 1 };
    my $began = monotonic_ms();
    my $launch = fork // die "fork: $!\n";
    if (!$launch) {
        %ENV = ();
        exec @command or die "exec $command[0]: $!\n";
    }
    my ($pid, $birth, $status, $listed);
    my $failure = 0;
    while (1) {
        while ((my $finished = waitpid(-1, WNOHANG)) > 0) {
            $status = $? if $finished == $launch;
        }
        if (!defined $pid) {
            my $identity = bytes("$evidence.command-pid", 1) // '';
            ($pid, $birth) = $identity =~ /\A([1-9][0-9]*) ([0-9]+)\n\z/;
        }
        if (!$listed && defined $pid && !alive($pid, $birth)) {
            my @left = grep { !$tracer || $_->[0] != $launch } descendants();
            print {$log} 'elapsed-ms ', monotonic_ms() - $began, "\n";
            for my $process (@left) {
                my ($left_pid, $left_birth) = @$process;
                my $argv = bytes("/proc/$left_pid/cmdline", 1) // '';
                $argv =~ s/\0/ /g;
                print {$log} "live $left_pid $left_birth $argv\n";
            }
            if (@left && !$intentional_kill) {
                $failure = 125;
                print STDERR "processes left when the command ended: $evidence.processes\n";
            }
            $listed = 1;
        }
        if ($interrupt || monotonic_ms() - $began >= $timeout_ms) {
            $failure = $interrupt ? 125 : 124;
        }
        if ($failure) {
            my @left = descendants();
            last if !@left && defined $status;
            for my $process (reverse @left) {
                my ($left_pid, $left_birth) = @$process;
                my $fd = syscall(434, 0 + $left_pid, 0); # pidfd_open
                next if $fd < 0 && $! == ESRCH;
                die "pidfd_open $left_pid: $!\n" if $fd < 0;
                open my $pidfd, '<&=', $fd or die "open pidfd: $!\n";
                if (alive($left_pid, $left_birth)) {
                    syscall(424, $fd, 9, 0, 0) == 0 || $! == ESRCH or die "signal $left_pid: $!\n";
                }
                close $pidfd or die "close pidfd: $!\n";
            }
        } elsif (defined $status && ($listed || !defined $pid)) {
            last;
        }
        sleep .020;
    }
    close $log or die "$evidence.processes: $!\n";
    exit $failure if $failure;
    die "could not observe the command's identity: $evidence\n" unless $listed;
    exit(($status & 127) ? 128 + ($status & 127) : $status >> 8);
}

sub child {
    my ($pid) = @_;
    my $text = bytes("/proc/$pid/task/$pid/children");
    $text =~ /\A([1-9][0-9]*) \z/ or die "expected one child of $pid, found '$text'\n";
    return $1;
}

sub under {
    my ($path, $directory) = @_;
    return $path eq $directory || index($path, "$directory/") == 0;
}

sub mounts {
    my ($pid, $work) = @_;
    for my $line (split /\n/, bytes("/proc/$pid/mountinfo")) {
        my $path = (split / /, $line)[4];
        $path =~ s/\\([0-7]{3})/chr(oct($1))/ge;
        print "mount $pid $path\n" if under($path, $work);
    }
}

sub mount_view {
    my ($suite) = @_;
    for my $line (split /\n/, bytes('/proc/self/mountinfo')) {
        my @fields = split / /, $line;
        my @paths = map { s/\\([0-7]{3})/chr(oct($1))/ger } @fields[3, 4];
        print "$line\n" if $line =~ / - nsfs / || grep { under($_, $suite) } @paths;
    }
}

sub namespaces_gone {
    my ($snapshot) = @_;
    my %identities = map { /\Aidentity (.+)\z/ ? ($1 => 1) : () } lines($snapshot);
    for my $path (glob '/proc/[0-9]*/ns') {
        for my $kind (qw(user pid ipc mnt)) {
            my $identity = readlink "$path/$kind";
            print "$path/$kind $identity\n" if defined $identity && $identities{$identity};
        }
    }
}

sub run_snapshot {
    my ($record, $launcher, $trace, $stage, $pin) = @_;
    my $owner = getppid();
    my $text = bytes($record);
    my $number = qr/(?:0|[1-9][0-9]{0,19})/;
    my ($boot, $holder, $sup, $birth, @ns) = $text =~
        /\Atest-supervision 1\nboot ([0-9a-f-]{36})\nholder ([1-9][0-9]*)\nsupervisor ([1-9][0-9]*) ($number)\npid-namespace ($number)\nuser-namespace ($number)\nipc-namespace ($number)\n\z/;
    die "$record: invalid supervision record\n" unless @ns && $holder <= 4194304 && $sup <= 4194304;
    die "$record: wrong boot\n" unless bytes('/proc/sys/kernel/random/boot_id') eq "$boot\n";
    my ($state, $parent, $actual) = proc_stat($sup);
    die "$record: supervisor identity changed\n"
        unless defined $actual && $actual eq $birth && $parent == $holder && $state !~ /[ZX]/;
    my (undef, $cli) = proc_stat($holder);
    my $ancestor = $cli;
    while (defined $ancestor && $ancestor > 1 && $ancestor != $launcher) {
        (undef, $ancestor) = proc_stat($ancestor);
    }
    die "holder's parent is not part of this harness invocation\n"
        unless defined $ancestor && $ancestor == $launcher;

    for my $kind (qw(pid user ipc)) {
        my $inode = shift @ns;
        my $link = readlink "/proc/$sup/ns/$kind";
        die "$record: $kind namespace does not match\n" unless defined $link && $link eq "$kind:[$inode]";
        my $host = readlink "/proc/self/ns/$kind";
        die "$record: supervisor uses the host $kind namespace\n" unless defined $host && $link ne $host;
        print "namespace supervisor $kind $inode\n";
    }
    my $runner = child($sup);
    my %roles = (cli => $cli, holder => $holder, supervisor => $sup, runner => $runner);
    if ($stage eq 'command') {
        my $helper = child($runner);
        my $first = child($helper);
        my $command = child($first);
        my $leaf = child($command);
        my ($local) = bytes("/proc/$first/status") =~ /^NSpid:\s+[0-9]+\s+([0-9]+)(?:[ \t]+[0-9]+)*$/m;
        die "the backend did not report its first process\n"
            unless defined $local &&
                bytes("$trace.$helper") =~ /write\([0-9]+<pipe:\[[0-9]+\]>, "first $local\\0"/;
        @roles{qw(helper first command background)} = ($helper, $first, $command, $leaf);
        my $mnt = readlink "/proc/$command/ns/mnt";
        my $host_mnt = readlink '/proc/self/ns/mnt';
        die "no private command mount namespace\n" unless defined $mnt && $mnt ne $host_mnt;
        print "namespace command mnt $mnt\n";
        (my $work = $record) =~ s{/run/supervision\z}{};
        mounts($command, $work);
    }
    my %identities;
    for my $role (sort keys %roles) {
        my ($state, undef, $start) = proc_stat($roles{$role});
        die "$role disappeared while recording a live run\n" unless defined $start && $state !~ /[ZX]/;
        print "process $role $roles{$role} $start\n";
        for my $kind (qw(user pid ipc mnt)) {
            my $path = "/proc/$roles{$role}/ns/$kind";
            my $identity = readlink $path;
            my $host = readlink "/proc/self/ns/$kind";
            next unless defined $identity && $identity ne $host;
            next if exists $identities{$identity};
            open my $namespace, '<', $path or die "$path: $!\n";
            my $pinned = readlink '/proc/self/fd/' . fileno($namespace);
            die "$path: namespace changed while recording the snapshot\n"
                unless defined $pinned && $pinned eq $identity;
            $identities{$identity} = $namespace;
        }
    }
    print "identity $_\n" for sort keys %identities;
    close STDOUT or die "close snapshot: $!\n";
    write_lines("$pin.ready");
    # Namespace numbers can be reused as soon as the last reference is
    # dropped. Keep descriptors until the harness has checked membership.
    while (getppid() == $owner && !-e "$pin.release") {
        sleep .020;
    }
}

sub snapshot_pids {
    my ($file) = @_;
    return map { /^process (\S+) ([1-9][0-9]*) ([0-9]+)$/ ? ($1 => [$2, $3]) : () } lines($file);
}

sub signal_run {
    my ($file, $role) = @_;
    my %pids = snapshot_pids($file);
    my ($pid, $start) = @{$pids{$role} // die "no live $role in $file\n"};
    # Linux x86-64: bind the signal to the process identity, even if the kernel
    # reuses the number between reading stat and sending the signal.
    my $fd = syscall(434, 0 + $pid, 0); # pidfd_open
    die "pidfd_open $role $pid: $!\n" if $fd < 0;
    open my $pidfd, '<&=', $fd or die "open pidfd: $!\n";
    my ($state, undef, $actual) = proc_stat($pid);
    die "$role $pid changed identity\n" unless defined $actual && $start eq $actual && $state !~ /[ZX]/;
    syscall(424, $fd, 9, 0, 0) == 0 or die "pidfd_send_signal $role $pid: $!\n";
    print 'killed-at-ms ', monotonic_ms(), "\n";
    close $pidfd or die "close pidfd: $!\n";
    print "killed $role $pid $start\n";
}

sub await_snapshot_end {
    my ($snapshot, $trigger) = @_;
    my ($began) = map { /^killed-at-ms ([0-9]+)$/ ? $1 : () } lines($trigger);
    die "$trigger: no kill time\n" unless defined $began;
    my %pids = snapshot_pids($snapshot);
    die "$snapshot: no supervisor\n" unless $pids{supervisor};
    while (grep { alive(@$_) } values %pids) {
        if (monotonic_ms() >= $began + 5000) {
            ended($snapshot);
            die "snapshot processes still living 5000 ms after the command was killed\n";
        }
        sleep .020;
    }
    print 'snapshot-ended-ms ', monotonic_ms() - $began, "\n";
    namespaces_gone($snapshot);
}

sub deadlines {
    my ($work, $launcher, $kind) = @_;
    my $record = "$work/run/supervision";
    my $report = "$work/run/out/report";
    my (undef, undef, $launcher_birth) = proc_stat($launcher);
    my $limit = monotonic_ms() + 85000;
    until (-s $record) {
        die "$kind: no supervision record\n" if monotonic_ms() >= $limit || !alive($launcher, $launcher_birth);
        sleep .020;
    }
    my $t0 = monotonic_ms();
    print "T0 $t0\n";
    my ($supervisor, $birth) = bytes($record) =~ /^supervisor ([1-9][0-9]*) ([0-9]+)$/m;
    die "$record: missing supervisor identity\n" unless defined $birth;
    my $soft = $kind eq 'exceeded-deadline';
    my $first_bound = $soft ? 4500 : 5500;
    my ($runner, $runner_birth);
    until (defined $runner_birth) {
        die "$kind: no live runner\n" if monotonic_ms() >= $t0 + $first_bound || !alive($supervisor, $birth);
        # A child appears just after the holder gives the supervisor permission to run.
        my $children = bytes("/proc/$supervisor/task/$supervisor/children", 1) // '';
        if ($children =~ /\A([1-9][0-9]*) \z/) {
            $runner = $1;
            (undef, undef, $runner_birth) = proc_stat($runner);
        }
        sleep .020 unless defined $runner_birth;
    }
    my ($soft_seen, $alive_at_lower);
    my $live_stream;
    while (1) {
        my $elapsed = monotonic_ms() - $t0;
        my $alive = alive($runner, $runner_birth);
        if ($soft && !defined $soft_seen) {
            # Keep the live report open: the command may copy and unlink it
            # between two polls, even when the runner met its deadline.
            if (!$live_stream && !open($live_stream, '<:raw', $report)) {
                undef $live_stream;
                die "$report: $!\n" unless $! == ENOENT;
            }
            my $live_report = '';
            if ($live_stream) {
                seek($live_stream, 0, 0) or die "$report: seek: $!\n";
                local $/;
                $live_report = <$live_stream> // '';
            }
            if ($live_report =~ /^([0-9]+) soft-deadline\n/m) {
                my $event_time = $1;
                print "soft-seen-ms $elapsed\nsoft-report-ms $event_time\n";
                die "$kind: soft deadline outside the documented bounds\n"
                    if $elapsed < 2500 || $elapsed > 4500 || $event_time < 3000 || $event_time > 3500;
                $soft_seen = $elapsed;
            } elsif ($elapsed > 4500) {
                die "$kind: no live soft-deadline at ${elapsed} ms (upper bound 4500 ms)\n";
            }
        }
        unless ($alive) {
            print "runner-ended-ms $elapsed\n";
            die "$kind: runner ended outside the documented bounds\n"
                if $soft ? (!defined $soft_seen || $elapsed >= 5500) : (!$alive_at_lower || $elapsed > 9000);
            return;
        }
        if (!$soft && !$alive_at_lower && $elapsed >= 5500) {
            $alive_at_lower = 1;
            print "runner-alive-ms $elapsed\n";
        }
        my $upper = $soft ? 5500 : 9000;
        die "$kind: runner still alive at ${elapsed} ms (upper bound $upper ms)\n" if $elapsed >= $upper;
        sleep .020;
    }
}

sub ended {
    my ($snapshot) = @_;
    my %pids = snapshot_pids($snapshot);
    die "no observed supervisor in $snapshot\n" unless $pids{supervisor};
    for my $role (sort keys %pids) {
        my ($pid, $start) = @{$pids{$role}};
        my ($state, undef, $actual) = proc_stat($pid);
        if (defined $actual && $start eq $actual && $state !~ /[ZX]/) {
            print "live $role $pid $start\n";
        }
    }
}

sub gone {
    my ($work, $snapshot) = @_;
    sysopen my $lock, $work, O_DIRECTORY | O_RDONLY or die "open $work: $!\n";
    flock $lock, LOCK_EX | LOCK_NB or die "work lock is still held: $!\n";
    ended($snapshot) if defined $snapshot;
    namespaces_gone($snapshot) if defined $snapshot;
    mounts('self', $work);
    print "file $work/run\n" if lstat "$work/run";
    close $lock or die "close $work: $!\n";
}

sub strace_string {
    my ($text) = @_;
    $text =~ s{\\([abfnrtv"\\]|[0-7]{1,3})}{
        my %escapes = (a => "\a", b => "\b", f => "\f", n => "\n", r => "\r",
            t => "\t", v => "\x0b", '"' => '"', '\\' => '\\');
        $1 =~ /^[0-7]/ ? chr(oct($1)) : $escapes{$1}
    }gex;
    return $text;
}

sub find_listing {
    my ($path, $depth) = @_;
    return () unless length $path && lstat $path;
    my @depth = $depth ? ('-maxdepth', $depth) : ();
    open my $find, '-|', 'find', $path, @depth, '-printf', '%y %m %P\n'
        or die "find $path: $!\n";
    my @found = <$find>;
    close $find or die "find failed: $path\n";
    chomp @found;
    return sort @found;
}

sub write_lines {
    my ($path, @lines) = @_;
    open my $out, '>:raw', $path or die "$path: $!\n";
    print {$out} "$_\n" for @lines;
    close $out or die "$path: $!\n";
}

sub same_listing {
    my ($name, $actual, @expected) = @_;
    return if join("\n", @$actual) eq join("\n", sort @expected);
    my %difference;
    $difference{$_}++ for @$actual;
    $difference{$_}-- for @expected;
    die "$name:\n", map { ($difference{$_} > 0 ? "+ $_\n" : "- $_\n") }
        grep { $difference{$_} } sort keys %difference;
}

sub filesystem {
    my ($phase, $record, $case, $suite, $work, $passes, $out, $status, $builder, $index, $scratch, @arguments) = @_;
    my $tag = basename($record);
    my $prefix = "$case/$tag";
    my @dirs = (['case', $case, 1], ['work', $work, 0], ['passes', $passes, 0],
                ['parent', length $passes ? dirname($passes) : '', 1], ['out', $out, 0]);
    my %listing;
    for my $dir (@dirs) {
        my ($name, $path, $depth) = @$dir;
        my @found = find_listing($path, $depth);
        $listing{$name} = \@found;
        write_lines("$record.$phase.$name", @found);
    }
    open my $mounts, '>', "$record.$phase.mounts" or die "open mounts listing: $!\n";
    {
        local *STDOUT = $mounts;
        mount_view($suite);
    }
    close $mounts or die "close mounts listing: $!\n";
    return if $phase eq 'before';
    die "$tag: mount listing changed\n"
        unless bytes("$record.before.mounts") eq bytes("$record.after.mounts");

    my %before = map { $_ => [lines("$record.before.$_")] } keys %listing;
    my %harness_names = map { ("$tag.$_", 1) } qw(command-pid processes supervision live live-report
                                                    live-files trigger timing expected-host-paths ended mounts old-processes);
    @harness_names{qw(gate.stdout gate.stderr)} = (1) x 2 if $tag =~ /^(?:crashed-environment|killed-runner|
        resolved|live-inputs|command-killed|recovered|supervisor-killed|runner-memory)$/x;
    @harness_names{qw(root.actual root.expected runner.actual runner.expected declaration.expected
                       inputs.top inputs.expected)} = (1) x 7
        if $tag eq 'live-inputs';
    if (under($builder, $case)) {
        $harness_names{basename($builder) . $_} = 1 for qw(.args .build-output);
    }
    my %new_names = %harness_names;
    for my $path ($out, $passes, $index, $scratch) {
        $new_names{basename($path)} = 1 if length $path && dirname($path) eq $case;
    }
    for my $name (qw(case parent)) {
        my %known = map { $_ => 1 } @{$before{$name}};
        for my $item (@{$listing{$name}}) {
            my ($file) = $item =~ /\A. [0-7]+ (.+)\z/;
            next if defined $file && $new_names{$file};
            die "$tag: unexpected entry in $name listing: $item\n" unless delete $known{$item};
        }
        for my $item (keys %known) {
            my ($file) = $item =~ /\A. [0-7]+ (.+)\z/;
            die "$tag: removed entry in $name listing: $item\n" unless defined $file && $new_names{$file};
        }
    }

    # Refusals before acquisition may name overlapping trees, or leave a
    # deliberately planted, foreign work directory exactly as given.
    my $untouched = (!@{$listing{out}} || @{$before{out}}) && $status != 0;
    if ($untouched) {
        same_listing("$tag work", $listing{work}, @{$before{work}});
        same_listing("$tag passes", $listing{passes}, @{$before{passes}});
        same_listing("$tag output", $listing{out}, @{$before{out}});
        return;
    }

    my %projects = map { /\A([a-z][a-z0-9-]*):[a-z][a-z0-9-]*\z/ ? ($1 => 1) : () } @arguments;
    my %labels = map { /\A([a-z][a-z0-9-]*):([a-z][a-z0-9-]*)\z/ ? ("$1.$2" => 1) : () } @arguments;
    my @work = grep { $tag ne 'command-killed' || !m{\A. [0-7]+ run(?:/|\z)} } @{$listing{work}};
    my %reports = map { m{\Af [0-7]+ requests/(.+)\.report\z} ? ($1 => 1) : () } @{$before{work}};
    for my $item (@work) {
        next if $item =~ /\Ad [0-7]+ (?:requests|package)?\z/;
        next if $item =~ m{\Af [0-7]+ requests/(.+)\.report\z} && ($projects{$1} || $labels{$1} || $reports{$1});
        die "$tag: unexpected work entry: $item\n";
    }

    my @runs = check_runs("$prefix.out");
    if (@{$listing{passes}}) {
        my $ledger = "$case/observation/pass-keys";
        my %keys = @{$before{passes}} && -e $ledger ? map { $_ => 1 } lines($ledger) : ();
        for my $run (@runs) {
            $keys{$1} = 1 if $run =~ /^pass .* ([a-f0-9]{64})\z/;
        }
        if ($tag eq 'broken-pipe-outcome') {
            # This pass was published before its verdict write hit EPIPE.
            my @unannounced = grep { m{\Af 600 entries/[a-f0-9]{2}/([a-f0-9]{64})\z} && !$keys{$1} } @{$listing{passes}};
            die "$tag: expected one published pass whose write failed\n" unless @unannounced == 1;
            $keys{substr($unannounced[0], -64)} = 1;
        }
        my %shards = map { substr($_, 0, 2) => 1 } keys %keys;
        same_listing("$tag pass index", $listing{passes}, 'd 700 ', 'd 700 entries',
            'd 700 tmp', 'f 600 format', (map { "d 700 entries/$_" } keys %shards),
            map { 'f 600 entries/' . substr($_, 0, 2) . "/$_" } keys %keys);
        die "$tag: wrong pass index format\n"
            unless bytes("$passes/format") eq "test-engine-pass-index 1\n";
        write_lines($ledger, sort keys %keys);
    } elsif (grep { /^(?:hit|pass) / } @runs) {
        die "$tag: pass or hit without a pass index\n";
    }

    my %expected_out = ('d 700 ' => 1);
    $expected_out{'f 644 sentinel'} = 1 if $tag eq 'resolved' && basename($case) eq 'host-paths';
    push @runs, 'pass corpus-systemtest:passes passes ' . ('0' x 64) if $tag eq 'broken-pipe-outcome';
    for my $run (@runs) {
        my ($class, $project, $scenario, $test) = $run =~ /\A(\S+) ([^:]+):(\S+) (.*) [a-f0-9]{64}(?: \S+)?\z/
            or die "$tag: unrecognised verdict: $run\n";
        $test =~ s/\\([ n\\])/$1 eq 'n' ? "\n" : $1/ge;
        my $run_dir = "$project/$scenario/$test";
        $expected_out{"d 700 $_"} = 1 for $project, "$project/$scenario", $run_dir;
        next if $class eq 'unavailable';
        $expected_out{"f 644 $run_dir/$_"} = 1 for qw(stdout stderr report);
        $expected_out{"f 644 $run_dir/statement"} = 1 if $class =~ /^(?:pass|hit|failure)$/ || -f "$out/$run_dir/statement";
        my %environments;
        if (-f "$out/$run_dir/report") {
            my $text = bytes("$out/$run_dir/report");
            $environments{$1} = 1 while $text =~ /^[0-9]+ operation [0-9]+ start "([a-z][a-z0-9-]*)"$/mg;
        }
        # A test can leave a declared environment unstarted. The runner
        # still reserves its pair of streams, including for the other test
        # of distribution, which uses a different set of environments.
        if ($project eq 'build-systemtest') {
            @environments{qw(moved incomplete builds)} = (1, 1, 1) if $scenario eq 'distribution';
            $environments{probe} = 1 if $scenario eq 'inspector';
        }
        for my $environment (keys %environments) {
            $expected_out{"f 644 $run_dir/environment-$environment.$_"} = 1 for qw(stdout stderr);
        }
    }
    same_listing("$tag output", $listing{out}, keys %expected_out);
}

sub read_traces {
    my ($prefix) = @_;
    my %traces;
    my ($volume, $dir, $file) = File::Spec->splitpath($prefix);
    opendir my $dh, $dir or die "$dir: $!\n";
    for my $name (readdir $dh) {
        next unless $name =~ /\A\Q$file\E\.([0-9]+)\z/;
        $traces{$1} = bytes(File::Spec->catpath($volume, $dir, $name));
    }
    closedir $dh or die "$dir: $!\n";
    return %traces;
}

sub creations {
    my ($prefix, $cli, $engine, $package, $cwd, $work, $passes, $out, $store) = @_;
    my %traces = read_traces($prefix);
    my $quoted = qr/"((?:[^"\\]|\\.)*)"/;
    my @allowed = grep { length } ($work, $passes, $out, length $passes ? dirname($passes) : '');
    my %roles;
    my %directories;
    for my $pid (keys %traces) {
        my $program = $traces{$pid};
        if ($program =~ /^execve\(\Q"$cli"\E,.+ = 0$/m) {
            # The harness's identity writer executes before the command.
            $traces{$pid} = substr($program, $+[0]);
            $roles{$pid} = 0;
            $directories{$pid} = $cwd;
        }
    }
    die "$prefix: expected one command trace\n" unless keys(%roles) == 1;
    for my $level (0 .. 2) {
        for my $pid (sort grep { $roles{$_} == $level } keys %roles) {
            my $directory = $directories{$pid};
            for my $line (split /\n/, $traces{$pid}) {
                if ($level < 2 && $line =~ /^(?:(?:clone3?|vfork|fork)\(|<\.\.\. (?:clone3?|vfork|fork) resumed>).* = ([1-9][0-9]*)$/) {
                    my $child = $1;
                    my $text = $traces{$child} // die "$prefix: no trace of $child\n";
                    next if $text =~ /^execve\(/m;
                    $roles{$child} = $level + 1;
                    $directories{$child} = $directory;
                }
                if ($line =~ /^chdir\($quoted\) += 0$/) {
                    my $path = strace_string($1);
                    $directory = $path =~ m{\A/} ? $path : "$directory/$path";
                } elsif ($line =~ /^fchdir\([0-9]+<([^>]+)>\) += 0$/) {
                    $directory = $1;
                }
                next unless $line =~ /^(openat2?|mkdir(?:at)?|symlink(?:at)?|link(?:at)?|mknod(?:at)?|rename(?:at2?)?)\(/
                    && $line =~ / += (?:0|[1-9][0-9]*(?:<[^>]+>)?)$/;
                my ($call) = $line =~ /^([a-z0-9]+)\(/;
                next if $call =~ /^openat/ && $line !~ /\bO_CREAT\b/;
                my @names;
                while ($line =~ /$quoted/g) { push @names, [$1, $-[0]]; }
                die "$prefix: cannot read creation path: $line\n" unless @names;
                my ($name, $start) = @{$names[-1]};
                my $path = strace_string($name);
                my $preceding = substr($line, 0, $start);
                my ($fd_directory) = $preceding =~ /(?:[0-9]+|AT_FDCWD)<([^>]+)>, \z/;
                $path = ($fd_directory // $directory) . "/$path" unless $path =~ m{\A/};
                my ($returned) = $line =~ / = [0-9]+<([^>]+)>\z/;
                for my $candidate ($returned // $path) {
                    my @parts;
                    for my $part (split '/', $candidate) {
                        next if $part eq '' || $part eq '.';
                        if ($part eq '..') { pop @parts; } else { push @parts, $part; }
                    }
                    my $absolute = '/' . join '/', @parts;
                    # The CAS publishes result blobs in the command process.
                    # Its documented objects and temporary stream names are
                    # the only allowed creations outside the test directories.
                    my $cas_publication = $level == 0 && length $store && (
                        ($call eq 'openat' && $line =~ /\bO_EXCL\b/ && $absolute =~ m{\A\Q$store\E/tmp/[^/]+\z}) ||
                        ($call eq 'mkdir' && $absolute =~ m{\A\Q$store\E/objects/blob/[0-9a-f]{2}\z}) ||
                        ($call eq 'linkat' && $absolute =~ m{\A\Q$store\E/objects/blob/([0-9a-f]{2})/b3:\1[0-9a-f]{62}\z})
                    );
                    die "$prefix: creation outside request directories: $absolute ($line)\n"
                        unless $cas_publication || grep { under($absolute, $_) } @allowed;
                    print "$pid $call $absolute\n";
                }
            }
        }
    }
}

sub trace {
    my ($prefix, $cli, $engine, $package, $work, @forbidden) = @_;
    my %traces = read_traces($prefix);
    my $quoted = qr/"((?:[^"\\]|\\.)*)"/;
    my $exec = qr/^execve\($quoted,/m;
    my @roots = grep {
        grep { strace_string($_) eq $cli } $traces{$_} =~ /$exec/g;
    } keys %traces;
    die "$prefix: expected one command trace, got @roots\n" unless @roots == 1;

    my $parent = $roots[0];
    for my $line (split /\n/, $traces{$parent}) {
        if ($line =~ /^(?:(?:clone3?|vfork|fork)\(|<\.\.\. (?:clone3?|vfork|fork) resumed>).* = ([1-9][0-9]*)$/) {
            my $pid = $1;
            my $child = $traces{$pid} // die "$prefix: no trace of command child $pid\n";
            my ($exec_path) = $child =~ /$exec/;
            $exec_path = strace_string($exec_path) if defined $exec_path;
            my $role = !defined $exec_path ? 'holder' : $exec_path eq $engine ? 'build'
                : $exec_path eq $package ? 'package' : "other:$exec_path";
            print "child $role\n";
        }
        if ($line =~ /^(?:open|openat|openat2|creat)\(/ && $line =~ /$quoted/) {
            my ($name, $start) = (strace_string($1), $-[0]);
            my ($directory) = substr($line, 0, $start) =~ /<([^>]+)>/;
            my $path = $name =~ m{\A/} ? $name : "$directory/$name" if $name =~ m{\A/} || defined $directory;
            for my $candidate (grep { defined } $path, ($line =~ / = [0-9]+<([^>]+)>/)) {
                for my $prohibited (@forbidden) {
                    die "$prefix: command opened $candidate: $line\n" if under($candidate, $prohibited);
                }
            }
        }
        if ($line =~ /^mkdir(?:at)?\(/ &&
            ($line =~ /\Q"$work\/run"\E/ || $line =~ /\Q<$work>\E, "run"/)) {
            print "made run directory\n";
        }
    }
    for my $pid (sort { $a <=> $b } keys %traces) {
        my @started = $traces{$pid} =~ /^execve\("\.\.\/in\/runner\/[^"]+",.* = 0$/mg;
        print "exec runner\n" for @started;
    }
}

sub host_bound {
    my ($base, $bound, @paths) = @_;
    my $remaining = $bound - length("test-host-paths 1\n");
    $remaining -= length($_) + 1 for @paths;
    my @parents = ($base);
    for (1 .. 18) {
        push @parents, $parents[-1] . '/' . ('d' x 100);
        mkdir $parents[-1] or die "$parents[-1]: $!\n";
    }
    # Include the separating slash and NUL in each contribution. The
    # possible lengths at adjacent depths overlap, so every length from
    # the shortest to the longest fits. Leave a representable remainder.
    my $min = length($parents[0]) + 22;
    my $max = length($parents[-1]) + 252;
    my $number = 0;
    while ($remaining) {
        my $length = $remaining;
        if ($remaining > $max) {
            $length = $remaining - $min;
            $length = $max if $length > $max;
        }
        my ($parent) = grep {
            my $suffix = $length - length($_) - 2;
            $suffix >= 20 && $suffix <= 250
        } @parents;
        die "cannot fill precisely $bound bytes of host paths\n" unless defined $parent;
        my $suffix = $length - length($parent) - 2;
        my $name = sprintf('%020d', $number++) . 'x' x ($suffix - 20);
        my $path = "$parent/$name";
        open my $out, '>:raw', $path or die "$path: $!\n";
        close $out or die "$path: $!\n";
        print "hidden-path $path\n";
        $remaining -= length($path) + 1;
    }
}

my ($mode, @args) = @ARGV;
if ($mode eq 'runs') { print "$_\n" for check_runs(@args) }
elsif ($mode eq 'report') { report(@args) }
elsif ($mode eq 'evaluation-engines') { evaluation_engines(@args) }
elsif ($mode eq 'streams') { streams(@args) }
elsif ($mode eq 'scenario-fault') { scenario_fault(@args) }
elsif ($mode eq 'assertion') { assertion(@args) }
elsif ($mode eq 'bundle') { bundle(@args) }
elsif ($mode eq 'reap') { reap_request(@args) }
elsif ($mode eq 'exec-request') {
    my $identity = shift @args;
    my (undef, undef, $birth) = proc_stat($$);
    open my $out, '>', "$identity.pending" or die "$identity.pending: $!\n";
    print {$out} "$$ $birth\n";
    close $out or die "$identity.pending: $!\n";
    rename "$identity.pending", $identity or die "$identity: $!\n";
    exec @args or die "exec $args[0]: $!\n";
}
elsif ($mode eq 'snapshot') { run_snapshot(@args) }
elsif ($mode eq 'signal') { signal_run(@args) }
elsif ($mode eq 'ended') { ended(@args) }
elsif ($mode eq 'await-ended') { await_snapshot_end(@args) }
elsif ($mode eq 'mounts') { mount_view(@args) }
elsif ($mode eq 'deadlines') { deadlines(@args) }
elsif ($mode eq 'filesystem') { filesystem(@args) }
elsif ($mode eq 'gone') { gone(@args) }
elsif ($mode eq 'trace') { trace(@args) }
elsif ($mode eq 'creations') { creations(@args) }
elsif ($mode eq 'host-bound') { host_bound(@args) }
else { die "unknown observer operation\n" }
