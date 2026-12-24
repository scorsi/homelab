#!/usr/bin/env perl
use strict;
use warnings;

# The tables in reuse.md determine the sites. The trace supplies syscall
# spellings and ordinals, and shows when an operation is omitted or differs.
my ($mode, $case, $trace, $root, $target, $when, $expected_step) = @ARGV;
my $key = '1' x 64;
my $index = "$root/passes";
my $tmp = "$index/tmp";
my $entries = "$index/entries";
my $shard = "$entries/11";
my $entry = "$shard/$key";
my %phase = (create => 'opening', open => 'opening', publish => 'publication',
             replace => 'publication', lookup => 'lookup', oversized => 'lookup');
my $phase = $phase{$case} // die "unknown trace case: $case\n";

sub paths {
    my ($call, $args) = @_;
    if ($call =~ /\A(?:p?(?:read|write)(?:v[2]?|64)?|fstat|fsync|fdatasync|close)\z/) {
        return $args =~ m{\A\d+<(/[^<>]+)>} ? ($1) : ();
    }
    my @paths;
    # -yy annotates directory FDs (including AT_FDCWD). A relative name
    # immediately after such an FD belongs to that directory, not the cwd.
    while ($args =~ m{(?:\d+|AT_FDCWD)<(/[^<>]+)>(?:,\s*"([^"]*)")?|"(/[^"]+)"}g) {
        my ($base, $relative, $absolute) = ($1, $2, $3);
        push @paths, defined($absolute) ? $absolute
            : !defined($relative) || $relative eq '' ? $base
            : $relative =~ m{\A/} ? $relative : "$base/$relative";
    }
    return @paths;
}

sub classify {
    my ($call, @paths) = @_;
    my @ours = grep { $_ eq $root || index($_, "$root/") == 0 } @paths;
    my ($first, $last) = ($ours[0] // '', $ours[-1] // '');
    my $opening = $call =~ /\A(?:open|openat|openat2)\z/;
    my $mkdir = $call =~ /\Amkdir(?:at)?\z/;
    my $rename = $call =~ /\Arename(?:at2?)?\z/;
    my $read = $call =~ /\A(?:read|pread64|readv|preadv2?)\z/;
    if ($case eq 'create' || $case eq 'open') {
        if ($case eq 'create') {
            # Also recognize a differently named sibling as an observed N site, so its
            # mismatch is reported and the real call can still be interrupted.
            if ($first =~ m{\A\Q$root\E/[^/]*init[^/]*(/.*)?\z}) {
                my $child = $1 // '';
                return ('N5', $index) if $rename && $last eq $index;
                return ('N1', $index) if $mkdir && $child eq '';
                return ('N2', $index) if $child eq '/format';
                return ('N3', $index) if $mkdir && ($child eq '/entries' || $child eq '/tmp');
                return ('N4', $index) if $child eq '' && ($opening || $call =~ /\A(?:fsync|close)\z/);
            }
            return ('N6', $index) if $first eq $root && ($opening || $call =~ /\A(?:fsync|close)\z/);
        }
        return ('O1', $first) if $first eq $index && $call =~ /\A(?:newfstatat|lstat|statx)\z/;
        return ('O3', $first) if $first eq "$index/format";
        return ('O4', $first) if $mkdir && ($first eq "$index/entries" || $first eq "$index/tmp");
        return ('index-root', $index) if $first eq $index && ($opening || $call =~ /\A(?:fsync|close)\z/);
    } elsif ($case eq 'publish' || $case eq 'replace') {
        return ('W2', $first) if $opening && ($first eq $index || $first eq $tmp || $first eq $entries);
        return ('W3', $first) if $opening && index($first, "$tmp/") == 0;
        return ('W4', $first) if index($first, "$tmp/") == 0 && $call =~ /\A(?:p?write(?:v|64)?|fsync|close)\z/;
        return ('W5', $first) if $first eq $shard && ($mkdir || $opening);
        return ('W6', $last) if $rename && $last eq $entry;
        return ('W7', $first) if $first eq $shard && $call eq 'fsync';
        return ('W8', $first) if $first eq $entries && $call eq 'fsync';
        return ('W9', $first) if $call eq 'close' &&
            ($first eq $index || $first eq $tmp || $first eq $entries || $first eq $shard);
    } else {
        return ('L1', $first) if $opening && ($first eq $index || $first eq $entry);
        return ('L2', $first) if $first eq $entry && ($read || $call =~ /\A(?:fstat|newfstatat|close)\z/);
        return ('L2', $first) if $first eq $index && $call eq 'close';
    }
    return ('-', $first);
}

open my $in, '<', $trace or die "$trace: $!\n";
my (%ordinal, @sites, $pid, $end, $killed, $opening_step, $mask_calls, $publication_opened);
while (<$in>) {
    chomp;
    $killed = 1 if defined($pid) && /^\Q$pid\E\s+\+\+\+ killed by SIGKILL \+\+\+$/;
    next unless /\A(\d+)\s+([a-z0-9_]+)\((.*)\)\s+=\s+(.*)\z/;
    my ($caller, $call, $args, $answer) = ($1, $2, $3, $4);
    my $n = ++$ordinal{$caller}{$call};
    if ($call eq 'write' && $args =~ /\A1(?:<.*>)?, "begin \Q$phase\E\\n", \d+\z/) {
        die "multiple $phase markers in $trace\n" if defined $pid;
        $pid = $caller;
        next;
    }
    next unless defined $pid && !$end;
    die "$phase made syscalls in more than one process in $trace\n" if $caller ne $pid;
    if ($call eq 'write' && $args =~ /\A1(?:<.*>)?, "end \Q$phase\E\\n", \d+\z/) {
        $end = 1;
        next;
    }
    my @paths = paths($call, $args);
    my ($step, $path) = classify($call, @paths);
    # In O3 opening and closing PASSES surrounds the format read. O5 is the
    # later root open/fsync/close after the two mkdirs.
    $opening_step = 'O5' if $step eq 'O4';
    $step = $opening_step // 'O3' if $step eq 'index-root';
    $publication_opened = 1 if $step eq 'W2';
    if ($call eq 'umask') {
        if ($phase eq 'opening') {
            $step = ++$mask_calls == 1 ? 'O1' : 'O4';
        } elsif ($phase eq 'publication' && $publication_opened) {
            $step = ++$mask_calls == 1 ? 'W3' : 'W5';
        } elsif ($phase eq 'lookup') {
            $step = 'unexpected-mask';
        }
    }
    my $spelling = $call eq 'newfstatat' && $args =~ /\bAT_EMPTY_PATH\b/ ? 'fstat' : $call;
    push @sites, {
        call => $call, n => $n, step => $step, path => $path,
        answer => $answer, args => $args, spelling => $spelling, paths => \@paths,
        position => scalar @sites,
    };
}
close $in or die "$trace: $!\n";
die "$phase missing or empty in $trace\n" unless defined $pid && @sites;

sub step_calls {
    return join(' ', map { "$_->{step}/$_->{spelling}" } @_);
}

sub from_directory {
    my ($site, $directory, $name) = @_;
    return $site->{args} =~ /\A\d+<\Q$directory\E>, "\Q$name\E",/;
}

sub opens_at_without_links {
    my ($site, $directory, $name) = @_;
    return from_directory($site, $directory, $name) &&
        $site->{args} =~ /\bRESOLVE_NO_SYMLINKS\b/ &&
        $site->{args} =~ /\bRESOLVE_NO_XDEV\b/;
}

sub read_sites {
    return grep { $_->{call} =~ /\A(?:read|pread64|readv|preadv2?)\z/ } @_;
}

sub bounded_read {
    my ($reads, $limit) = @_;
    my $bytes = 0;
    die "no matching read in $trace\n" unless @$reads;
    for my $site (@$reads) {
        my $requested = $site->{call} =~ /\A(?:read|pread64)\z/
            && $site->{args} =~ /,\s*(\d+)(?:,\s*\d+)?\z/ ? $1
            : die "cannot account for the entry read in $trace: $site->{call}($site->{args})\n";
        print STDERR "$site->{step} $site->{call}: requested $requested, returned $site->{answer}; limit $limit\n";
        die "$site->{step} asked for $requested after $bytes bytes (limit $limit)\n"
            if $requested > $limit - $bytes;
        $bytes += $1 if $site->{answer} =~ /\A(\d+)/;
    }
}

my @mapped = grep { $_->{step} ne '-' } @sites;
my @masks = grep { $_->{call} eq 'umask' } @mapped;

sub changes_mask {
    my ($site, $new, $previous) = @_;
    return defined($site) && $site->{call} eq 'umask' &&
        $site->{args} eq $new && $site->{answer} eq $previous;
}

sub check_mask_after_error {
    my ($failed) = @_;
    return unless $failed->{step} =~ /\A(?:N[1-6]|O[34]|W[345])\z/;
    my $next = $sites[$failed->{position} + 1];
    my $observed = defined($next) ? "$next->{call}($next->{args})" : 'no call';
    die "$failed->{step}/$failed->{call}: expected umask(027) immediately after EIO, observed $observed in $trace\n"
        unless @masks == 2 && changes_mask($masks[0], '077', '027') &&
            $masks[0]{position} < $failed->{position} &&
            changes_mask($next, '027', '077') && $next == $masks[1];
}

if ($mode eq 'baseline') {
    die "$phase did not return in $trace\n" unless $end;
    print join("\t", @{$_}{qw(call n step path)}), "\n" for grep { $_->{call} ne 'umask' } @mapped;
    my @problems;
    my @o3 = qw(O3/openat O3/openat2 O3/fstat O3/read O3/close O3/close);
    my @expected = $case eq 'create' ?
        qw(O1/newfstatat O1/umask N1/mkdir N1/mkdir N2/openat N2/write N2/fsync N2/close
           N3/mkdir N3/mkdir N4/openat N4/fsync N4/close N5/rename N6/openat N6/fsync N6/close)
      : $case eq 'open' ?
        (qw(O1/newfstatat O1/umask), @o3, qw(O4/mkdir O4/mkdir O4/umask O5/openat O5/fsync O5/close))
      : $case eq 'lookup' ?
        qw(L1/openat L1/openat2 L2/fstat L2/read L2/close L2/close)
      : qw(W2/openat W2/openat2 W2/openat2 W3/umask W3/openat W3/openat W4/write W4/fsync W4/close
           W5/mkdirat W5/openat2 W5/umask W6/renameat2 W7/fsync);
    # O2 does not state whether successful creation returns directly or
    # continues with opening the newly created index at O3.
    push @expected, @o3, qw(O4/mkdir O4/mkdir)
        if $case eq 'create' && grep { $_->{step} eq 'O3' } @mapped;
    push @expected, 'O4/umask' if $case eq 'create';
    push @expected, 'W8/fsync' if $case eq 'publish';
    push @expected, ('W9/close') x 4 if $case eq 'publish' || $case eq 'replace';
    my $observed = step_calls(@mapped);
    print STDERR "$case observed: $observed\n";
    # A bounded read may need another syscall after a partial read or for EOF.
    my $normalized = $observed;
    $normalized =~ s/((O3|L2)\/read)(?: \2\/read)+/$1/g;
    push @problems, 'expected: ' . join(' ', @expected) if $normalized ne join(' ', @expected);
    if ($phase ne 'lookup') {
        push @problems, 'expected umask(077) to save 027 and umask(027) to restore it'
            unless @masks == 2 && changes_mask($masks[0], '077', '027') &&
                changes_mask($masks[1], '027', '077');
    }
    if ($case eq 'lookup') {
        push @problems, 'L1 did not open the entry without blocking and without following links'
            unless grep { $_->{step} eq 'L1' && $_->{call} eq 'openat2' &&
                opens_at_without_links($_, $index, "entries/11/$key") &&
                $_->{args} =~ /\bO_NONBLOCK\b/ } @mapped;
        my @closed = sort map { $_->{path} } grep { $_->{step} eq 'L2' && $_->{call} eq 'close' } @mapped;
        push @problems, 'L2 did not close the entry and PASSES' unless "@closed" eq "$index $entry";
        push @problems, 'lookup attempted to write to the index' if grep {
            $_->{call} =~ /\A(?:mkdir|rename|unlink|write|truncate)/ && index($_->{path}, $index) == 0
        } @sites;
    }
    if ($case eq 'create') {
        my @attempts = grep { $_->{step} eq 'N1' } @mapped;
        push @problems, 'N1 did not try the occupied .init.0 and then create .init.1'
            unless @attempts == 2 && $attempts[0]{args} =~ /\Q$index.init.0\E/ &&
                $attempts[0]{answer} =~ /\bEEXIST\b/ && $attempts[1]{args} =~ /\Q$index.init.1\E/ &&
                $attempts[1]{answer} eq '0';
    }
    if ($case eq 'open' || ($case eq 'create' && grep { $_->{step} eq 'O3' } @mapped)) {
        my @reads = grep { $_->{step} eq 'O3' && $_->{call} =~ /\A(?:read|pread64)\z/ } @mapped;
        eval { bounded_read(\@reads, 26) };
        push @problems, $@ if $@;
    }
    if ($case eq 'publish' || $case eq 'replace') {
        my @opened = grep { $_->{step} eq 'W2' } @mapped;
        push @problems, 'W2 did not open tmp and entries in order from PASSES without following links'
            unless @opened == 3 && $opened[0]{path} eq $index &&
                opens_at_without_links($opened[1], $index, 'tmp') &&
                opens_at_without_links($opened[2], $index, 'entries');
        my @attempts = grep { $_->{step} eq 'W3' && $_->{call} ne 'umask' } @mapped;
        push @problems, 'W3 did not try the occupied KEY.0 and then exclusively create KEY.1 in tmp'
            unless @attempts == 2 && from_directory($attempts[0], $tmp, "$key.0") &&
                $attempts[0]{answer} =~ /\bEEXIST\b/ &&
                from_directory($attempts[1], $tmp, "$key.1") &&
                $attempts[1]{args} =~ /\bO_EXCL\b/ && $attempts[1]{answer} =~ /\A\d+/;
        my @made = grep { $_->{step} eq 'W5' && $_->{call} ne 'umask' } @mapped;
        my $mkdir_outcome = $case eq 'publish' ? qr/\A0\z/ : qr/\bEEXIST\b/;
        push @problems, 'W5 did not make and open HH from entries without following links'
            unless @made == 2 && from_directory($made[0], $entries, '11') &&
                $made[0]{answer} =~ $mkdir_outcome &&
                opens_at_without_links($made[1], $entries, '11');
        my ($rename) = grep { $_->{step} eq 'W6' } @mapped;
        push @problems, 'W6 did not rename KEY.1 from tmp to KEY in HH'
            unless defined $rename && $rename->{args} =~
                /\A\d+<\Q$tmp\E>, "\Q$key.1\E", \d+<\Q$shard\E>, "\Q$key\E", 0\z/;
        my @closed = sort map { $_->{path} } grep { $_->{step} eq 'W9' } @mapped;
        push @problems, 'W9 did not close all four directories'
            unless "@closed" eq "$index $entries $shard $tmp";
    }
    my @extra = grep { $_->{step} eq '-' && grep { index($_, $index) == 0 } @{$_->{paths}} } @sites;
    push @problems, map { "unmapped index call: $_->{call}($_->{args}) = $_->{answer}" } @extra;
    die join("\n", @problems), "\n" if @problems;
} elsif ($mode eq 'bounded') {
    die "oversized lookup did not return in $trace\n" unless $end;
    # 74 fixed bytes, 46 per file, the four name lengths, and one extra byte.
    my @reads = read_sites(grep { $_->{step} eq 'L2' } @sites);
    my $limit = 74 + 4 * 46 + length('resultstatementstderrstdout') + 1;
    die "lookup mapped the oversized entry instead of bounding its reads\n"
        if grep { $_->{call} eq 'mmap' && $_->{path} eq $entry } @sites;
    bounded_read(\@reads, $limit);
} elsif ($mode eq 'cleanup-ordinal' || $mode eq 'cleanup-interrupted') {
    my @injected = grep { $_->{answer} =~ /\(INJECTED\)/ } @sites;
    my ($sync, $interrupted) = @injected;
    die "W4 did not receive the selected EIO in $trace\n"
        unless $end && defined($sync) && $sync->{step} eq 'W4' && $sync->{call} eq 'fsync' &&
            $sync->{n} == $when && $sync->{path} eq "$tmp/$key.1" &&
            $sync->{answer} =~ /\A-1 EIO\b/;
    my @cleanup = grep { $_->{call} eq 'unlinkat' && $_->{path} eq $sync->{path} } @sites;
    if ($mode eq 'cleanup-ordinal') {
        die "could not find the removal after W4 failed in $trace\n"
            unless @injected == 1 && @cleanup == 1 && $cleanup[0]{answer} eq '0';
        print "$cleanup[0]{n}\n";
    } else {
        die "EINTR did not interrupt the removal after W4 failed in $trace\n"
            unless @injected == 2 && @cleanup && $cleanup[0] == $interrupted &&
                $interrupted->{n} == $target && $interrupted->{answer} =~ /\A-1 EINTR\b/;
        check_mask_after_error($sync);
    }
} elsif ($mode eq 'error' || $mode eq 'signal') {
    my @target = grep { $_->{call} eq $target && $_->{n} == $when && $_->{step} eq $expected_step } @mapped;
    die "selected $expected_step $target/$when did not run in $trace\n" unless @target == 1;
    if ($mode eq 'error') {
        my @injected = grep { $_->{answer} =~ /\(INJECTED\)/ } @sites;
        die "expected one injected EIO at $target/$when in $trace\n"
            unless $end && @injected == 1 && $injected[0] == $target[0] &&
                $target[0]{answer} =~ /\A-1 EIO\b/;
        check_mask_after_error($target[0]);
    } else {
        die "SIGKILL did not stop $phase at $target/$when in $trace\n"
            unless $killed && !$end && $sites[-1] == $target[0] && $target[0]{answer} =~ /\A\?(?:\s|\z)/;
    }
    my $committed = grep { $_->{step} =~ /\A(?:N5|W6)\z/ && $_->{answer} eq '0' } @mapped;
    my $staged = grep { $_->{answer} =~ /\A\d/ &&
        ($_->{step} eq 'N1' || ($_->{step} eq 'W3' && $_->{call} eq 'openat')) } @mapped;
    print $committed ? "committed\n" : "uncommitted\n";
    print $mode eq 'signal' && $staged && !$committed ? "abandoned\n" : "clean\n";
    print "$target[0]{path}\n";
} else {
    die "usage: trace-sites.pl baseline|bounded|error|signal|cleanup-ordinal|cleanup-interrupted CASE TRACE ROOT [CALL ORDINAL STEP]\n";
}
