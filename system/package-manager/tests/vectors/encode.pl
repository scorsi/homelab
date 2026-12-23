#!/usr/bin/env perl
# Independent fixture encoder for docs/formats.md.
use strict;
use warnings;
use utf8;
use Encode qw(encode_utf8);
use FindBin qw($Bin);
use IPC::Open2 qw(open2);
use Storable qw(dclone);

my ($store, $output_dir) = @ARGV;
die "usage: perl encode.pl /absolute/path/to/cas-test-tool [OUTPUT_DIR]\n"
    unless @ARGV >= 1 && @ARGV <= 2 && $store =~ m{\A/};
$output_dir //= $Bin;

sub str {
    my $bytes = encode_utf8($_[0]);
    return pack('V', length($bytes)) . $bytes;
}

sub list {
    return pack('V', scalar @_) . join('', @_);
}

sub hex_bytes {
    return unpack('H*', $_[0]);
}

sub ref_for {
    my ($kind, $bytes) = @_;
    my $pid = open2(my $answer, my $input, $store, 'hash-blob');
    binmode $input, ':raw' or die "hash-blob input: $!";
    print {$input} $bytes or die "hash-blob input: $!";
    close $input or die "hash-blob input: $!";
    my $id = do { local $/; <$answer> } // '';
    close $answer or die "hash-blob output: $!";
    waitpid($pid, 0);
    die "hash-blob failed\n" unless $? == 0 && $id =~ /\Ab3:([0-9a-f]{64})\n\z/;
    return { kind => $kind, size => length($bytes), digest => $1 };
}

my %kind_tag = (blob => 1, tree => 2, node => 3);

sub ref_bytes {
    my ($ref) = @_;
    return pack('C Q< C H*', $kind_tag{$ref->{kind}}, $ref->{size}, 1, $ref->{digest});
}

sub ref_text {
    my ($ref) = @_;
    return "$ref->{kind},$ref->{size},b3:$ref->{digest}";
}

sub tree_entry {
    my ($name, $type, $ref) = @_;
    my $bytes = encode_utf8($name);
    return pack('C', length($bytes)) . $bytes . pack('C', $type) . ref_bytes($ref);
}

sub tree {
    return ref_for('tree', "HCAS\x02\x01" . list(@_));
}

sub node {
    my ($refs, $payload) = @_;
    return ref_for('node', "HCAS\x03\x01" . list(map { ref_bytes($_) } @$refs)
        . pack('V', length($payload)) . $payload);
}

# Pack fixture fields as supplied, including the order and invalid values of refusals.
sub requirement {
    my ($tag, $name, $path) = @_;
    return pack('C', $tag) . str($name) . ($tag == 2 ? str($path) : '');
}

sub requirements {
    my ($requirements) = @_;
    return list(map { requirement(@$_) } @$requirements);
}

sub artifact {
    my ($path, $requirements) = @_;
    return str($path) . requirements($requirements);
}

sub package_fields {
    my ($package) = @_;
    return (
        "HPKG\x01\x01",
        str($package->{name}),
        pack('C', $package->{origin}),
        str($package->{platform}),
        list(map { str($_) } @{$package->{requires}}),
        list(map { str($_) } @{$package->{commands}}),
        list(map { artifact(@$_) } @{$package->{artifacts}}),
    );
}

sub candidate_payload {
    my ($candidate) = @_;
    return "HPKG\x02\x01" . str($candidate->{platform}) . str($candidate->{revision})
        . list(map { str($_) } @{$candidate->{packages}});
}

my %accepted;
my %refused;

sub accept_vector {
    my ($name, $kind, $refs, $payload) = @_;
    my $node_ref = node($refs, $payload);
    my $references = @$refs ? join(' ', map { ref_text($_) } @$refs) : '-';
    $accepted{$name} = [$kind, $references, hex_bytes($payload), ref_text($node_ref)];
    return $node_ref;
}

sub refuse_vector {
    my ($name, $kind, $payload, $message) = @_;
    $refused{"refused-$name"} = [$kind, length($payload) ? hex_bytes($payload) : '-', $message];
}

sub refuse_package {
    my ($name, $base, $message, $change) = @_;
    my $package = dclone($base);
    $change->($package);
    refuse_vector($name, 'package', join('', package_fields($package)), $message);
}

sub refuse_candidate {
    my ($name, $base, $message, $change) = @_;
    my $candidate = dclone($base);
    $change->($candidate);
    refuse_vector("candidate-$name", 'candidate', candidate_payload($candidate), $message);
}

sub changed_bytes {
    my ($bytes, $offset, $replacement) = @_;
    substr($bytes, $offset, length($replacement), $replacement);
    return $bytes;
}

my $platform = 'x86_64-unknown-linux-gnu';
my $distribution_requirements = [
    [1, 'hlab-build-real'],
    [1, 'ld-linux-x86-64.so.2'],
    [1, 'libc.so.6'],
    [1, 'libm.so.6'],
    [2, 'posix-shell', '/bin/sh'],
];
my @distribution_files = (
    ['hlab-build', 1],
    ['hlab-build-real', 0],
    ['ld-linux-x86-64.so.2', 1],
    ['libc.so.6', 0],
    ['libm.so.6', 0],
);

my $blob_a = ref_for('blob', 'a');
my $blob_b = ref_for('blob', 'b');
my $empty_tree = tree();
my $hlab_one_entry = tree_entry('hlab-one', 1, $blob_a);
my $tree_one = tree($hlab_one_entry);
my $tree_two = tree($hlab_one_entry, tree_entry('hlab-two', 1, $blob_a));
my $tree_cased_commands = tree(
    tree_entry('A', 2, tree(tree_entry('hlab-z', 1, $blob_a))),
    tree_entry('a', 2, tree(tree_entry('hlab-a', 1, $blob_b))),
);
my $tree_cased_artifacts = tree(tree_entry('A', 0, $blob_a), tree_entry('a', 0, $blob_b));
my $tree_bin = tree(tree_entry('bin', 2, $tree_one));
my $tree_data = tree(tree_entry('données', 2, $tree_one));
my $tree_five = tree(map {
    my ($name, $executable) = @$_;
    tree_entry($name, $executable, $executable ? $blob_a : $blob_b);
} @distribution_files);

sub built_package {
    my ($name, $platform, $requires, $commands, $artifacts) = @_;
    return {
        name => $name, origin => 1, platform => $platform,
        requires => $requires, commands => $commands, artifacts => $artifacts,
    };
}

my $empty = built_package('kit:empty', $platform, [], [], []);
my $one = built_package('kit:one', $platform, [], ['hlab-one'], []);
my $directory = built_package('kit:nested', $platform, [], ['bin/hlab-one'], []);
my $command_pair = built_package('kit:pair', $platform, [], ['hlab-one', 'hlab-two'], []);
# Case differs in the directories; the distinct command names are lowercase.
my $cased_commands = built_package('kit:cased-commands', $platform, [], ['A/hlab-z', 'a/hlab-a'], []);
my $cased_artifacts = built_package('kit:cased-artifacts', $platform, [], [], [
    ['A', [[1, 'a']]],
    ['a', [[2, 'posix-shell', '/bin/sh']]],
]);
my $distribution = built_package('build-cli:hlab-build', $platform, [], ['hlab-build'],
    [['hlab-build', $distribution_requirements]]);
my $several_artifacts = built_package('kit:several', $platform, [], ['hlab-build'], [
    ['hlab-build', [[1, 'libc.so.6']]],
    ['hlab-build-real', [[1, 'libm.so.6'], [2, 'tls-roots', '/etc/ssl/certs']]],
]);
my $requires = built_package('kit:top', $platform, ['kit:empty', 'kit:nested'], [], []);
my $other_platform = { %$one, platform => 'aarch64-unknown-linux-gnu' };
my $capabilities = built_package('kit:caps', $platform, [], ['hlab-one'], [
    ['hlab-one', [
        [2, 'posix-shell', '/bin/sh'],
        [2, 'posix-shell', '/usr/bin/sh'],
        [2, 'tls-roots', '/etc/ssl/certs'],
    ]],
]);
my $utf8_path = 'données/hlab-one';
my $utf8 = built_package('kit:data', $platform, [], [$utf8_path],
    [[$utf8_path, [[2, 'posix-shell', '/bin/sh']]]]);

sub accept_package {
    my ($name, $package, @refs) = @_;
    return accept_vector("package-$name", 'package', \@refs, join('', package_fields($package)));
}

my $empty_node = accept_package('empty', $empty, $empty_tree);
my $one_node = accept_package('one', $one, $tree_one);
my $directory_node = accept_package('directory', $directory, $tree_bin);
my $distribution_node = accept_package('distribution', $distribution, $tree_five);
my $requires_node = accept_package('requires', $requires, $tree_one, $empty_node, $directory_node);
accept_package('commands', $command_pair, $tree_two);
accept_package('artifacts', $several_artifacts, $tree_five);
accept_package('command-case-order', $cased_commands, $tree_cased_commands);
accept_package('artifact-case-order', $cased_artifacts, $tree_cased_artifacts);
accept_package('platform', $other_platform, $tree_one);
accept_package('capabilities', $capabilities, $tree_one);
accept_package('utf8', $utf8, $tree_data);

my $candidate_one = {
    platform => $platform, revision => '0123456789abcdef0123456789abcdef01234567',
    packages => ['build-cli:hlab-build'],
};
my $candidate_two = {
    platform => $platform, revision => 'r1', packages => ['kit:one', 'kit:top'],
};
my $candidate_revision = { %$candidate_one, revision => '!~' };
my $candidate_two_bytes = candidate_payload($candidate_two);
accept_vector('candidate-one', 'candidate', [$distribution_node], candidate_payload($candidate_one));
accept_vector('candidate-two', 'candidate', [$one_node, $requires_node], $candidate_two_bytes);
accept_vector('candidate-revision', 'candidate', [$distribution_node],
    candidate_payload($candidate_revision));

my ($header, $name, $origin, $platform_field, $requires_field, $commands, $artifacts) =
    package_fields($distribution);
my $before_commands = $header . $name . $origin . $platform_field . $requires_field;
my $before_artifacts = $before_commands . $commands;
my $distribution_bytes = $before_artifacts . $artifacts;

refuse_vector('empty', 'package', '', 'not a package manager payload');
refuse_vector('magic', 'package', changed_bytes($distribution_bytes, 0, "\x58"),
    'not a package manager payload');
refuse_vector('kind', 'package', changed_bytes($distribution_bytes, 4, "\x02"),
    'kind 2 is not a package');
refuse_vector('version', 'package', changed_bytes($distribution_bytes, 5, "\x02"),
    'unknown package format version 2');
refuse_vector('version-zero', 'package', changed_bytes($distribution_bytes, 5, "\x00"),
    'unknown package format version 0');
refuse_vector('header-only', 'package', $header, 'truncated name');
refuse_vector('truncated-commands', 'package', $before_commands . substr($commands, 0, 3),
    'truncated commands');
refuse_vector('truncated-artifacts', 'package', substr($distribution_bytes, 0, -1), 'truncated artifacts');
refuse_vector('count', 'package', $before_artifacts . changed_bytes($artifacts, 0, "\xff" x 4),
    'truncated artifacts');
my $requirement_count_offset = 4 + length(str($distribution->{artifacts}[0][0]));
refuse_vector('requirement-count', 'package',
    $before_artifacts . changed_bytes($artifacts, $requirement_count_offset, "\xff" x 4),
    'truncated artifacts');
refuse_vector('utf8', 'package', changed_bytes($distribution_bytes, length($header . $name) - 1, "\xff"),
    'invalid UTF-8 in name');
refuse_package('name', $distribution, 'invalid package name',
    sub { $_[0]->{name} = 'hlab-build'; });
refuse_package('fetch', $distribution, 'origin fetch is not implemented',
    sub { $_[0]->{origin} = 2; });
refuse_package('origin', $distribution, 'unknown origin 0',
    sub { $_[0]->{origin} = 0; });
refuse_package('platform', $distribution, 'invalid platform',
    sub { $_[0]->{platform} = 'x86 64'; });
refuse_package('requires-order', $requires, 'required packages are not in canonical order',
    sub { @{$_[0]->{requires}} = reverse @{$_[0]->{requires}}; });
refuse_package('requires-twice', $requires, 'required packages are not in canonical order',
    sub { $_[0]->{requires} = ['kit:empty', 'kit:empty']; });
refuse_package('requires-self', $requires, 'a package requires itself',
    sub { $_[0]->{requires} = ['kit:top']; });
refuse_package('command-path', $distribution, 'invalid command path',
    sub { $_[0]->{commands} = ['./hlab-build']; });
refuse_package('command-absolute', $distribution, 'invalid command path',
    sub { $_[0]->{commands} = ['/hlab-build']; });
refuse_vector('command-utf8', 'package',
    $before_commands . changed_bytes($commands, -1, "\xff") . $artifacts, 'invalid UTF-8 in commands');
refuse_package('command-prefix', $distribution,
    'command ld-linux-x86-64.so.2 of a built package does not start with hlab-',
    sub { $_[0]->{commands} = ['ld-linux-x86-64.so.2']; });
refuse_package('command-name', $one, 'invalid command name hlab-',
    sub { $_[0]->{commands} = ['hlab-']; });
refuse_package('command-order', $command_pair, 'commands are not in canonical order',
    sub { @{$_[0]->{commands}} = reverse @{$_[0]->{commands}}; });
refuse_package('command-case-order', $cased_commands, 'commands are not in canonical order',
    sub { @{$_[0]->{commands}} = reverse @{$_[0]->{commands}}; });
refuse_package('command-same', $command_pair, 'commands are not in canonical order',
    sub { $_[0]->{commands} = ['hlab-one', 'hlab-one']; });
refuse_package('command-twice', $directory, 'command hlab-one is named twice',
    sub { push @{$_[0]->{commands}}, 'hlab-one'; });
refuse_package('artifact-path', $distribution, 'invalid artifact path',
    sub { $_[0]->{artifacts}[0][0] = 'lib/../hlab-build'; });
refuse_package('artifact-absolute', $distribution, 'invalid artifact path',
    sub { $_[0]->{artifacts}[0][0] = '/hlab-build'; });
refuse_package('artifact-order', $several_artifacts, 'artifacts are not in canonical order',
    sub { @{$_[0]->{artifacts}} = reverse @{$_[0]->{artifacts}}; });
refuse_package('artifact-case-order', $cased_artifacts, 'artifacts are not in canonical order',
    sub { @{$_[0]->{artifacts}} = reverse @{$_[0]->{artifacts}}; });
refuse_package('artifact-twice', $several_artifacts, 'artifacts are not in canonical order',
    sub { unshift @{$_[0]->{artifacts}}, $_[0]->{artifacts}[0]; });
refuse_package('artifact-empty', $distribution, 'hlab-build states no requirement',
    sub { $_[0]->{artifacts}[0][1] = []; });
refuse_package('requirement-tag', $distribution, 'unknown requirement tag 3',
    sub { $_[0]->{artifacts}[0][1][0][0] = 3; });
refuse_package('beside-name', $distribution, 'invalid beside name',
    sub { $_[0]->{artifacts}[0][1][0][1] = 'a/b'; });
refuse_package('beside-self', $distribution, 'hlab-build requires itself beside it',
    sub { $_[0]->{artifacts}[0][1][0][1] = 'hlab-build'; });
refuse_package('capability-name', $distribution, 'invalid capability name',
    sub { $_[0]->{artifacts}[0][1][4][1] = 'Posix'; });
refuse_package('capability-path', $distribution, 'invalid capability path',
    sub { $_[0]->{artifacts}[0][1][4][2] = 'bin/sh'; });
refuse_package('requirement-order', $distribution, 'requirements of hlab-build are not in canonical order',
    sub {
        my $requirements = $_[0]->{artifacts}[0][1];
        unshift @$requirements, pop @$requirements;
    });
refuse_package('requirement-twice', $distribution, 'requirements of hlab-build are not in canonical order',
    sub {
        my $requirements = $_[0]->{artifacts}[0][1];
        unshift @$requirements, $requirements->[0];
    });

# The unreleased layout wrote all files with flags before the command list.
my $old_files = list(map {
    my ($path, $executable) = @$_;
    str($path) . pack('C', $executable)
        . requirements($path eq 'hlab-build' ? $distribution_requirements : []);
} @distribution_files);
refuse_vector('file-list', 'package', $before_commands . $old_files . $commands, 'truncated commands');
refuse_vector('trailing', 'package', $distribution_bytes . "\x00", 'trailing bytes');

refuse_vector('candidate-kind', 'candidate', changed_bytes($candidate_two_bytes, 4, "\x01"),
    'kind 1 is not a candidate');
refuse_vector('candidate-version', 'candidate', changed_bytes($candidate_two_bytes, 5, "\x00"),
    'unknown candidate format version 0');
refuse_candidate('platform', $candidate_two, 'invalid platform',
    sub { $_[0]->{platform} = ''; });
refuse_candidate('revision', $candidate_two, 'invalid revision',
    sub { $_[0]->{revision} = 'r 1'; });
refuse_candidate('revision-empty', $candidate_two, 'invalid revision',
    sub { $_[0]->{revision} = ''; });
refuse_candidate('none', $candidate_two, 'a candidate names at least one package',
    sub { $_[0]->{packages} = []; });
refuse_candidate('name', $candidate_two, 'invalid package name',
    sub { $_[0]->{packages}[0] = 'kit'; });
refuse_candidate('order', $candidate_two, 'packages are not in canonical order',
    sub { @{$_[0]->{packages}} = reverse @{$_[0]->{packages}}; });
refuse_vector('candidate-truncated', 'candidate', substr($candidate_two_bytes, 0, -1),
    'truncated packages');
refuse_vector('candidate-trailing', 'candidate', $candidate_two_bytes . "\x00", 'trailing bytes');
refuse_vector('candidate-as-package', 'package', $candidate_two_bytes, 'kind 2 is not a package');

sub write_vectors {
    my ($filename, $vectors) = @_;
    my $path = "$output_dir/$filename";
    open my $output, '>:raw', $path or die "$path: $!";
    for my $name (sort keys %$vectors) {
        print {$output} join("\t", $name, @{$vectors->{$name}}), "\n" or die "$path: $!";
    }
    close $output or die "$path: $!";
}

write_vectors('accepted.tsv', \%accepted);
write_vectors('refused.tsv', \%refused);
