#!/usr/bin/env perl
use strict;
use warnings;

# The tables in reuse.md determine the sites. The trace supplies syscall
# spellings and ordinals, and shows when an operation is omitted or differs.
my ($mode, $case, $trace, $root, $target, $when, $expected_step) = @ARGV;
my $key = '1' x 64;
my $index = "$root/passes";
my $entry = "$index/entries/11/$key";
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
        return ('W5', $last) if $rename && $last eq $entry;
        return ('W4', $first) if $mkdir && $first eq "$index/entries/11";
        return ('W2', $first) if $opening && index($first, "$index/tmp/") == 0;
        return ('W3', $first) if index($first, "$index/tmp/") == 0 && $call =~ /\A(?:p?write(?:v|64)?|fsync|close)\z/;
        return ('W6', $first) if $first eq "$index/entries/11" && ($opening || $call =~ /\A(?:fsync|close)\z/);
        return ('W7', $first) if $first eq "$index/entries" && ($opening || $call =~ /\A(?:fsync|close)\z/);
    } else {
        return ('L2', $first) if $first eq $entry && ($read || $call eq 'close');
        return ('L1', $first) if $first eq $index || $first eq "$index/entries" ||
            $first eq "$index/entries/11" || $first eq $entry;
    }
    return ('-', $first);
}

open my $in, '<', $trace or die "$trace: $!\n";
my (%ordinal, @sites, $pid, $end, $killed, $opening_step);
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
    my $spelling = $call eq 'newfstatat' && $args =~ /\bAT_EMPTY_PATH\b/ ? 'fstat' : $call;
    push @sites, {
        call => $call, n => $n, step => $step, path => $path,
        answer => $answer, args => $args, spelling => $spelling, paths => \@paths,
    };
}
close $in or die "$trace: $!\n";
die "$phase missing or empty in $trace\n" unless defined $pid && @sites;

sub step_calls {
    return join(' ', map { "$_->{step}/$_->{spelling}" } @_);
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
if ($mode eq 'baseline') {
    die "$phase did not return in $trace\n" unless $end;
    print join("\t", @{$_}{qw(call n step path)}), "\n" for @mapped;
    my @problems;
    my @o3 = qw(O3/openat O3/openat2 O3/fstat O3/read O3/close O3/close);
    my @expected = $case eq 'create' ?
        qw(O1/newfstatat N1/mkdir N1/mkdir N2/openat N2/write N2/fsync N2/close
           N3/mkdir N3/mkdir N4/openat N4/fsync N4/close N5/rename N6/openat N6/fsync N6/close)
      : $case eq 'open' ?
        ('O1/newfstatat', @o3, qw(O4/mkdir O4/mkdir O5/openat O5/fsync O5/close))
      : qw(W2/openat W2/openat W3/write W3/fsync W3/close W4/mkdir W5/rename W6/openat W6/fsync W6/close);
    # O2 does not state whether successful creation returns directly or
    # continues with opening the newly created index at O3.
    push @expected, @o3, qw(O4/mkdir O4/mkdir)
        if $case eq 'create' && grep { $_->{step} eq 'O3' } @mapped;
    push @expected, qw(W7/openat W7/fsync W7/close) if $case eq 'publish';
    my $observed = step_calls(@mapped);
    print STDERR "$case observed: $observed\n";
    if ($case eq 'lookup') {
        push @problems, 'L1 did not open the entry without blocking and without following links'
            unless grep { $_->{step} eq 'L1' && $_->{path} eq $entry &&
                $_->{call} =~ /\Aopen(?:at2?)?\z/ && $_->{args} =~ /\bO_NONBLOCK\b/ &&
                $_->{args} =~ /\b(?:O_NOFOLLOW|RESOLVE_NO_SYMLINKS)\b/ } @mapped;
        push @problems, 'lookup attempted to write to the index' if grep {
            $_->{call} =~ /\A(?:mkdir|rename|unlink|write|truncate)/ && index($_->{path}, $index) == 0
        } @sites;
    } else {
        # A regular 25-byte format may be read once, or with another read for EOF.
        my $normalized = $observed;
        $normalized =~ s/(O3\/read)(?: O3\/read)+/$1/g;
        push @problems, 'expected: ' . join(' ', @expected) if $normalized ne join(' ', @expected);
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
        my @attempts = grep { $_->{step} eq 'W2' } @mapped;
        push @problems, 'W2 did not try the occupied KEY.0 and then exclusively create KEY.1'
            unless @attempts == 2 && $attempts[0]{path} eq "$index/tmp/$key.0" &&
                $attempts[0]{answer} =~ /\bEEXIST\b/ && $attempts[1]{path} eq "$index/tmp/$key.1" &&
                $attempts[1]{args} =~ /\bO_EXCL\b/ && $attempts[1]{answer} =~ /\A\d+/;
    }
    my @extra = grep { $_->{step} eq '-' && grep { index($_, $index) == 0 } @{$_->{paths}} } @sites;
    push @problems, map { "unmapped index call: $_->{call}($_->{args}) = $_->{answer}" } @extra;
    die join("\n", @problems), "\n" if @problems;
} elsif ($mode eq 'bounded') {
    die "oversized lookup did not return in $trace\n" unless $end;
    # 74 fixed bytes, 46 per file, the four name lengths, and one extra byte.
    my @reads = grep { $_->{step} eq 'L2' && $_->{call} ne 'close' } @sites;
    my $limit = 74 + 4 * 46 + length('resultstatementstderrstdout') + 1;
    die "lookup mapped the oversized entry instead of bounding its reads\n"
        if grep { $_->{call} eq 'mmap' && $_->{path} eq $entry } @sites;
    if (@reads) {
        bounded_read(\@reads, $limit);
    } else {
        die "neither a bounded read nor a reported oversized entry size in $trace\n"
            unless grep { $_->{step} eq 'L1' && $_->{path} eq $entry &&
                $_->{call} =~ /stat/ && $_->{args} =~ /\b(?:st_size|stx_size)=67108864\b/ } @sites;
        print STDERR "L1 found the oversized entry without reading it (limit $limit)\n";
    }
} elsif ($mode eq 'error' || $mode eq 'signal') {
    my @target = grep { $_->{call} eq $target && $_->{n} == $when && $_->{step} eq $expected_step } @mapped;
    die "selected $expected_step $target/$when did not run in $trace\n" unless @target == 1;
    if ($mode eq 'error') {
        my @injected = grep { $_->{answer} =~ /\(INJECTED\)/ } @sites;
        die "expected one injected EIO at $target/$when in $trace\n"
            unless $end && @injected == 1 && $injected[0] == $target[0] &&
                $target[0]{answer} =~ /\A-1 EIO\b/;
    } else {
        die "SIGKILL did not stop $phase at $target/$when in $trace\n"
            unless $killed && !$end && $sites[-1] == $target[0] && $target[0]{answer} =~ /\A\?(?:\s|\z)/;
    }
    my $committed = grep { $_->{step} =~ /\A[NW]5\z/ && $_->{answer} eq '0' } @mapped;
    my $staged = grep { $_->{step} =~ /\A(?:N1|W2)\z/ && $_->{answer} =~ /\A\d/ } @mapped;
    print $committed ? "committed\n" : "uncommitted\n";
    print $mode eq 'signal' && $staged && !$committed ? "abandoned\n" : "clean\n";
    print "$target[0]{path}\n";
} else {
    die "usage: trace-sites.pl baseline|bounded|error|signal CASE TRACE ROOT [CALL ORDINAL STEP]\n";
}
