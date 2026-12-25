#!/usr/bin/env perl
# Independent fixture encoder for docs/formats.md and docs/reuse.md.
use strict;
use warnings;
use FindBin qw($Bin);
use IPC::Open2 qw(open2);

my ($store, $output_dir) = @ARGV;
die "usage: perl encode.pl /absolute/path/to/cas-test-tool [OUTPUT_DIR]\n"
    unless (@ARGV == 1 || @ARGV == 2) && $store =~ m{\A/};
$output_dir //= $Bin;

my $lf = "\x0a";
my $sp = "\x20";
my $magic = 'test-statement';
my $version = '1';
my $class_field = 'class';
my $reason_field = 'reason';
my $max_length = 4096;
my @classes = qw(pass failure infrastructure-error timeout);
my %classes = map { $_ => 1 } @classes;

my $magic_line = $magic . $sp . $version . $lf;
my $class_prefix = $class_field . $sp;
my $reason_prefix = $reason_field . $sp;

sub statement {
    my ($class, $reason) = @_;
    my $bytes = $magic_line . $class_prefix . $class . $lf;
    $bytes .= $reason_prefix . $reason . $lf if defined $reason;
    return $bytes;
}

# One scalar in its shortest UTF-8 form, as bytes. The restricted second
# bytes exclude overlong forms, surrogates, and values above U+10FFFF.
my $utf8_scalar = qr{
    [\x00-\x7f]
  | [\xc2-\xdf][\x80-\xbf]
  | \xe0[\xa0-\xbf][\x80-\xbf]
  | [\xe1-\xec\xee-\xef][\x80-\xbf]{2}
  | \xed[\x80-\x9f][\x80-\xbf]
  | \xf0[\x90-\xbf][\x80-\xbf]{2}
  | [\xf1-\xf3][\x80-\xbf]{3}
  | \xf4[\x80-\x8f][\x80-\xbf]{2}
}x;

my @messages = (
    undef,
    'longer than 4096 bytes',
    'not a test statement',
    'not a test statement',
    'unknown statement version V',
    'missing class',
    'truncated',
    'missing class',
    'unknown class',
    'truncated',
    'unexpected line',
    'reason of a pass',
    'empty reason',
    'invalid UTF-8 in reason',
    'control character in reason',
    'trailing bytes',
);

sub take_line {
    my ($rest) = @_;
    my $end = index($$rest, $lf);
    return undef if $end < 0;
    my $line = substr($$rest, 0, $end + 1, '');
    return substr($line, 0, $end);
}

# Return the first failed check and its argument, if any.
sub first_failure {
    my ($rest) = @_;
    return 1 if length($rest) > $max_length;
    my $header = take_line(\$rest);
    return 2 unless defined $header && $header =~ s/\A\Q$magic$sp\E//;
    return 3 unless $header =~ /\A(?:0|[1-9][0-9]*)\z/;
    return (4, $header) unless $header eq $version;
    return 5 unless length $rest;
    my $class = take_line(\$rest);
    return 6 unless defined $class;
    return 7 unless $class =~ s/\A\Q$class_prefix\E//;
    return 8 unless exists $classes{$class};
    return unless length $rest;
    my $reason = take_line(\$rest);
    return 9 unless defined $reason;
    return 10 unless $reason =~ s/\A\Q$reason_prefix\E//;
    return 11 if $class eq 'pass';
    return 12 unless length $reason;
    return 13 unless $reason =~ /\A(?:$utf8_scalar)+\z/;
    return 14 if $reason =~ /[\x00-\x1f\x7f]/;
    return 15 if length $rest;
    return;
}

my (%accepted, %refused, %refused_count);

sub accept_vector {
    my ($name, $class, $reason) = @_;
    my $bytes = statement($class, $reason);
    my ($failed) = first_failure($bytes);
    die "$name: accepted vector fails check $failed\n" if defined $failed;
    die "$name: duplicate accepted vector name\n" if exists $accepted{$name};
    $accepted{$name} = [unpack('H*', $bytes), $class,
        defined $reason ? unpack('H*', $reason) : '-'];
    return $bytes;
}

sub refuse_vector {
    my ($name, $expected_check, $bytes) = @_;
    my ($failed, $argument) = first_failure($bytes);
    die "$name: refused vector is accepted\n" unless defined $failed;
    die "$name: fails check $failed, expected $expected_check\n" unless $failed == $expected_check;
    die "$name: duplicate refused vector name\n" if exists $refused{$name};
    my $message = $messages[$failed];
    $message =~ s/V\z/$argument/ if $failed == 4;
    $refused{$name} = [length($bytes) ? unpack('H*', $bytes) : '-', $message];
    ++$refused_count{$failed};
}

sub edit {
    my ($bytes, $offset, $count, $replacement) = @_;
    substr($bytes, $offset, $count, $replacement);
    return $bytes;
}

for my $class (@classes) {
    accept_vector("$class-without-reason", $class, undef);
    next if $class eq 'pass';
    accept_vector("$class-with-reason", $class, 'x');
    my $capacity = $max_length - length(statement($class, ''));
    my $reason = ('x' x ($capacity - 4)) . pack('H*', 'f48fbfbf');
    accept_vector("$class-4096-bytes", $class, $reason);
    refuse_vector("$class-4097-bytes", 1, statement($class, 'x' . $reason));
}

my @scalar_boundaries = (
    ['ascii-first', '20'], ['ascii-last', '7e'],
    ['u0080', 'c280'], ['u07ff', 'dfbf'],
    ['u0800', 'e0a080'], ['u0fff', 'e0bfbf'],
    ['u1000', 'e18080'], ['ucfff', 'ecbfbf'],
    ['ud000', 'ed8080'], ['ud7ff', 'ed9fbf'],
    ['ue000', 'ee8080'], ['uffff', 'efbfbf'],
    ['u10000', 'f0908080'], ['u3ffff', 'f0bfbfbf'],
    ['u40000', 'f1808080'], ['ufffff', 'f3bfbfbf'],
    ['u100000', 'f4808080'], ['u10ffff', 'f48fbfbf'],
);
my %scalar;
for my $boundary (@scalar_boundaries) {
    my ($name, $hex) = @$boundary;
    $scalar{$name} = accept_vector("utf8-$name", 'failure', pack('H*', $hex));
}
accept_vector('reason-leading-and-trailing-spaces', 'failure', ' x ');
accept_vector('reason-mixed-character-widths', 'failure',
    join('', map { pack('H*', $_) } qw(61 c280 e0a080 f0908080 7a)));

my $pass = statement('pass', undef);
my $failure = statement('failure', undef);
my $with_reason = statement('failure', 'x');
my $version_at = length($magic . $sp);
my $class_at = length($magic_line);
my $class_value_at = $class_at + length($class_prefix);
my $reason_at = length($failure);
my $reason_value_at = $reason_at + length($reason_prefix);

refuse_vector('size-before-trailing-bytes', 1,
    statement('failure', 'x' x ($max_length - length(statement('failure', '')))) . "\0");

# Replace each fixed byte separately, including the separators and LF bytes.
for my $field (
    ['magic', $magic, 0, 2],
    ['class-keyword', $class_field, $class_at, 7],
    ['class-token', 'failure', $class_value_at, 8],
    ['reason-keyword', $reason_field, $reason_at, 10],
) {
    my ($name, $text, $offset, $check) = @$field;
    for my $i (0 .. length($text) - 1) {
        refuse_vector(sprintf('%s-byte-%02d-replaced', $name, $i + 1),
            $check, edit($with_reason, $offset + $i, 1, '?'));
    }
}
for my $position (
    ['magic-space', $version_at - 1, 2],
    ['version', $version_at, 3],
    ['magic-lf', $class_at - 1, 3],
    ['class-space', $class_value_at - 1, 7],
    ['class-lf', $reason_at - 1, 8],
    ['reason-space', $reason_value_at - 1, 10],
    ['reason-lf', length($with_reason) - 1, 9],
) {
    my ($name, $offset, $check) = @$position;
    refuse_vector("$name-replaced", $check, edit($with_reason, $offset, 1, '?'));
}

refuse_vector('empty-file', 2, edit($pass, 0, length($pass), ''));
refuse_vector('only-magic-without-lf', 2, substr($pass, 0, $class_at - 1));
refuse_vector('missing-version', 3, edit($pass, $version_at, 1, ''));
refuse_vector('version-leading-zero', 3, edit($pass, $version_at, 0, '0'));
refuse_vector('version-second-space', 3, edit($pass, $version_at, 0, $sp));
refuse_vector('version-plus-sign', 3, edit($pass, $version_at, 0, '+'));
refuse_vector('version-minus-sign', 3, edit($pass, $version_at, 0, '-'));
refuse_vector('version-digit-below-zero', 3, edit($pass, $version_at, 1, '/'));
refuse_vector('version-digit-above-nine', 3, edit($pass, $version_at, 1, ':'));
refuse_vector('version-crlf', 3, edit($pass, $class_at - 1, 0, "\r"));
for my $other_version (qw(0 2 9 10)) {
    refuse_vector("version-$other_version", 4, edit($pass, $version_at, 1, $other_version));
}
# The first line alone can fill the page: the decimal has no machine-integer limit.
my $long_version = '9' x ($max_length - length($magic . $sp . $lf));
refuse_vector('version-fills-page-before-missing-class', 4,
    edit($pass, $version_at, length($pass) - $version_at, $long_version . $lf));
refuse_vector('missing-class-line', 5, substr($pass, 0, $class_at));
refuse_vector('class-missing-final-lf', 6, edit($pass, -1, 1, ''));
refuse_vector('class-empty-line-before-class', 7, edit($pass, $class_at, 0, $lf));
refuse_vector('reason-before-class', 7,
    $magic_line . substr($with_reason, $reason_at) . substr($failure, $class_at));
refuse_vector('class-empty-value', 8, edit($pass, $class_value_at, length('pass'), ''));
refuse_vector('class-crlf', 8, edit($pass, -1, 0, "\r"));
refuse_vector('class-second-space', 8, edit($pass, $class_value_at, 0, $sp));
refuse_vector('class-uppercase', 8, edit($pass, $class_value_at, length('pass'), 'PASS'));
refuse_vector('class-unavailable', 8, edit($pass, $class_value_at, length('pass'), 'unavailable'));

refuse_vector('reason-missing-final-lf', 9, edit($with_reason, -1, 1, ''));
refuse_vector('reason-truncated-before-prefix-check', 9, $failure . '?');
refuse_vector('empty-line-after-class', 10, $failure . $lf);
refuse_vector('pass-with-reason', 11,
    edit($with_reason, $class_value_at, length('failure'), 'pass'));
refuse_vector('pass-with-empty-reason', 11, $pass . $reason_prefix . $lf);
refuse_vector('reason-empty', 12, edit($with_reason, $reason_value_at, 1, ''));
refuse_vector('reason-lf-before-text', 12, edit($with_reason, $reason_value_at, 0, $lf));

sub change_reason {
    my ($name, $check, $base, $hex) = @_;
    refuse_vector($name, $check, edit($base, $reason_value_at,
        length($base) - $reason_value_at - 1, pack('H*', $hex)));
}

for my $case (
    ['continuation-first', $with_reason, '80'],
    ['continuation-last', $with_reason, 'bf'],
    ['two-byte-cut-short', $scalar{u0080}, 'c2'],
    ['three-byte-cut-short', $scalar{u0800}, 'e0a0'],
    ['four-byte-cut-short', $scalar{u10000}, 'f09080'],
    ['slash-overlong', statement('failure', pack('H*', 'c2af')), 'c0af'],
    ['overlong-two-byte-last-lead', statement('failure', pack('H*', 'c2bf')), 'c1bf'],
    ['overlong-three-byte', statement('failure', pack('H*', 'e0a0bf')), 'e09fbf'],
    ['overlong-four-byte', statement('failure', pack('H*', 'f090bfbf')), 'f08fbfbf'],
    ['continuation-below-80', $scalar{u0080}, 'c27f'],
    ['continuation-above-bf', $scalar{u07ff}, 'dfc0'],
    ['surrogate-first', $scalar{ud000}, 'eda080'],
    ['surrogate-last', $scalar{ud7ff}, 'edbfbf'],
    ['above-u10ffff', $scalar{u100000}, 'f4908080'],
    ['lead-f5', $scalar{u10ffff}, 'f58fbfbf'],
    ['lead-f7', $scalar{u10ffff}, 'f78fbfbf'],
    ['lead-f8', $with_reason, 'f8'],
    ['lead-fb', $with_reason, 'fb'],
    ['lead-fc', $with_reason, 'fc'],
    ['lead-fd', $with_reason, 'fd'],
    ['lead-fe', $with_reason, 'fe'],
    ['lead-ff', $with_reason, 'ff'],
    ['invalid-utf8-before-control', statement('failure', 'xx'), '0080'],
) {
    my ($name, $base, $hex) = @$case;
    change_reason("reason-$name", 13, $base, $hex);
}
for my $hex (qw(00 09 1b 1f 7f)) {
    change_reason("reason-control-$hex", 14, $with_reason, $hex);
}
refuse_vector('reason-crlf', 14, edit($with_reason, -1, 0, "\r"));
refuse_vector('reason-control-before-trailing-bytes', 14, edit($with_reason, -1, 1, "\0${lf}x"));
refuse_vector('trailing-nul', 15, $with_reason . "\0");
refuse_vector('trailing-empty-line', 15, $with_reason . $lf);
refuse_vector('second-reason', 15, $with_reason . substr($with_reason, $reason_at));

for my $check (1 .. $#messages) {
    die "no vectors for check $check\n" unless $refused_count{$check};
}

sub write_vectors {
    my ($filename, $vectors) = @_;
    my $path = "$output_dir/$filename";
    open my $output, '>:raw', $path or die "$path: $!";
    for my $name (sort keys %$vectors) {
        print {$output} join("\t", $name, @{$vectors->{$name}}), $lf or die "$path: $!";
    }
    close $output or die "$path: $!";
}

write_vectors('statement-accepted.tsv', \%accepted);
write_vectors('statement-refused.tsv', \%refused);

# HTST 1/1 and 2/1. Unlike the public encoders, these layout functions do not
# validate or sort fields: a malformed fixture can use the same byte layout.
sub digest {
    my ($bytes) = @_;
    my $pid = open2(my $answer, my $input, $store, 'hash-blob');
    binmode $input, ':raw';
    print {$input} $bytes or die "hash-blob input: $!";
    close $input or die "hash-blob input: $!";
    my $line = <$answer> // '';
    die "hash-blob gave extra output\n" if defined <$answer>;
    close $answer or die "hash-blob output: $!";
    waitpid($pid, 0) == $pid && $? == 0 && $line =~ /\Ab3:([0-9a-f]{64})\n\z/
        or die "hash-blob failed\n";
    return $1;
}

sub tag { return pack('C', $_[0]); }
sub bstr { return pack('V', length($_[0])) . $_[0]; }
sub list { return pack('V', scalar @_) . join('', @_); }
sub reference { return pack('C Q< C H*', @_); }
sub file_input {
    my ($path, $executable, $reference) = @_;
    return tag(1) . bstr($path) . tag($executable) . $reference;
}
sub root_input {
    my ($path, @packages) = @_;
    return tag(2) . bstr($path) . list(@packages);
}
sub given_input { return tag(3) . bstr($_[0]); }
sub run_bytes {
    my (%run) = @_;
    return "HTST\x01\x01" . bstr($run{program}) .
        list(map { bstr($_) } @{$run{arguments}}) .
        list(map { bstr($_->[0]) . bstr($_->[1]) } @{$run{environment}}) .
        pack('Q< Q< C', @run{qw(deadline memory states_class)}) .
        list(map { bstr($_) } @{$run{results}}) . list(@{$run{inputs}});
}
sub pass_file { return bstr($_[0]) . $_[1]; }
sub pass_entry {
    my ($key, @files) = @_;
    return seal("HTST\x02\x01" . pack('H*', $key) . list(@files));
}
sub seal { return $_[0] . pack('H*', digest($_[0])); }

# The references are independent fixture values. Distinct bytes and lengths
# catch swapping references, losing a kind tag, or narrowing an integer.
my $runner = reference(1, 72623859790382856, 1, '12' x 32);
my $data = reference(1, 17, 1, '34' x 32);
my $changed = reference(1, 17, 1, '35' x 32);
my $node_a = reference(3, 80, 1, 'fe' x 32);
my $node_b = reference(3, 81, 1, '23' x 32);
my $declaration = file_input('declaration.sexp', 0, $data);
my $installed = root_input('environments/e/root', $node_a, $node_b);
my $program = file_input('runner/main', 1, $runner);
my $other_program = file_input('runner/other', 1, $data);
my %minimal = (
    program => 'runner/main', arguments => [], environment => [], deadline => 1,
    memory => 2, states_class => 0, results => [], inputs => [$program],
);
my $largest = 4611686018427387903;
my $too_large = 4611686018427387904;
my %scenario = (
    program => 'runner/main', arguments => ['', "\xff\x80"],
    environment => [['Z', ''], ["\x81", "\xfe"]], deadline => 0x04030201,
    memory => 4294967298, states_class => 1, results => ['log', 'report'],
    inputs => [$declaration, $installed, $program, $other_program],
);

my %runs = (
    'minimal' => \%minimal,
    'maximum-deadline' => { %minimal, deadline => $largest },
    'maximum-memory' => { %minimal, memory => $largest },
    'scenario' => \%scenario,
    'scenario-given' => {
        %scenario,
        inputs => [$declaration, given_input('environments/e/config'), $installed,
                   $program, $other_program],
    },
    'scenario-given-moved' => {
        %scenario,
        inputs => [$declaration, $installed, given_input('environments/e/settings'),
                   $program, $other_program],
    },
    'root-prefix-neighbour' => {
        %scenario,
        inputs => [$declaration, $installed, file_input('environments/e/rootish/note', 0, $data),
                   $program, $other_program],
    },
);
for my $variant (
    ['program', program => 'runner/other'],
    ['arguments', arguments => ['', "\xfe\x80"]],
    ['argument-order', arguments => [reverse @{$scenario{arguments}}]],
    ['variable-name', environment => [['Y', ''], $scenario{environment}[1]]],
    ['variable-value', environment => [['Z', "\xfd"], $scenario{environment}[1]]],
    ['variable-order', environment => [reverse @{$scenario{environment}}]],
    ['deadline', deadline => $scenario{deadline} + 1],
    ['memory', memory => $scenario{memory} + 1],
    ['states-class', states_class => 0],
    ['result-name', results => ['log', 'trace']],
    ['file-path', inputs => [file_input('description.sexp', 0, $data), $installed, $program, $other_program]],
    ['file-flag', inputs => [file_input('declaration.sexp', 1, $data), $installed, $program, $other_program]],
    ['file-reference', inputs => [file_input('declaration.sexp', 0, $changed), $installed, $program, $other_program]],
    ['root-path', inputs => [$declaration, root_input('environments/e/new', $node_a, $node_b), $program, $other_program]],
    ['root-package', inputs => [$declaration, root_input('environments/e/root', $node_a), $program, $other_program]],
    ['package-order', inputs => [$declaration, root_input('environments/e/root', $node_b, $node_a), $program, $other_program]],
    ['input-tag', inputs => [root_input('declaration.sexp', $node_a), $installed, $program, $other_program]],
) {
    my ($name, $field, $value) = @$variant;
    $runs{"scenario-$name"} = { %scenario, $field => $value };
}
my (%key_vectors, %keys_seen);
for my $name (sort keys %runs) {
    my $bytes = run_bytes(%{$runs{$name}});
    my $key = digest("homelab-test-run-key\0" . $bytes);
    die "duplicate key for $name\n" if $keys_seen{$key}++;
    $key_vectors{$name} = [unpack('H*', $bytes), $key];
}
write_vectors('key.tsv', \%key_vectors);

sub write_refusals {
    my ($filename, @cases) = @_;
    my %rows;
    for my $case (@cases) {
        my ($name, $bytes, $message) = @$case;
        die "duplicate refusal $name\n" if exists $rows{$name};
        $rows{$name} = [length($bytes) ? unpack('H*', $bytes) : '-', $message];
    }
    write_vectors($filename, \%rows);
}

my $run = run_bytes(%minimal);
write_refusals('key-refused.tsv',
    ['short-magic', 'HTS', 'truncated'],
    ['wrong-magic-only', 'XXXX', 'not a run'],
    ['short-header', substr($run, 0, 5), 'truncated'],
    ['short-reference', substr($run, 0, -1), 'truncated'],
    ['short-string', substr($run, 0, 12), 'truncated'],
    ['wrong-magic', edit($run, 0, 1, '?'), 'not a run'],
    ['wrong-kind', edit($run, 4, 1, tag(2)), 'not a run'],
    ['wrong-version', edit($run, 5, 1, tag(255)), 'unknown run version 255'],
    ['deadline-too-large', run_bytes(%minimal, deadline => $too_large), 'number too large'],
    ['memory-too-large', run_bytes(%minimal, memory => $too_large), 'number too large'],
    ['impossible-input-count', substr($run, 0, -length($program) - 4) . pack('V', 0xffffffff) . "\xff",
        'truncated'],
    ['flag-states-class', run_bytes(%minimal, states_class => 2), 'invalid flag'],
    ['flag-executable', run_bytes(%minimal, inputs => [file_input('runner/main', 255, $runner)]), 'invalid flag'],
    ['input-tag', run_bytes(%minimal, inputs => [tag(254) . substr($program, 1)]), 'unknown input tag 254'],
    ['blob-kind', run_bytes(%minimal, inputs => [file_input('runner/main', 1, $node_a)]), 'invalid reference'],
    ['blob-algorithm', run_bytes(%minimal, inputs => [file_input('runner/main', 1, edit($runner, 9, 1, tag(2)))]), 'invalid reference'],
    ['blob-size-too-large',
        run_bytes(%minimal, inputs => [file_input('runner/main', 1, reference(1, $too_large, 1, '12' x 32))]),
        'number too large'],
    ['size-before-wrong-reference-kind',
        run_bytes(%minimal, inputs => [file_input('runner/main', 1, reference(3, $too_large, 1, '12' x 32))]),
        'number too large'],
    ['node-size-too-large',
        run_bytes(%minimal, inputs => [
            root_input('environments/e/root', reference(3, $too_large, 1, 'fe' x 32)), $program]),
        'number too large'],
    ['root-reference', run_bytes(%scenario, inputs => [$declaration, root_input('environments/e/root', $runner), $program]), 'invalid reference'],
    ['result-utf8', run_bytes(%minimal, results => ["\xc0\xaf"]), 'invalid UTF-8'],
    ['result-order', run_bytes(%minimal, results => ['report', 'log']), 'result files are not in order'],
    ['result-duplicate', run_bytes(%minimal, results => ['log', 'log']), 'result files are not in order'],
    ['input-order', run_bytes(%minimal, inputs => [$program, $declaration]), 'inputs are not in order'],
    ['input-duplicate', run_bytes(%minimal, inputs => [$program, $program]), 'inputs are not in order'],
    ['program-absent', run_bytes(%minimal, program => 'runner/other'), 'program is not an executable input'],
    ['program-root', run_bytes(%minimal, program => 'environments/e/root', inputs => [$installed, $program]), 'program is not an executable input'],
    ['program-not-executable', run_bytes(%minimal, inputs => [file_input('runner/main', 0, $runner)]), 'program is not an executable input'],
    ['file-under-root', run_bytes(%minimal, inputs => [$installed, file_input('environments/e/root/a', 0, $data), $program]), 'an input lies under a root'],
    ['root-under-root', run_bytes(%minimal, inputs => [$installed, root_input('environments/e/root/a', $node_a), $program]),
        'an input lies under a root'],
    ['given-under-root', run_bytes(%minimal, inputs => [$installed, given_input('environments/e/root/config'), $program]),
        'an input lies under a root'],
    ['file-under-root-before-truncation',
        substr(run_bytes(%minimal, inputs => [$installed, file_input('environments/e/root/a', 0, $data), $program]), 0, -1),
        'truncated'],
    ['order-before-program-check', run_bytes(%minimal, program => 'absent', inputs => [$program, $declaration]), 'inputs are not in order'],
    ['trailing', $run . "\0", 'trailing bytes'],
);

my $minimal_key = $key_vectors{minimal}[1];
my $scenario_key = $key_vectors{scenario}[1];
my $stderr = pass_file('stderr', $data);
my $stdout = pass_file('stdout', $runner);
my $plain_pass = pass_entry($minimal_key, $stderr, $stdout);
my $scenario_pass = pass_entry($scenario_key, pass_file('log', $data),
    pass_file('report', $changed), pass_file('statement', $runner), $stderr, $stdout);
my $publication_key = '1' x 64;
sub publication_entry {
    my ($result) = @_;
    return pass_entry($publication_key, map {
        my ($name, $bytes) = @$_;
        pass_file($name, reference(1, length($bytes), 1, digest($bytes)));
    } (['result', $result], ['statement', "test-statement 1\nclass pass\n"], ['stderr', ''], ['stdout', "ok\n"]));
}
write_vectors('pass-entry.tsv', {
    'publication' => [unpack('H*', publication_entry("\0\xffpayload")), $publication_key, 4],
    'publication-before-replacement' => [unpack('H*', publication_entry("previous\n")), $publication_key, 4],
    'with-statement' => [unpack('H*', $scenario_pass), $scenario_key, 5],
    'without-statement' => [unpack('H*', $plain_pass), $minimal_key, 2],
});

my $pass_body = substr($plain_pass, 0, -32);
write_refusals('pass-entry-refused.tsv',
    ['short-magic', 'HTS', 'truncated'],
    ['wrong-magic-only', 'XXXX', 'not a pass entry'],
    ['short-header', substr($plain_pass, 0, 5), 'truncated'],
    ['short-key', substr($plain_pass, 0, 37), 'truncated'],
    ['short-reference', seal(substr($pass_body, 0, -1)), 'truncated'],
    ['short-checksum', substr($plain_pass, 0, -1), 'truncated'],
    ['wrong-magic', seal(edit($pass_body, 0, 1, '?')), 'not a pass entry'],
    ['wrong-kind', seal(edit($pass_body, 4, 1, tag(1))), 'not a pass entry'],
    ['wrong-version', seal(edit($pass_body, 5, 1, tag(255))), 'unknown pass entry version 255'],
    ['checksum', edit($plain_pass, -1, 1, substr($plain_pass, -1) ^ "\x01"), 'checksum mismatch'],
    ['file-kind', pass_entry($minimal_key, $stderr, pass_file('stdout', $node_a)), 'not a pass entry'],
    ['file-size-too-large',
        pass_entry($publication_key, $stderr, pass_file('stdout', reference(1, $too_large, 1, '12' x 32))),
        'not a pass entry'],
    ['file-algorithm', pass_entry($minimal_key, $stderr, pass_file('stdout', edit($runner, 9, 1, tag(2)))), 'not a pass entry'],
    ['file-utf8', pass_entry($minimal_key, pass_file("\x80", $data)), 'not a pass entry'],
    ['file-order', pass_entry($minimal_key, $stdout, $stderr), 'not a pass entry'],
    ['file-duplicate', pass_entry($minimal_key, $stderr, $stderr), 'not a pass entry'],
    ['checksum-before-malformed-name',
        edit(pass_entry($minimal_key, pass_file("\x80", $data)), -32, 32, "\0" x 32),
        'checksum mismatch'],
    ['trailing', $plain_pass . "\0", 'trailing bytes'],
);
