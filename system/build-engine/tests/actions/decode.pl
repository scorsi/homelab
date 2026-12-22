#!/usr/bin/env perl
use strict;
use warnings;
use File::Find qw(find);
use IPC::Open2 qw(open2);

my $header = "HBLD\x03\x02";
my $key_prefix = "homelab-build-action-key\0";

sub invalid {
    my ($file, $offset, $message) = @_;
    die "$file: offset $offset: $message\n";
}

sub read_bytes {
    my ($file) = @_;
    open my $input, '<:raw', $file or invalid($file, 0, "open: $!");
    my $bytes = '';
    while (1) {
        my $length = read $input, my $chunk, 65536;
        defined $length or invalid($file, length($bytes), "read: $!");
        last unless $length;
        $bytes .= $chunk;
    }
    close $input or invalid($file, length($bytes), "close: $!");
    return $bytes;
}

# Keep strings as bytes after validation so ordering and re-encoding are bytewise.
sub take {
    my ($reader, $length, $field) = @_;
    my ($file, $bytes, $offset) = @$reader;
    $length <= length($bytes) - $offset or invalid($file, $offset, "truncated $field");
    $reader->[2] += $length;
    return substr($bytes, $offset, $length);
}

sub u32 { return unpack('V', take($_[0], 4, $_[1])); }

sub tag {
    my ($reader, $field, $min, $max) = @_;
    my $offset = $reader->[2];
    my $value = unpack('C', take($reader, 1, $field));
    $value >= $min && $value <= $max
        or invalid($reader->[0], $offset, "unknown $field value $value");
    return $value;
}

sub bstr {
    my ($reader, $field) = @_;
    my $length = u32($reader, "$field length");
    return take($reader, $length, $field);
}

sub str {
    my ($reader, $field) = @_;
    my $offset = $reader->[2];
    my $bytes = bstr($reader, $field);
    my $text = $bytes;
    utf8::decode($text) && $text !~ /[^\x{0}-\x{d7ff}\x{e000}-\x{10ffff}]/
        or invalid($reader->[0], $offset, "invalid UTF-8 in $field");
    return $bytes;
}

sub relative_path {
    my ($value) = @_;
    return length($value) && $value !~ m{\0|(?:\A|/)(?:\.{1,2})?(?:/|\z)};
}

sub path {
    my ($reader, $field) = @_;
    my $offset = $reader->[2];
    my $value = str($reader, $field);
    return $value if $field eq 'cwd' && $value eq '.';
    relative_path($value) or invalid($reader->[0], $offset, "invalid $field path");
    return $value;
}

sub leaf {
    my ($reader, $field) = @_;
    my $offset = $reader->[2];
    my $value = path($reader, $field);
    $value !~ m{/} or invalid($reader->[0], $offset, "$field is not a leaf name");
    return $value;
}

sub blob_ref {
    my ($reader) = @_;
    tag($reader, 'blob reference kind', 1, 1);
    my $size = unpack('Q<', take($reader, 8, 'blob size'));
    tag($reader, 'blob reference algorithm', 1, 1);
    return [$size, take($reader, 32, 'blob digest')];
}

sub list {
    my ($reader, $field, $read_item, $sort_field) = @_;
    my $offset = $reader->[2];
    my $count = u32($reader, "$field count");
    $count || $field ne 'steps' or invalid($reader->[0], $offset, 'empty step list');
    my @items;
    for (my $index = 0; $index < $count; ++$index) {
        my $item_offset = $reader->[2];
        my $item = $read_item->($reader);
        if (defined $sort_field && @items && $items[-1]{$sort_field} ge $item->{$sort_field}) {
            invalid($reader->[0], $item_offset, "$field not strictly sorted by $sort_field");
        }
        push @items, $item;
    }
    return \@items;
}

sub read_policy {
    my ($reader) = @_;
    tag($reader, 'policy tag', 1, 1);
    my $offset = $reader->[2];
    my $root = bstr($reader, 'scratch root');
    $root eq '/' || ($root =~ m{\A/} && relative_path(substr($root, 1)))
        or invalid($reader->[0], $offset, 'scratch root is not an effective absolute path');
    return $root;
}

sub read_atom {
    my ($reader) = @_;
    my $offset = $reader->[2];
    my $kind = tag($reader, 'argument atom tag', 1, 3);
    if ($kind == 1) {
        my $value = bstr($reader, 'literal argument');
        $value !~ /\0/ or invalid($reader->[0], $offset, 'NUL in literal argument');
        return [$kind, $value];
    }
    return [$kind, $kind == 2 ? path($reader, 'mount argument') : leaf($reader, 'output argument')];
}

sub read_step {
    my ($reader) = @_;
    my $offset = $reader->[2];
    my $kind = tag($reader, 'program tag', 1, 3);
    my $program = $kind == 1 ? [$kind] : [$kind, path($reader, 'program')];
    my $argv = list($reader, 'argv', sub { list($_[0], 'atoms', \&read_atom) });
    my $cwd = path($reader, 'cwd');
    my $stdin_kind = tag($reader, 'stdin tag', 1, 2);
    my $stdin = $stdin_kind == 1 ? [$stdin_kind] : [$stdin_kind, path($reader, 'stdin')];
    return {
        offset => $offset, program => $program, argv => $argv, cwd => $cwd, stdin => $stdin,
        stdout => path($reader, 'stdout'), stderr => path($reader, 'stderr'),
    };
}

sub read_variable {
    my ($reader) = @_;
    my $offset = $reader->[2];
    my $name = bstr($reader, 'environment name');
    length($name) && $name !~ /[=\0]/
        or invalid($reader->[0], $offset, 'invalid environment name');
    $offset = $reader->[2];
    my $value = bstr($reader, 'environment value');
    $value !~ /\0/ or invalid($reader->[0], $offset, 'NUL in environment value');
    return {name => $name, value => $value};
}

sub read_file {
    my ($reader) = @_;
    return {
        offset => $reader->[2], path => path($reader, 'mount'),
        executable => tag($reader, 'executable flag', 0, 1), ref => blob_ref($reader),
    };
}

sub read_output {
    my ($reader) = @_;
    my $offset = $reader->[2];
    my $name = leaf($reader, 'output name');
    my $kind = tag($reader, 'output kind tag', 1, 4);
    my @kind = ($kind);
    push @kind, str($reader, 'output kind owner'), str($reader, 'output kind name') if $kind == 4;
    my $role = str($reader, 'output role');
    my $abi = tag($reader, 'output ABI tag', 0, 1) ? str($reader, 'output ABI') : undef;
    my $executable = tag($reader, 'executable flag', 0, 1);
    my $source = tag($reader, 'output source tag', 1, 3);
    return {
        offset => $offset, name => $name, kind => \@kind, role => $role, abi => $abi,
        executable => $executable,
        source => [$source, $source == 1 ? path($reader, 'output file') : u32($reader, 'step index')],
    };
}

sub register_path {
    my ($file, $offset, $path, $is_directory, $files, $directories) = @_;
    invalid($file, $offset, "path collision at " . quoted($path))
        if exists $files->{$path} || (!$is_directory && exists $directories->{$path});
    if ($is_directory) {
        $directories->{$path} = 1;
    } else {
        $files->{$path} = 1;
    }
    while ($path =~ s{/[^/]+\z}{}) {
        invalid($file, $offset, "path collision at " . quoted($path)) if exists $files->{$path};
        $directories->{$path} = 1;
    }
}

sub require_file_path {
    my ($file, $offset, $path, $files, $directories) = @_;
    invalid($file, $offset, "file path names a directory " . quoted($path)) if exists $directories->{$path};
    while ($path =~ s{/[^/]+\z}{}) {
        invalid($file, $offset, "path collision at " . quoted($path)) if exists $files->{$path};
    }
}

sub validate_action {
    my ($file, $action) = @_;
    my (%mounts, %captures, %outputs, %files, %directories);
    for my $mount (@{$action->{inputs}}, @{$action->{consumed}}) {
        register_path($file, $mount->{offset}, $mount->{path}, 0, \%files, \%directories);
        $mounts{$mount->{path}} = $mount->{executable};
    }
    my $steps = $action->{steps};
    for my $index (0 .. $#$steps) {
        my $step = $steps->[$index];
        register_path($file, $step->{offset}, $step->{cwd}, 1, \%files, \%directories);
        for my $path ($step->{stdout}, $step->{stderr}) {
            register_path($file, $step->{offset}, $path, 0, \%files, \%directories);
            $captures{$path} = $index;
        }
    }
    my %output_paths;
    for my $output (@{$action->{outputs}}) {
        $outputs{$output->{name}} = 1;
        my ($kind, $location) = @{$output->{source}};
        my $path;
        if ($kind == 1) {
            $path = $location;
            register_path($file, $output->{offset}, $path, 0, \%files, \%directories);
        } else {
            $location < @$steps or invalid($file, $output->{offset}, 'output step index out of range');
            $path = $steps->[$location]{$kind == 2 ? 'stdout' : 'stderr'};
        }
        !exists $output_paths{$path}
            or invalid($file, $output->{offset}, "duplicate output path " . quoted($path));
        $output_paths{$path} = 1;
    }
    for my $index (0 .. $#$steps) {
        my $step = $steps->[$index];
        my $offset = $step->{offset};
        my ($kind, $program) = @{$step->{program}};
        if ($kind == 3) {
            $mounts{$program} or invalid($file, $offset, 'program does not name an executable mount');
        }
        my @needs_earlier_step;
        if ($kind == 2) {
            !exists $mounts{$program} or invalid($file, $offset, 'produced program names a mount');
            push @needs_earlier_step, $program;
        }
        my ($stdin_kind, $stdin) = @{$step->{stdin}};
        push @needs_earlier_step, $stdin if $stdin_kind == 2 && !exists $mounts{$stdin};
        for my $path (@needs_earlier_step) {
            $index > 0 && (!exists $captures{$path} || $captures{$path} < $index)
                or invalid($file, $offset, "no earlier step for " . quoted($path));
            require_file_path($file, $offset, $path, \%files, \%directories);
        }
        for my $argument (@{$step->{argv}}) {
            for my $atom (@$argument) {
                my ($atom_kind, $value) = @$atom;
                !($atom_kind == 2 && !exists $mounts{$value})
                    or invalid($file, $offset, "argument names an undeclared mount " . quoted($value));
                !($atom_kind == 3 && !exists $outputs{$value})
                    or invalid($file, $offset, "argument names an undeclared output " . quoted($value));
            }
        }
    }
}

sub decode_action {
    my ($file, $bytes) = @_;
    my $reader = [$file, $bytes, 0];
    take($reader, length($header), 'action header') eq $header
        or invalid($file, 0, 'expected Action v2 header');
    my $action = {
        toolchain => str($reader, 'toolchain'),
        'toolchain-identity' => take($reader, 32, 'toolchain identity'),
        runner => blob_ref($reader),
        platform => str($reader, 'platform'),
        policy => read_policy($reader),
        steps => list($reader, 'steps', \&read_step),
        environment => list($reader, 'environment', \&read_variable, 'name'),
        inputs => list($reader, 'inputs', \&read_file, 'path'),
        consumed => list($reader, 'consumed', \&read_file, 'path'),
        outputs => list($reader, 'outputs', \&read_output, 'name'),
    };
    $reader->[2] == length($bytes) or invalid($file, $reader->[2], 'trailing bytes');
    validate_action($file, $action);
    return $action;
}

sub pack_str { return pack('V', length($_[0])) . $_[0]; }
sub pack_list {
    my ($items, $encode) = @_;
    my $bytes = pack('V', scalar @$items);
    $bytes .= $encode->($_) for @$items;
    return $bytes;
}
sub pack_ref { return pack('C Q< C a32', 1, $_[0][0], 1, $_[0][1]); }
sub pack_variant {
    my ($variant) = @_;
    return pack('C', $variant->[0]) . join('', map { pack_str($_) } @$variant[1 .. $#$variant]);
}
sub pack_step {
    my ($step) = @_;
    return pack_variant($step->{program})
        . pack_list($step->{argv}, sub { pack_list($_[0], \&pack_variant) })
        . pack_str($step->{cwd}) . pack_variant($step->{stdin})
        . pack_str($step->{stdout}) . pack_str($step->{stderr});
}
sub pack_file {
    my ($file) = @_;
    return pack_str($file->{path}) . pack('C', $file->{executable}) . pack_ref($file->{ref});
}
sub pack_output {
    my ($output) = @_;
    my ($kind, $location) = @{$output->{source}};
    return pack_str($output->{name}) . pack_variant($output->{kind}) . pack_str($output->{role})
        . (defined $output->{abi} ? "\x01" . pack_str($output->{abi}) : "\x00")
        . pack('CC', $output->{executable}, $kind)
        . ($kind == 1 ? pack_str($location) : pack('V', $location));
}

# Encoders are also used to compare decoded fields, ignoring diagnostic offsets.
my @fields = (
    [toolchain => \&pack_str],
    ['toolchain-identity' => sub { $_[0] }],
    [runner => \&pack_ref],
    [platform => \&pack_str],
    [policy => sub { "\x01" . pack_str($_[0]) }],
    [steps => sub { pack_list($_[0], \&pack_step) }],
    [environment => sub { pack_list($_[0], sub { pack_str($_[0]{name}) . pack_str($_[0]{value}) }) }],
    [inputs => sub { pack_list($_[0], \&pack_file) }],
    [consumed => sub { pack_list($_[0], \&pack_file) }],
    [outputs => sub { pack_list($_[0], \&pack_output) }],
);

sub reencode {
    my ($action) = @_;
    return $header . join('', map { $_->[1]->($action->{$_->[0]}) } @fields);
}

sub quoted {
    my ($value) = @_;
    $value =~ s/(["\\])/\\$1/g;
    $value =~ s/([^\x20-\x7e])/sprintf('\\x%02x', ord($1))/ge;
    return qq{"$value"};
}

sub reference_text {
    my ($ref) = @_;
    return sprintf('blob,%u,b3:%s', $ref->[0], unpack('H*', $ref->[1]));
}

sub variant_text {
    my ($variant, @names) = @_;
    return join(' ', $names[$variant->[0] - 1], map { quoted($_) } @$variant[1 .. $#$variant]);
}

sub dump_action {
    my ($file, $action, $key) = @_;
    print "action ", quoted($file), "\n";
    print "key $key\n" if defined $key;
    print "toolchain ", quoted($action->{toolchain}), "\n";
    print "toolchain-identity ", unpack('H*', $action->{'toolchain-identity'}), "\n";
    print "runner ", reference_text($action->{runner}), "\n";
    print "platform ", quoted($action->{platform}), "\n";
    print "policy local scratch-root ", quoted($action->{policy}), "\n";
    my $steps = $action->{steps};
    print "steps ", scalar(@$steps), "\n";
    for my $index (0 .. $#$steps) {
        my $step = $steps->[$index];
        print "step $index program ", variant_text($step->{program}, qw(launcher produced mounted)), "\n";
        print "step $index cwd ", quoted($step->{cwd}), "\n";
        print "step $index stdin ", variant_text($step->{stdin}, qw(null file)), "\n";
        print "step $index stdout ", quoted($step->{stdout}), "\n";
        print "step $index stderr ", quoted($step->{stderr}), "\n";
        my $argv = $step->{argv};
        print "step $index argv ", scalar(@$argv), "\n";
        for my $arg_index (0 .. $#$argv) {
            my $atoms = $argv->[$arg_index];
            print "step $index arg $arg_index atoms ", scalar(@$atoms), "\n";
            for my $atom (@$atoms) {
                print "step $index arg $arg_index atom ", variant_text($atom, qw(literal mount output)), "\n";
            }
        }
    }
    print "environment ", scalar(@{$action->{environment}}), "\n";
    for my $variable (@{$action->{environment}}) {
        print "variable ", quoted($variable->{name}), " ", quoted($variable->{value}), "\n";
    }
    for my $group (qw(inputs consumed)) {
        print "$group ", scalar(@{$action->{$group}}), "\n";
        for my $mount (@{$action->{$group}}) {
            print "$group file ", quoted($mount->{path}), " executable $mount->{executable} ref ",
                reference_text($mount->{ref}), "\n";
        }
    }
    print "outputs ", scalar(@{$action->{outputs}}), "\n";
    for my $output (@{$action->{outputs}}) {
        my ($source, $location) = @{$output->{source}};
        my @source_names = qw(file stdout stderr);
        print "output ", quoted($output->{name}),
            " kind ", variant_text($output->{kind}, qw(executable static-archive log opaque)),
            " role ", quoted($output->{role}),
            " abi ", defined $output->{abi} ? quoted($output->{abi}) : 'absent',
            " executable $output->{executable}",
            " source ", $source_names[$source - 1], " ", $source == 1 ? quoted($location) : $location, "\n";
    }
}

sub action_key {
    my ($tool, $file, $bytes) = @_;
    my ($answer, $input);
    my $pid = eval { open2($answer, $input, $tool, 'hash-blob') };
    $pid or invalid($file, 0, "start hash-blob: $@");
    binmode $input, ':raw';
    binmode $answer, ':raw';
    local $SIG{PIPE} = 'IGNORE';
    my $written = print {$input} $key_prefix, $bytes;
    my $closed = close $input;
    local $/;
    my $response = <$answer> // '';
    close $answer;
    my $waited = waitpid($pid, 0);
    $written && $closed && $waited == $pid && $? == 0 && $response =~ /\Ab3:([0-9a-f]{64})\n\z/
        or invalid($file, 0, 'hash-blob failed or returned an invalid digest');
    return $1;
}

sub report_component {
    my ($value) = @_;
    return $value =~ m{\A[^/\s\0]+\z} && $value ne '.' && $value ne '..';
}

sub read_plan {
    my ($directory, $report, $tool) = @_;
    $directory =~ s{/+\z}{} if $directory =~ m{[^/]};
    $directory = '/' if $directory =~ m{\A/+\z};
    my (%entries, %expected);
    my $report_text = read_bytes($report);
    my @lines = split /\n/, $report_text, -1;
    pop @lines if $report_text =~ /\n\z/;
    my $number = 0;
    for my $line (@lines) {
        ++$number;
        my ($status, $project, $target, $id, $key) =
            $line =~ /\A(action|pending) ([^: ]+):([^: ]+) ([^ ]+)(?: ([0-9a-f]{64}))?\z/;
        defined $status && (($status eq 'action') == defined $key)
            && report_component($project) && report_component($target) && report_component($id)
            or die "$report: line $number: invalid plan report line\n";
        my $label = "$project:$target";
        my $entry = $entries{$label}{$id} //= {};
        !exists $entry->{$status} or die "$report: line $number: duplicate $status for $label $id\n";
        $entry->{$status} = 1;
        if (defined $key) {
            $entry->{key} = $key;
            $expected{"$project/$target/$id.action"} = $entry;
        }
    }
    -d $directory or die "$directory: expected an action directory\n";
    my %files;
    my $prefix = $directory eq '/' ? '/' : "$directory/";
    {
        local $SIG{__WARN__} = sub { die @_ };
        find({
            no_chdir => 1,
            wanted => sub {
                my $file = $File::Find::name;
                return if $file eq $directory || $file !~ /\.action\z/ || (-d $file && !-l $file);
                -f $file && !-l $file or invalid($file, 0, 'expected a regular action file');
                my $relative = substr($file, length($prefix));
                $files{$relative} = $file;
            },
        }, $directory);
    }
    for my $relative (sort keys %expected) {
        my $entry = $expected{$relative};
        my $file = delete $files{$relative};
        defined $file or invalid("$prefix$relative", 0, "missing action file for $report");
        $entry->{file} = $file;
        $entry->{bytes} = read_bytes($file);
        $entry->{decoded} = decode_action($file, $entry->{bytes});
        if (defined $tool) {
            my $key = action_key($tool, $file, $entry->{bytes});
            $key eq $entry->{key}
                or invalid($file, 0, "key $key differs from $report key $entry->{key}");
        }
    }
    for my $file (sort values %files) {
        invalid($file, 0, "action file has no action line in $report");
    }
    return \%entries;
}

sub union_keys {
    my ($left, $right) = @_;
    my %keys = (%$left, %$right);
    return sort keys %keys;
}

sub reasons {
    my ($base, $head) = @_;
    my @reasons;
    for my $group (qw(inputs consumed)) {
        my %before = map { $_->{path} => pack_file($_) } @{$base->{$group}};
        my %after = map { $_->{path} => pack_file($_) } @{$head->{$group}};
        my $category = $group eq 'inputs' ? 'input' : 'consumed';
        for my $path (union_keys(\%before, \%after)) {
            next if exists $before{$path} && exists $after{$path} && $before{$path} eq $after{$path};
            my $token = $path;
            $token =~ s/([^\x21-\x7e]|%)/sprintf('%%%02X', ord($1))/ge;
            push @reasons, "$category:$token";
        }
    }
    for my $field (@fields) {
        my ($name, $encode) = @$field;
        next if $name eq 'inputs' || $name eq 'consumed';
        push @reasons, "field:$name" if $encode->($base->{$name}) ne $encode->($head->{$name});
    }
    return @reasons;
}

sub comparison {
    my ($left, $right) = @_;
    # A pending continuation can share an ID with its emitted discovery action.
    return ('only-base', $left->{key} // 'pending') unless defined $right;
    return ('only-head', $right->{key} // 'pending') unless defined $left;
    my ($base, $head) = ($left->{key}, $right->{key});
    return ('pending') unless defined $base || defined $head;
    return ('pending-base', $head) unless defined $base;
    return ('pending-head', $base) unless defined $head;
    if ($base eq $head) {
        $left->{bytes} eq $right->{bytes}
            or invalid($right->{file}, 0, "same key $head as $left->{file}, but different action bytes");
        return ('same', $base);
    }
    my @differences = reasons($left->{decoded}, $right->{decoded});
    @differences or invalid($right->{file}, 0, "different key from $left->{file}, but identical action");
    return ('changed', $base, $head, @differences);
}

sub compare_plans {
    my ($require_input, $tool, $base_dir, $base_report, $head_dir, $head_report) = @_;
    my $base = read_plan($base_dir, $base_report, $tool);
    my $head = read_plan($head_dir, $head_report, $tool);
    my @statuses = qw(same changed only-base only-head pending pending-base pending-head);
    my %counts = map { $_ => 0 } @statuses;
    my $failed = 0;
    for my $label (union_keys($base, $head)) {
        my $left = $base->{$label} // {};
        my $right = $head->{$label} // {};
        for my $id (union_keys($left, $right)) {
            my ($status, @details) = comparison($left->{$id}, $right->{$id});
            my $line = join(' ', $status, $label, $id, @details) . "\n";
            print $line;
            ++$counts{$status};
            if ($require_input && $status eq 'changed' && !grep { /\A(?:input|consumed):/ } @details) {
                print STDERR $line;
                $failed = 1;
            }
        }
    }
    print STDERR 'summary ', join(' ', map { "$_=$counts{$_}" } @statuses), "\n";
    return $failed;
}

sub usage {
    print STDERR <<'USAGE';
usage: perl decode.pl decode [--hash-tool /path/to/cas-test-tool] FILE...
       perl decode.pl compare [--require-input-change] [--hash-tool /path/to/cas-test-tool] BASE_DIR BASE_REPORT HEAD_DIR HEAD_REPORT
       perl decode.pl reencode FILE
USAGE
    exit 2;
}

my $mode = shift(@ARGV) // '';
my ($require_input, $hash_tool);
if ($mode eq 'compare' && @ARGV && $ARGV[0] eq '--require-input-change') {
    shift @ARGV;
    $require_input = 1;
}
if (($mode eq 'compare' || $mode eq 'decode') && @ARGV && $ARGV[0] eq '--hash-tool') {
    shift @ARGV;
    $hash_tool = shift @ARGV;
    defined $hash_tool && $hash_tool =~ m{\A/} or usage();
}

if ($mode eq 'compare' && @ARGV == 4) {
    exit compare_plans($require_input, $hash_tool, @ARGV);
}
if ($mode eq 'decode' && @ARGV) {
    for my $file (@ARGV) {
        my $bytes = read_bytes($file);
        my $action = decode_action($file, $bytes);
        my $key = defined $hash_tool ? action_key($hash_tool, $file, $bytes) : undef;
        dump_action($file, $action, $key);
    }
    exit 0;
}
if ($mode eq 'reencode' && @ARGV == 1) {
    binmode STDOUT, ':raw';
    print reencode(decode_action($ARGV[0], read_bytes($ARGV[0])));
    exit 0;
}
usage();
