#!/usr/bin/env perl
use strict;
use warnings;
use Errno qw(ENOENT ESRCH);
use Fcntl qw(:flock O_DIRECTORY O_RDONLY);
use File::Spec;
use JSON::PP qw(decode_json);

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
            print "$line\n";
            next;
        }
        die "$path: non-run line after a run: $line\n" if $in_runs;
        die "$path: unexpected stdout: $line\n"
            unless $line =~ /\A(?:(?:rejected|skipped) $name:$name(?: .*)?|package $name:$name node,\d+,b3:$key|candidate node,\d+,b3:$key)\z/;
    }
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
            # then decode the three individual strings of this fixture's argv.
            my ($shell, $flag, $script) = decode_json($arguments) =~ /\A\[($string) ($string) ($string)\]\z/;
            die "$path: expected a shell command: $line\n"
                unless defined $script && decode_json($shell) eq '/bin/sh' && decode_json($flag) eq '-c';
            ($engine) = decode_json($script) =~ m{\Aexec "\$PWD/(installed|built)/hlab-build" evaluate(?: |\z)};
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

sub proc_stat {
    my ($pid) = @_;
    my $text = bytes("/proc/$pid/stat", 1) // return;
    my ($rest) = $text =~ /\A[0-9]+ \(.*\) (.*)\n\z/s
        or die "/proc/$pid/stat: invalid format\n";
    return (split / /, $rest)[0, 1, 19]; # state, PPid, start time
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

sub run_snapshot {
    my ($record, $launcher, $trace, $stage) = @_;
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
    for my $role (sort keys %roles) {
        my ($state, undef, $start) = proc_stat($roles{$role});
        die "$role disappeared while recording a live run\n" unless defined $start && $state !~ /[ZX]/;
        print "process $role $roles{$role} $start\n";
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
    close $pidfd or die "close pidfd: $!\n";
    print "killed $role $pid $start\n";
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

sub trace {
    my ($prefix, $cli, $engine, $package, $work, @forbidden) = @_;
    my %traces;
    my ($volume, $dir, $file) = File::Spec->splitpath($prefix);
    opendir my $dh, $dir or die "$dir: $!\n";
    for my $name (readdir $dh) {
        next unless $name =~ /\A\Q$file\E\.([0-9]+)\z/;
        $traces{$1} = bytes(File::Spec->catpath($volume, $dir, $name));
    }
    closedir $dh or die "$dir: $!\n";
    my $quoted = qr/"((?:[^"\\]|\\.)*)"/;
    my $exec = qr/^execve\($quoted,/m;
    my @roots = grep {
        my ($program) = $traces{$_} =~ /$exec/;
        defined $program && strace_string($program) eq $cli;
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
if ($mode eq 'runs') { check_runs(@args) }
elsif ($mode eq 'report') { report(@args) }
elsif ($mode eq 'evaluation-engines') { evaluation_engines(@args) }
elsif ($mode eq 'snapshot') { run_snapshot(@args) }
elsif ($mode eq 'signal') { signal_run(@args) }
elsif ($mode eq 'ended') { ended(@args) }
elsif ($mode eq 'gone') { gone(@args) }
elsif ($mode eq 'trace') { trace(@args) }
elsif ($mode eq 'host-bound') { host_bound(@args) }
else { die "unknown observer operation\n" }
