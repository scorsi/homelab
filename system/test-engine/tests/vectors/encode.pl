#!/usr/bin/env perl
# Independent fixture encoder for docs/formats.md.
use strict;
use warnings;
use FindBin qw($Bin);

die "usage: perl encode.pl [OUTPUT_DIR]\n" unless @ARGV <= 1;
my $output_dir = $ARGV[0] // $Bin;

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
